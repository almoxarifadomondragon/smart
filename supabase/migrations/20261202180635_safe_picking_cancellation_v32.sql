begin;
set local lock_timeout='5s';
do $check$ begin
if md5(replace(pg_get_functiondef('smart_private.guard_pdf_document()'::regprocedure),E'\r\n',E'\n'))<>'b3653c23ce0e9167eb6ace02bc3df287' then raise exception 'Função vigente divergente: smart_private.guard_pdf_document()';end if;
if md5(replace(pg_get_functiondef('search_physical_boxes(text,text,text,text,text,text,text,text,text,date,date,integer)'::regprocedure),E'\r\n',E'\n'))<>'3b45daeb34a1d8448491a5aed3dd8941' then raise exception 'Função vigente divergente: search_physical_boxes(text,text,text,text,text,text,text,text,text,date,date,integer)';end if;
end $check$;
-- The deployed constraint definition was inspected on 2026-12-02.
do $$declare c record;begin
 for c in select conname,pg_get_constraintdef(oid) definition from pg_constraint where conrelid='public.picking_documents'::regclass and contype='c' and pg_get_constraintdef(oid) like '%status = ANY%' and pg_get_constraintdef(oid) not like '%email%' loop
  if c.definition not like '%draft%' or c.definition not like '%confirmed%' then raise exception 'Constraint de status não reconhecida.';end if;
  execute format('alter table public.picking_documents drop constraint %I',c.conname);
 end loop;
end $$;
alter table public.picking_documents add constraint picking_status_v32 check(status in ('draft','confirmed','cancelled'));
alter table public.picking_documents add column cancelled_at timestamptz,add column cancelled_by uuid references auth.users(id),add column cancelled_by_name text,add column cancellation_reason text,add column cancellation_operation_id uuid;
alter table public.picking_documents add constraint picking_cancel_metadata check((status='cancelled' and cancelled_at is not null and cancelled_by is not null and length(cancelled_by_name) between 1 and 160 and length(cancellation_reason) between 10 and 500 and cancellation_operation_id is not null) or (status<>'cancelled' and cancelled_at is null and cancelled_by is null and cancelled_by_name is null and cancellation_reason is null and cancellation_operation_id is null));
-- One private row per intent: immutable input, trigger evidence, durable result, no item copies.
create table smart_private.cancellation_operations(id uuid primary key,document_id uuid not null unique references public.picking_documents(id),actor_id uuid not null references auth.users(id),input jsonb not null,result jsonb,created_at timestamptz not null default now());
alter table smart_private.cancellation_operations enable row level security;
revoke all on smart_private.cancellation_operations from public,anon,authenticated,service_role;

create function public.cancel_picking(p_id uuid,p_expected_revision bigint,p_reason text,p_operation_id uuid,p_materials_returned boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.picking_documents; op smart_private.cancellation_operations; reason text:=btrim(coalesce(p_reason,'')); input jsonb; operation_result jsonb; allocations integer:=0; pdf boolean; units numeric; item_count integer;
begin
 perform smart_private.require_operator();
 if p_operation_id is null or p_expected_revision is null or p_materials_returned is null then raise exception 'Operação, revisão e declaração são obrigatórias.';end if;
 input:=jsonb_build_object('revision',p_expected_revision,'reason',reason,'materials_returned',p_materials_returned);
 -- PDF identity is immutable; acquire the existing documentary lock before the row.
 select import_state is not null or exists(select 1 from smart_private.pdf_order_allocations where document_id=p_id) into pdf from public.picking_documents where id=p_id;
 if pdf then perform pg_advisory_xact_lock(20261123);end if;
 select * into d from public.picking_documents where id=p_id for update;
 if d.id is null or (d.owner_id<>auth.uid() and not smart_private.is_member(true)) then raise exception using errcode='42501',message='Cancelamento não autorizado.';end if;
 select * into op from smart_private.cancellation_operations where id=p_operation_id;
 if found then
  if op.document_id<>p_id or op.actor_id<>auth.uid() or op.input<>input then raise exception 'Identificador de operação utilizado com outros parâmetros.';end if;
  if op.result is null then raise exception 'Operação ainda não concluída.';end if;return op.result;
 end if;
 if d.status='cancelled' then raise exception 'Separação já cancelada por outra operação. Consulte o histórico.';end if;
 if d.status<>'draft' or d.import_state='cancelled' then raise exception 'Somente separações em rascunho e não canceladas podem ser canceladas.';end if;
 if d.revision<>p_expected_revision then raise exception using errcode='P4093',message='Esta separação foi atualizada. Reabra antes de cancelar.';end if;
 if d.email_delivery_state in ('sending','uncertain','sent') or d.email_status='sent' then raise exception 'Envio de romaneio incompatível com cancelamento.';end if;
 if exists(select 1 from jsonb_array_elements(d.boxes) b where nullif(b->>'physical_box_id','') is not null) then raise exception 'Esta separação possui vínculo com caixa física. Regularize o volume pelo procedimento autorizado antes de cancelar.';end if;
 item_count:=jsonb_array_length(d.items);
 if item_count>0 and not p_materials_returned then raise exception 'Confirme que os materiais não foram entregues e foram conferidos para retorno ao almoxarifado.';end if;
 if item_count=0 and reason='' and d.owner_id=auth.uid() then reason:='Separação iniciada por engano — sem materiais registrados.';end if;
 if length(reason) not between 10 and 500 then raise exception 'Informe uma justificativa de 10 a 500 caracteres.';end if;
 -- Match UUIDs set-wise; inconsistent historical origins require explicit administrative review.
 if exists(select 1 from smart_private.pdf_order_allocations a left join jsonb_array_elements(d.items) i on i->>'id'=a.item_id::text join smart_private.pdf_order_lines l on l.id=a.line_id
   where a.document_id=p_id and (a.cancelled_at is not null or i is null or i->>'source' is distinct from 'PDF' or i->>'pdf_allocation_id' is distinct from a.id::text or i->>'code' is distinct from l.code or i->>'source_order' is distinct from l.order_number or i->>'source_line' is distinct from l.original_line or (i->>'qty')::numeric<>a.quantity or i->>'project' is distinct from a.corrected->>'project' or i->>'station' is distinct from a.corrected->>'station'))
 or exists(select 1 from jsonb_array_elements(d.items) i left join smart_private.pdf_order_allocations a on a.item_id::text=i->>'id' where (i->>'source'='PDF' or i ? 'pdf_allocation_id' or i ? 'source_order' or i ? 'source_line' or a.id is not null) and (a.id is null or a.document_id<>p_id or a.cancelled_at is not null))
 or (pdf and not exists(select 1 from smart_private.pdf_order_allocations where document_id=p_id))
 then raise exception 'Origem ou alocações documentais inconsistentes. Solicite conferência administrativa.';end if;
 if exists(select 1 from smart_private.pdf_order_lines l join(select distinct line_id from smart_private.pdf_order_allocations where document_id=p_id) affected on affected.line_id=l.id where (select coalesce(sum(quantity),0) from smart_private.pdf_order_allocations where line_id=l.id and cancelled_at is null)>l.ordered) then raise exception 'Saldo documental inconsistente. Solicite conferência administrativa.';end if;
 select coalesce(sum((i->>'qty')::numeric),0) into units from jsonb_array_elements(d.items) i;
 insert into smart_private.cancellation_operations(id,document_id,actor_id,input) values(p_operation_id,p_id,auth.uid(),input);
 update smart_private.pdf_order_allocations set cancelled_at=now() where document_id=p_id and cancelled_at is null;
 get diagnostics allocations=row_count;
 perform set_config('smart.cancellation_operation',p_operation_id::text,true);
 update public.picking_documents set status='cancelled',cancelled_at=now(),cancelled_by=auth.uid(),cancelled_by_name=(select full_name from public.app_members where user_id=auth.uid()),cancellation_reason=reason,cancellation_operation_id=p_operation_id,revision=revision+1 where id=p_id returning * into d;
 perform set_config('smart.cancellation_operation','',true);
 operation_result:=jsonb_build_object('state','completed','operation_id',p_operation_id,'document_id',p_id,'number',d.number,'status',d.status,'revision',d.revision,'cancelled_at',d.cancelled_at,'allocations_released',allocations);
 update smart_private.cancellation_operations set result=operation_result where id=p_operation_id;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'picking.cancel',p_id::text,jsonb_build_object('number',d.number,'owner_id',d.owner_id,'responsible',d.responsible,'actor',auth.uid(),'at',d.cancelled_at,'reason',reason,'origin',case when pdf then 'PDF' else 'Manual/QR' end,'item_count',item_count,'units',units,'previous_revision',p_expected_revision,'revision',d.revision,'operation_id',p_operation_id,'allocations_released',allocations,'materials_returned',p_materials_returned));
 return operation_result;
end $$;

create function public.get_picking_cancellation(p_id uuid,p_operation_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare d public.picking_documents;op smart_private.cancellation_operations;begin
 perform smart_private.require_operator();select * into d from public.picking_documents where id=p_id;
 if d.id is null or (d.owner_id<>auth.uid() and not smart_private.is_member(true)) then raise exception using errcode='42501',message='Consulta não autorizada.';end if;
 select * into op from smart_private.cancellation_operations where id=p_operation_id and document_id=p_id;
 if op.id is null then return jsonb_build_object('state','unknown');end if;
 if op.actor_id<>auth.uid() and not smart_private.is_member(true) then raise exception 'Operação de outro usuário.';end if;
 return coalesce(op.result,jsonb_build_object('state','unknown'));
end $$;
revoke all on function public.cancel_picking(uuid,bigint,text,uuid,boolean),public.get_picking_cancellation(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.cancel_picking(uuid,bigint,text,uuid,boolean),public.get_picking_cancellation(uuid,uuid) to authenticated;

-- Preserve the entire V3.1 validator and introduce a private-evidence fast path before it.
do $patch$ declare d text;protected_new text;protected_old text;cancel_new text;cancel_old text;anchor text:=E'begin\n';guard text:=$guard$
 if old.status='cancelled' then raise exception 'Separação cancelada é imutável.';end if;
 if new.status='cancelled' or new.cancellation_operation_id is distinct from old.cancellation_operation_id or new.cancelled_at is distinct from old.cancelled_at or new.cancelled_by is distinct from old.cancelled_by or new.cancelled_by_name is distinct from old.cancelled_by_name or new.cancellation_reason is distinct from old.cancellation_reason then
  perform smart_private.require_operator();
  if old.status<>'draft' or new.status<>'cancelled' or (old.owner_id<>auth.uid() and not smart_private.is_member(true)) or new.cancelled_by is distinct from auth.uid() or new.cancelled_at is distinct from now() or new.revision<>old.revision+1
   or (to_jsonb(new)-array['status','revision','cancelled_at','cancelled_by','cancelled_by_name','cancellation_reason','cancellation_operation_id']) is distinct from (to_jsonb(old)-array['status','revision','cancelled_at','cancelled_by','cancelled_by_name','cancellation_reason','cancellation_operation_id'])
   or not exists(select 1 from smart_private.cancellation_operations op where op.id=new.cancellation_operation_id and op.id::text=current_setting('smart.cancellation_operation',true) and op.document_id=old.id and op.actor_id=auth.uid() and op.result is null and (op.input->>'revision')::bigint=old.revision)
   or exists(select 1 from smart_private.pdf_order_allocations where document_id=old.id and cancelled_at is null)
   or exists(select 1 from jsonb_array_elements(old.boxes) b where nullif(b->>'physical_box_id','') is not null)
  then raise exception 'Transição de cancelamento não autorizada.';end if;return new;
 end if;
$guard$;begin
 d:=replace(pg_get_functiondef('smart_private.guard_pdf_document()'::regprocedure),E'\r\n',E'\n');if position(anchor in d)=0 then raise exception 'Trigger não reconhecido.';end if;
 select string_agg('new.'||quote_ident(attname),',' order by attnum),string_agg('old.'||quote_ident(attname),',' order by attnum) into protected_new,protected_old from pg_attribute where attrelid='public.picking_documents'::regclass and attnum>0 and not attisdropped and attname not in ('items','revision','updated_at');
 select string_agg('new.'||quote_ident(attname),',' order by attnum),string_agg('old.'||quote_ident(attname),',' order by attnum) into cancel_new,cancel_old from pg_attribute where attrelid='public.picking_documents'::regclass and attnum>0 and not attisdropped and attname not in ('status','revision','cancelled_at','cancelled_by','cancelled_by_name','cancellation_reason','cancellation_operation_id');
 d:=replace(d,anchor,anchor||guard);
 -- Native row equality compares every current protected column without serializing large item JSON.
 d:=replace(d,'(to_jsonb(new)-''items''-''revision''-''updated_at'') is distinct from (to_jsonb(old)-''items''-''revision''-''updated_at'')','row('||protected_new||') is distinct from row('||protected_old||')');
 d:=replace(d,'(to_jsonb(new)-array[''status'',''revision'',''cancelled_at'',''cancelled_by'',''cancelled_by_name'',''cancellation_reason'',''cancellation_operation_id'']) is distinct from (to_jsonb(old)-array[''status'',''revision'',''cancelled_at'',''cancelled_by'',''cancelled_by_name'',''cancellation_reason'',''cancellation_operation_id''])','row('||cancel_new||') is distinct from row('||cancel_old||')');
 execute d;
end $patch$;



-- Verified exact deployed definition: preview_recipients(uuid,jsonb,text)
do $verify$ begin if replace(pg_get_functiondef('preview_recipients(uuid,jsonb,text)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.preview_recipients(p_id uuid, p_additional jsonb DEFAULT '[]'::jsonb, p_exception_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.picking_documents; manager public.project_managers; roles jsonb; effective jsonb; reason text:=btrim(coalesce(p_exception_reason,''));
begin
 perform smart_private.require_operator();
 select * into d from public.picking_documents where id=p_id;
 if d.id is null or d.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.';end if;
 if d.status='confirmed' then return jsonb_build_object('roles',coalesce(d.recipient_snapshot->'roles','[]'),'emails',d.email_recipients,'frozen',true);end if;
 if p_additional is null or jsonb_typeof(p_additional)<>'array' or jsonb_array_length(p_additional)>30 then raise exception 'Informe até 30 destinatários adicionais.';end if;
 if exists(select 1 from jsonb_array_elements(p_additional) e where jsonb_typeof(e)<>'string'
  or length(btrim(e#>>'{}'))>254 or btrim(e#>>'{}') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') then raise exception 'E-mail adicional inválido.';end if;
 lock table public.notification_recipients in share mode;
 if (select count(distinct role) from public.notification_recipients where role in ('PCP','Almoxarifado'))<>2
  or exists(select 1 from public.notification_recipients where role in ('PCP','Almoxarifado') group by role having count(*)>30)
  or exists(select 1 from public.notification_recipients where role in ('PCP','Almoxarifado') and (length(btrim(email))>254 or btrim(email) !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'))
 then raise exception using errcode='P4221',message='Cadastre de 1 a 30 e-mails válidos no PCP e no Almoxarifado.';end if;
 select * into manager from public.project_managers where project_code=upper(btrim(d.project)) and active;
 if manager.id is null and smart_private.destination_code(d.project) ~ '^ORDSAT[0-9]+$' and jsonb_array_length(p_additional)>0 then
  -- Reviewed SAT addressees are frozen through the existing snapshot and fingerprint.
  null;
 elsif manager.id is null then
  if not smart_private.is_member(true) or length(reason)<10 or length(reason)>500 then raise exception using errcode='P4221',message=case when d.project ~ '^ORDSAT[0-9]+$' then 'Esta Ordem SAT não possui responsável cadastrado. Informe o e-mail do destinatário antes de enviar o romaneio.' else 'Projeto sem gestor ativo. Cadastre o gestor ou solicite uma exceção explícita ao administrador.' end;end if;
 elsif reason<>'' then raise exception using errcode='P4221',message='Exceção desnecessária: projeto possui gestor ativo.';end if;
 select jsonb_agg(jsonb_build_object('role',role,'email',lower(btrim(email))) order by role collate "C",lower(btrim(email)) collate "C") into roles
 from public.notification_recipients where role in ('PCP','Almoxarifado');
 if manager.id is not null then roles:=roles||jsonb_build_array(jsonb_build_object('role','Gestor','email',lower(btrim(manager.email))));end if;
 select roles||coalesce(jsonb_agg(jsonb_build_object('role',case when d.project ~ '^ORDSAT[0-9]+$' and manager.id is null then 'Responsável SAT' else 'Adicional' end,'email',e) order by e collate "C"),'[]') into roles
 from (select distinct lower(btrim(value)) e from jsonb_array_elements_text(p_additional)) a;
 select jsonb_agg(email order by email collate "C") into effective from (select distinct value->>'email' email from jsonb_array_elements(roles)) a;
 -- IDs, timestamps and insertion order must not affect approval. Keep role
 -- associations, project and exception in the fingerprint to detect real changes.
 return jsonb_build_object('roles',roles,'emails',effective,'project',d.project,'manager_id',manager.id,'exception_reason',nullif(reason,''),
  'fingerprint',md5(jsonb_build_object('roles',roles,'project',d.project,'exception_reason',nullif(reason,''))::text));
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: preview_recipients(uuid,jsonb,text)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.preview_recipients(p_id uuid, p_additional jsonb DEFAULT '[]'::jsonb, p_exception_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.picking_documents; manager public.project_managers; roles jsonb; effective jsonb; reason text:=btrim(coalesce(p_exception_reason,''));
begin
 perform smart_private.require_operator();
 if exists(select 1 from public.picking_documents where id=p_id and status='cancelled') then raise exception 'Separação cancelada permite somente consulta.';end if;
 select * into d from public.picking_documents where id=p_id;
 if d.id is null or d.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.';end if;
 if d.status='confirmed' then return jsonb_build_object('roles',coalesce(d.recipient_snapshot->'roles','[]'),'emails',d.email_recipients,'frozen',true);end if;
 if p_additional is null or jsonb_typeof(p_additional)<>'array' or jsonb_array_length(p_additional)>30 then raise exception 'Informe até 30 destinatários adicionais.';end if;
 if exists(select 1 from jsonb_array_elements(p_additional) e where jsonb_typeof(e)<>'string'
  or length(btrim(e#>>'{}'))>254 or btrim(e#>>'{}') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') then raise exception 'E-mail adicional inválido.';end if;
 lock table public.notification_recipients in share mode;
 if (select count(distinct role) from public.notification_recipients where role in ('PCP','Almoxarifado'))<>2
  or exists(select 1 from public.notification_recipients where role in ('PCP','Almoxarifado') group by role having count(*)>30)
  or exists(select 1 from public.notification_recipients where role in ('PCP','Almoxarifado') and (length(btrim(email))>254 or btrim(email) !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'))
 then raise exception using errcode='P4221',message='Cadastre de 1 a 30 e-mails válidos no PCP e no Almoxarifado.';end if;
 select * into manager from public.project_managers where project_code=upper(btrim(d.project)) and active;
 if manager.id is null and smart_private.destination_code(d.project) ~ '^ORDSAT[0-9]+$' and jsonb_array_length(p_additional)>0 then
  -- Reviewed SAT addressees are frozen through the existing snapshot and fingerprint.
  null;
 elsif manager.id is null then
  if not smart_private.is_member(true) or length(reason)<10 or length(reason)>500 then raise exception using errcode='P4221',message=case when d.project ~ '^ORDSAT[0-9]+$' then 'Esta Ordem SAT não possui responsável cadastrado. Informe o e-mail do destinatário antes de enviar o romaneio.' else 'Projeto sem gestor ativo. Cadastre o gestor ou solicite uma exceção explícita ao administrador.' end;end if;
 elsif reason<>'' then raise exception using errcode='P4221',message='Exceção desnecessária: projeto possui gestor ativo.';end if;
 select jsonb_agg(jsonb_build_object('role',role,'email',lower(btrim(email))) order by role collate "C",lower(btrim(email)) collate "C") into roles
 from public.notification_recipients where role in ('PCP','Almoxarifado');
 if manager.id is not null then roles:=roles||jsonb_build_array(jsonb_build_object('role','Gestor','email',lower(btrim(manager.email))));end if;
 select roles||coalesce(jsonb_agg(jsonb_build_object('role',case when d.project ~ '^ORDSAT[0-9]+$' and manager.id is null then 'Responsável SAT' else 'Adicional' end,'email',e) order by e collate "C"),'[]') into roles
 from (select distinct lower(btrim(value)) e from jsonb_array_elements_text(p_additional)) a;
 select jsonb_agg(email order by email collate "C") into effective from (select distinct value->>'email' email from jsonb_array_elements(roles)) a;
 -- IDs, timestamps and insertion order must not affect approval. Keep role
 -- associations, project and exception in the fingerprint to detect real changes.
 return jsonb_build_object('roles',roles,'emails',effective,'project',d.project,'manager_id',manager.id,'exception_reason',nullif(reason,''),
  'fingerprint',md5(jsonb_build_object('roles',roles,'project',d.project,'exception_reason',nullif(reason,''))::text));
end $function$
;

-- Verified exact deployed definition: preview_recipients(uuid,jsonb,text,boolean)
do $verify$ begin if replace(pg_get_functiondef('preview_recipients(uuid,jsonb,text,boolean)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.preview_recipients(p_id uuid, p_additional jsonb, p_exception_reason text, p_material_eletrico boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.picking_documents; base jsonb; roles jsonb; electrical jsonb; cc_list jsonb; effective jsonb;
begin
 perform smart_private.require_operator();
 if p_material_eletrico is null then raise exception 'Informe a classificação do romaneio.';end if;
 base:=public.preview_recipients(p_id,p_additional,p_exception_reason);
 select * into d from public.picking_documents where id=p_id;
 if d.status='confirmed' then return coalesce(d.recipient_snapshot,'{}')||jsonb_build_object('emails',d.email_recipients,'material_eletrico',d.material_eletrico,'frozen',true);end if;
 roles:=base->'roles';electrical:='[]';cc_list:='[]';
 if p_material_eletrico then
  if not exists(select 1 from public.notification_recipients where role='Elétrica') then raise exception using errcode='P4221',message='Nenhum destinatário da Elétrica está cadastrado. Cadastre um e-mail em Configurações ou desmarque Material Elétrico para continuar.';end if;
  if (select count(*) from public.notification_recipients where role='Elétrica')>30 or exists(select 1 from public.notification_recipients where role='Elétrica' and (length(btrim(email))>254 or btrim(email) !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')) then raise exception using errcode='P4221',message='Confira os destinatários cadastrados na Elétrica.';end if;
  select jsonb_agg(email order by email collate "C") into electrical from (select distinct lower(btrim(email)) email from public.notification_recipients where role='Elétrica') x;
  select coalesce(jsonb_agg(email order by email collate "C"),'[]') into cc_list from jsonb_array_elements_text(electrical) email where not (base->'emails' ? email);
  select roles||coalesce(jsonb_agg(jsonb_build_object('role','Elétrica','email',email) order by email collate "C"),'[]') into roles from jsonb_array_elements_text(electrical) email;
 end if;
 select jsonb_agg(email order by email collate "C") into effective from (select distinct value->>'email' email from jsonb_array_elements(roles)) x;
 return base||jsonb_build_object('roles',roles,'emails',effective,'to',base->'emails','cc',cc_list,'electrical',electrical,'material_eletrico',p_material_eletrico,
 'fingerprint',md5(jsonb_build_object('roles',roles,'project',d.project,'exception_reason',base->'exception_reason','material_eletrico',p_material_eletrico,'to',base->'emails','cc',cc_list)::text));
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: preview_recipients(uuid,jsonb,text,boolean)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.preview_recipients(p_id uuid, p_additional jsonb, p_exception_reason text, p_material_eletrico boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.picking_documents; base jsonb; roles jsonb; electrical jsonb; cc_list jsonb; effective jsonb;
begin
 perform smart_private.require_operator();
 if exists(select 1 from public.picking_documents where id=p_id and status='cancelled') then raise exception 'Separação cancelada permite somente consulta.';end if;
 if p_material_eletrico is null then raise exception 'Informe a classificação do romaneio.';end if;
 base:=public.preview_recipients(p_id,p_additional,p_exception_reason);
 select * into d from public.picking_documents where id=p_id;
 if d.status='confirmed' then return coalesce(d.recipient_snapshot,'{}')||jsonb_build_object('emails',d.email_recipients,'material_eletrico',d.material_eletrico,'frozen',true);end if;
 roles:=base->'roles';electrical:='[]';cc_list:='[]';
 if p_material_eletrico then
  if not exists(select 1 from public.notification_recipients where role='Elétrica') then raise exception using errcode='P4221',message='Nenhum destinatário da Elétrica está cadastrado. Cadastre um e-mail em Configurações ou desmarque Material Elétrico para continuar.';end if;
  if (select count(*) from public.notification_recipients where role='Elétrica')>30 or exists(select 1 from public.notification_recipients where role='Elétrica' and (length(btrim(email))>254 or btrim(email) !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')) then raise exception using errcode='P4221',message='Confira os destinatários cadastrados na Elétrica.';end if;
  select jsonb_agg(email order by email collate "C") into electrical from (select distinct lower(btrim(email)) email from public.notification_recipients where role='Elétrica') x;
  select coalesce(jsonb_agg(email order by email collate "C"),'[]') into cc_list from jsonb_array_elements_text(electrical) email where not (base->'emails' ? email);
  select roles||coalesce(jsonb_agg(jsonb_build_object('role','Elétrica','email',email) order by email collate "C"),'[]') into roles from jsonb_array_elements_text(electrical) email;
 end if;
 select jsonb_agg(email order by email collate "C") into effective from (select distinct value->>'email' email from jsonb_array_elements(roles)) x;
 return base||jsonb_build_object('roles',roles,'emails',effective,'to',base->'emails','cc',cc_list,'electrical',electrical,'material_eletrico',p_material_eletrico,
 'fingerprint',md5(jsonb_build_object('roles',roles,'project',d.project,'exception_reason',base->'exception_reason','material_eletrico',p_material_eletrico,'to',base->'emails','cc',cc_list)::text));
end $function$
;

-- Verified exact deployed definition: finalize_picking(uuid,jsonb,text,text)
do $verify$ begin if replace(pg_get_functiondef('finalize_picking(uuid,jsonb,text,text)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.finalize_picking(p_id uuid, p_additional jsonb DEFAULT '[]'::jsonb, p_exception_reason text DEFAULT NULL::text, p_expected text DEFAULT NULL::text)
 RETURNS picking_documents
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare doc public.picking_documents; snapshot jsonb;
begin
 perform smart_private.require_operator();
 select * into doc from public.picking_documents where id=p_id for update;
 if doc.id is null or doc.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.'; end if;
 if doc.status='confirmed' then return doc; end if;
 if trim(doc.project)='' or trim(doc.station)='' or jsonb_array_length(doc.items)=0 then raise exception 'Preencha projeto, estação e itens.'; end if;
 perform smart_private.assert_uniform_destination(doc.project,doc.station,doc.items);
 if exists(select 1 from jsonb_array_elements(doc.boxes) b where not exists(select 1 from jsonb_array_elements(doc.items) i where i->>'box'=b->>'id')) then raise exception 'Remova as caixas vazias.'; end if;
 snapshot:=public.preview_recipients(p_id,p_additional,p_exception_reason);
 if p_expected is null or btrim(p_expected)='' then raise exception using errcode='P4092', message='Conferência de destinatários ausente. Confira novamente antes de confirmar.'; end if;
 if snapshot->>'fingerprint' is null then raise exception using errcode='P5001', message='Não foi possível calcular a conferência de destinatários.'; end if;
 if p_expected is distinct from snapshot->>'fingerprint' then raise exception using errcode='P4091', message='Os destinatários mudaram desde a conferência. Revise e aprove novamente.'; end if;
 update public.picking_documents set status='confirmed',confirmed_at=now(),email_recipients=snapshot->'emails',recipient_snapshot=snapshot where id=p_id returning * into doc;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'picking.confirm',p_id::text,snapshot);
 return doc;
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: finalize_picking(uuid,jsonb,text,text)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.finalize_picking(p_id uuid, p_additional jsonb DEFAULT '[]'::jsonb, p_exception_reason text DEFAULT NULL::text, p_expected text DEFAULT NULL::text)
 RETURNS picking_documents
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare doc public.picking_documents; snapshot jsonb;
begin
 perform smart_private.require_operator();
 if exists(select 1 from public.picking_documents where id=p_id and status='cancelled') then raise exception 'Separação cancelada permite somente consulta.';end if;
 select * into doc from public.picking_documents where id=p_id for update;
 if doc.id is null or doc.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.'; end if;
 if doc.status='confirmed' then return doc; end if;
 if trim(doc.project)='' or trim(doc.station)='' or jsonb_array_length(doc.items)=0 then raise exception 'Preencha projeto, estação e itens.'; end if;
 perform smart_private.assert_uniform_destination(doc.project,doc.station,doc.items);
 if exists(select 1 from jsonb_array_elements(doc.boxes) b where not exists(select 1 from jsonb_array_elements(doc.items) i where i->>'box'=b->>'id')) then raise exception 'Remova as caixas vazias.'; end if;
 snapshot:=public.preview_recipients(p_id,p_additional,p_exception_reason);
 if p_expected is null or btrim(p_expected)='' then raise exception using errcode='P4092', message='Conferência de destinatários ausente. Confira novamente antes de confirmar.'; end if;
 if snapshot->>'fingerprint' is null then raise exception using errcode='P5001', message='Não foi possível calcular a conferência de destinatários.'; end if;
 if p_expected is distinct from snapshot->>'fingerprint' then raise exception using errcode='P4091', message='Os destinatários mudaram desde a conferência. Revise e aprove novamente.'; end if;
 update public.picking_documents set status='confirmed',confirmed_at=now(),email_recipients=snapshot->'emails',recipient_snapshot=snapshot where id=p_id returning * into doc;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'picking.confirm',p_id::text,snapshot);
 return doc;
end $function$
;

-- Verified exact deployed definition: finalize_picking(uuid,jsonb,text,text,boolean)
do $verify$ begin if replace(pg_get_functiondef('finalize_picking(uuid,jsonb,text,text,boolean)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.finalize_picking(p_id uuid, p_additional jsonb, p_exception_reason text, p_expected text, p_material_eletrico boolean)
 RETURNS picking_documents
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare doc public.picking_documents; snapshot jsonb;
begin
 perform smart_private.require_operator();
 select * into doc from public.picking_documents where id=p_id for update;
 if doc.id is null or doc.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.'; end if;
 if doc.status='confirmed' then return doc; end if;
 if trim(doc.project)='' or trim(doc.station)='' or jsonb_array_length(doc.items)=0 then raise exception 'Preencha projeto, estação e itens.'; end if;
 perform smart_private.assert_uniform_destination(doc.project,doc.station,doc.items);
 if exists(select 1 from jsonb_array_elements(doc.boxes) b where not exists(select 1 from jsonb_array_elements(doc.items) i where i->>'box'=b->>'id')) then raise exception 'Remova as caixas vazias.'; end if;
 snapshot:=public.preview_recipients(p_id,p_additional,p_exception_reason,p_material_eletrico);
 if p_expected is null or btrim(p_expected)='' then raise exception using errcode='P4092', message='Conferência de destinatários ausente. Confira novamente antes de confirmar.'; end if;
 if snapshot->>'fingerprint' is null then raise exception using errcode='P5001', message='Não foi possível calcular a conferência de destinatários.'; end if;
 if p_expected is distinct from snapshot->>'fingerprint' then raise exception using errcode='P4091', message='Os destinatários mudaram desde a conferência. Revise e aprove novamente.'; end if;
 update public.picking_documents set material_eletrico=p_material_eletrico,status='confirmed',confirmed_at=now(),email_recipients=snapshot->'emails',recipient_snapshot=snapshot where id=p_id returning * into doc;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'picking.confirm',p_id::text,snapshot);
 return doc;
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: finalize_picking(uuid,jsonb,text,text,boolean)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.finalize_picking(p_id uuid, p_additional jsonb, p_exception_reason text, p_expected text, p_material_eletrico boolean)
 RETURNS picking_documents
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare doc public.picking_documents; snapshot jsonb;
begin
 perform smart_private.require_operator();
 if exists(select 1 from public.picking_documents where id=p_id and status='cancelled') then raise exception 'Separação cancelada permite somente consulta.';end if;
 select * into doc from public.picking_documents where id=p_id for update;
 if doc.id is null or doc.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.'; end if;
 if doc.status='confirmed' then return doc; end if;
 if trim(doc.project)='' or trim(doc.station)='' or jsonb_array_length(doc.items)=0 then raise exception 'Preencha projeto, estação e itens.'; end if;
 perform smart_private.assert_uniform_destination(doc.project,doc.station,doc.items);
 if exists(select 1 from jsonb_array_elements(doc.boxes) b where not exists(select 1 from jsonb_array_elements(doc.items) i where i->>'box'=b->>'id')) then raise exception 'Remova as caixas vazias.'; end if;
 snapshot:=public.preview_recipients(p_id,p_additional,p_exception_reason,p_material_eletrico);
 if p_expected is null or btrim(p_expected)='' then raise exception using errcode='P4092', message='Conferência de destinatários ausente. Confira novamente antes de confirmar.'; end if;
 if snapshot->>'fingerprint' is null then raise exception using errcode='P5001', message='Não foi possível calcular a conferência de destinatários.'; end if;
 if p_expected is distinct from snapshot->>'fingerprint' then raise exception using errcode='P4091', message='Os destinatários mudaram desde a conferência. Revise e aprove novamente.'; end if;
 update public.picking_documents set material_eletrico=p_material_eletrico,status='confirmed',confirmed_at=now(),email_recipients=snapshot->'emails',recipient_snapshot=snapshot where id=p_id returning * into doc;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'picking.confirm',p_id::text,snapshot);
 return doc;
end $function$
;

-- Verified exact deployed definition: get_picking_dashboard()
do $verify$ begin if replace(pg_get_functiondef('get_picking_dashboard()'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.get_picking_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.app_members where user_id=auth.uid() and active)
 then raise exception using errcode='42501',message='Usuário não autorizado no almoxarifado.';end if;
 select jsonb_build_object(
  'totals',jsonb_build_object('drafts',count(*) filter(where status='draft'),'confirmed',count(*) filter(where status='confirmed'),
   'boxes',coalesce(sum(jsonb_array_length(boxes)),0),
   'units',coalesce(sum((select sum((i->>'qty')::numeric) from jsonb_array_elements(items) i)),0)),
  'drafts',coalesce(jsonb_agg(jsonb_build_object('id',id,'number',number,'owner_id',owner_id,'responsible',responsible,'project',project,'station',station,
   'status',status,'import_state',import_state,'created_at',created_at,'confirmed_at',confirmed_at,'item_count',jsonb_array_length(items),'box_count',jsonb_array_length(boxes),
   'total_qty',coalesce((select sum((i->>'qty')::numeric) from jsonb_array_elements(items) i),0)) order by number desc) filter(where status='draft'),'[]'::jsonb))
 into result from public.picking_documents where import_state is distinct from 'cancelled';
 return result;
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: get_picking_dashboard()';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.get_picking_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.app_members where user_id=auth.uid() and active)
 then raise exception using errcode='42501',message='Usuário não autorizado no almoxarifado.';end if;
 select jsonb_build_object(
  'totals',jsonb_build_object('drafts',count(*) filter(where status='draft'),'confirmed',count(*) filter(where status='confirmed'),
   'boxes',coalesce(sum(jsonb_array_length(boxes)),0),
   'units',coalesce(sum((select sum((i->>'qty')::numeric) from jsonb_array_elements(items) i)),0)),
  'drafts',coalesce(jsonb_agg(jsonb_build_object('id',id,'number',number,'owner_id',owner_id,'responsible',responsible,'project',project,'station',station,
   'status',status,'import_state',import_state,'created_at',created_at,'confirmed_at',confirmed_at,'item_count',jsonb_array_length(items),'box_count',jsonb_array_length(boxes),
   'total_qty',coalesce((select sum((i->>'qty')::numeric) from jsonb_array_elements(items) i),0)) order by number desc) filter(where status='draft'),'[]'::jsonb))
 into result from public.picking_documents where status<>'cancelled' and import_state is distinct from 'cancelled';
 return result;
end $function$
;

-- Verified exact deployed definition: search_picking_documents_v3(text,text,text,text,date,date,integer,text,text,text,text)
do $verify$ begin if replace(pg_get_functiondef('search_picking_documents_v3(text,text,text,text,date,date,integer,text,text,text,text)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.search_picking_documents_v3(p_number text DEFAULT NULL::text, p_project text DEFAULT NULL::text, p_station text DEFAULT NULL::text, p_bma text DEFAULT NULL::text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_page integer DEFAULT 1, p_scope text DEFAULT 'confirmed'::text, p_supplier text DEFAULT NULL::text, p_reference text DEFAULT NULL::text, p_order text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$

declare result jsonb; n bigint; project_code text; station_code text; bma_code text;

begin

 if auth.uid() is null or not exists(select 1 from public.app_members where user_id=auth.uid() and active)

 then raise exception using errcode='42501',message='Usuário não autorizado no almoxarifado.';end if;

 if p_page is null or p_page<1 or p_scope is null or p_scope not in ('confirmed','all')

 or (p_from is not null and not isfinite(p_from)) or (p_to is not null and not isfinite(p_to))

 or p_from>p_to then raise exception using errcode='22023',message='Página ou intervalo de datas inválido.';end if;

 if nullif(btrim(p_number),'') is not null then

  if btrim(p_number) !~ '^[0-9]{1,30}$' or btrim(p_number)::numeric>9223372036854775807

  then raise exception using errcode='22023',message='Número do romaneio inválido.';end if;

  n:=btrim(p_number)::bigint;

 end if;

 -- Same ASCII whitespace/case normalization as destination_code; keep leading zeros.

 project_code:=nullif(translate(btrim(coalesce(p_project,''),E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ'),'');

 station_code:=nullif(translate(btrim(coalesce(p_station,''),E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ'),'');

 bma_code:=nullif(upper(btrim(coalesce(p_bma,''))),'');

 if length(project_code)>120 or length(station_code)>120 or (bma_code is not null and bma_code !~ '^(BMA|BPZ)[0-9]{7}$')

 then raise exception using errcode='22023',message='Informe projeto/estação válidos e o código BMA/BPZ completo.';end if;

 with filtered as materialized (

  select d.* from public.picking_documents d

  where (p_scope='all' or d.status='confirmed')
 and (nullif(btrim(p_supplier),'') is null or exists(select 1 from jsonb_array_elements(d.items) i where strpos(lower(coalesce(i->>'supplier_name','')),lower(btrim(p_supplier)))>0))
 and (nullif(btrim(p_reference),'') is null or exists(select 1 from jsonb_array_elements(d.items) i where strpos(upper(coalesce(i->>'manufacturer_reference','')||' '||coalesce(i->>'drawing_code','')),upper(btrim(p_reference)))>0))
 and (nullif(btrim(p_order),'') is null or exists(select 1 from jsonb_array_elements(d.items) i where upper(btrim(p_order)) in (i->>'source_order',i->>'purchase_order_full',i->>'purchase_order'))) and (n is null or d.number=n)

   and (project_code is null or translate(btrim(d.project,E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ')=project_code)

   and (station_code is null or translate(btrim(d.station,E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ')=station_code)

   and (p_from is null or d.confirmed_at >= (p_from::timestamp at time zone 'America/Sao_Paulo'))

   and (p_to is null or d.confirmed_at < ((p_to+1)::timestamp at time zone 'America/Sao_Paulo'))

   and (bma_code is null or exists(select 1 from jsonb_array_elements(d.items) i where upper(btrim(i->>'code'))=bma_code))

 ), page_rows as (

  select id,number,owner_id,responsible,project,station,status,import_state,created_at,confirmed_at,

   jsonb_array_length(items) as item_count,jsonb_array_length(boxes) as box_count,

   coalesce((select sum((i->>'qty')::numeric) from jsonb_array_elements(items) i),0) as total_qty

  from filtered order by case when p_scope='all' then number end desc,confirmed_at desc nulls last,number desc

  limit 20 offset (p_page::bigint-1)*20

 )

 select jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(r) order by case when p_scope='all' then number end desc,confirmed_at desc nulls last,number desc) from page_rows r),'[]'::jsonb),

  'total',(select count(*) from filtered),'page',p_page,'page_size',20) into result;

 return result;

end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: search_picking_documents_v3(text,text,text,text,date,date,integer,text,text,text,text)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.search_picking_documents_v3(p_number text DEFAULT NULL::text, p_project text DEFAULT NULL::text, p_station text DEFAULT NULL::text, p_bma text DEFAULT NULL::text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_page integer DEFAULT 1, p_scope text DEFAULT 'confirmed'::text, p_supplier text DEFAULT NULL::text, p_reference text DEFAULT NULL::text, p_order text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$

declare result jsonb; n bigint; project_code text; station_code text; bma_code text;

begin

 if auth.uid() is null or not exists(select 1 from public.app_members where user_id=auth.uid() and active)

 then raise exception using errcode='42501',message='Usuário não autorizado no almoxarifado.';end if;

 if p_page is null or p_page<1 or p_scope is null or p_scope not in ('confirmed','all','draft','cancelled')

 or (p_from is not null and not isfinite(p_from)) or (p_to is not null and not isfinite(p_to))

 or p_from>p_to then raise exception using errcode='22023',message='Página ou intervalo de datas inválido.';end if;

 if nullif(btrim(p_number),'') is not null then

  if btrim(p_number) !~ '^[0-9]{1,30}$' or btrim(p_number)::numeric>9223372036854775807

  then raise exception using errcode='22023',message='Número do romaneio inválido.';end if;

  n:=btrim(p_number)::bigint;

 end if;

 -- Same ASCII whitespace/case normalization as destination_code; keep leading zeros.

 project_code:=nullif(translate(btrim(coalesce(p_project,''),E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ'),'');

 station_code:=nullif(translate(btrim(coalesce(p_station,''),E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ'),'');

 bma_code:=nullif(upper(btrim(coalesce(p_bma,''))),'');

 if length(project_code)>120 or length(station_code)>120 or (bma_code is not null and bma_code !~ '^(BMA|BPZ)[0-9]{7}$')

 then raise exception using errcode='22023',message='Informe projeto/estação válidos e o código BMA/BPZ completo.';end if;

 with filtered as materialized (

  select d.* from public.picking_documents d

  where ((p_scope='all' and d.status<>'cancelled') or d.status=p_scope)
 and (nullif(btrim(p_supplier),'') is null or exists(select 1 from jsonb_array_elements(d.items) i where strpos(lower(coalesce(i->>'supplier_name','')),lower(btrim(p_supplier)))>0))
 and (nullif(btrim(p_reference),'') is null or exists(select 1 from jsonb_array_elements(d.items) i where strpos(upper(coalesce(i->>'manufacturer_reference','')||' '||coalesce(i->>'drawing_code','')),upper(btrim(p_reference)))>0))
 and (nullif(btrim(p_order),'') is null or exists(select 1 from jsonb_array_elements(d.items) i where upper(btrim(p_order)) in (i->>'source_order',i->>'purchase_order_full',i->>'purchase_order'))) and (n is null or d.number=n)

   and (project_code is null or translate(btrim(d.project,E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ')=project_code)

   and (station_code is null or translate(btrim(d.station,E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ')=station_code)

   and (p_from is null or (case when p_scope='cancelled' then d.cancelled_at when p_scope='draft' then d.created_at else d.confirmed_at end) >= (p_from::timestamp at time zone 'America/Sao_Paulo'))

   and (p_to is null or (case when p_scope='cancelled' then d.cancelled_at when p_scope='draft' then d.created_at else d.confirmed_at end) < ((p_to+1)::timestamp at time zone 'America/Sao_Paulo'))

   and (bma_code is null or exists(select 1 from jsonb_array_elements(d.items) i where upper(btrim(i->>'code'))=bma_code))

 ), page_rows as (

  select id,number,owner_id,responsible,project,station,status,import_state,created_at,confirmed_at,cancelled_at,cancelled_by,cancellation_reason,

   jsonb_array_length(items) as item_count,jsonb_array_length(boxes) as box_count,

   coalesce((select sum((i->>'qty')::numeric) from jsonb_array_elements(items) i),0) as total_qty

  from filtered order by case when p_scope='all' then number end desc,confirmed_at desc nulls last,number desc

  limit 20 offset (p_page::bigint-1)*20

 )

 select jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(r) order by case when p_scope='all' then number end desc,confirmed_at desc nulls last,number desc) from page_rows r),'[]'::jsonb),

  'total',(select count(*) from filtered),'page',p_page,'page_size',20) into result;

 return result;

end $function$
;

-- Verified exact deployed definition: smart_private.item_duplicate_review(uuid,jsonb)
do $verify$ begin if replace(pg_get_functiondef('smart_private.item_duplicate_review(uuid,jsonb)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION smart_private.item_duplicate_review(p_document uuid, p_item jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare matches jsonb; total bigint; fingerprint text;
begin
 with candidates as (
 select d.id document_id,d.number document_number,i->>'id' item_id,i->>'code' code,i->>'project' project,i->>'station' station,
 coalesce(a.source_order,i->>'source_order',i->>'purchase_order','') purchase_order,coalesce(i->>'source_line',i->>'purchase_order_item','') purchase_order_item,
 i->'qty' qty,case when a.item_id is not null then 'PDF' else coalesce(i->>'source','Legado') end source
 from public.picking_documents d cross join lateral jsonb_array_elements(d.items) i
 left join (select x.item_id,l.order_number source_order from smart_private.pdf_order_allocations x join smart_private.pdf_order_lines l on l.id=x.line_id where x.cancelled_at is null) a on a.item_id::text=i->>'id'
 where d.import_state is distinct from 'cancelled' and i->>'code'=p_item->>'code'
 and smart_private.destination_code(i->>'project')=smart_private.destination_code(p_item->>'project')
 and smart_private.destination_code(i->>'station')=smart_private.destination_code(p_item->>'station')
 and not (d.id=p_document and i->>'id'=p_item->>'id')
 ), summary as (select count(*) n,md5(coalesce(jsonb_agg(to_jsonb(c) order by document_id,item_id)::text,'[]')) digest from candidates c)
 select s.n,md5(jsonb_build_object('document',p_document,'item',p_item->>'id','code',p_item->>'code','project',smart_private.destination_code(p_item->>'project'),'station',smart_private.destination_code(p_item->>'station'),'order',coalesce(p_item->>'purchase_order',''),'line',coalesce(p_item->>'purchase_order_item',''),'qty',p_item->'qty','matches',s.digest)::text),
 (select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select * from candidates order by document_id,item_id limit 20) x)
 into total,fingerprint,matches from summary s;
 return jsonb_build_object('total',total,'matches',matches,'fingerprint',fingerprint);
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: smart_private.item_duplicate_review(uuid,jsonb)';end if;end $verify$;
CREATE OR REPLACE FUNCTION smart_private.item_duplicate_review(p_document uuid, p_item jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare matches jsonb; total bigint; fingerprint text;
begin
 with candidates as (
 select d.id document_id,d.number document_number,i->>'id' item_id,i->>'code' code,i->>'project' project,i->>'station' station,
 coalesce(a.source_order,i->>'source_order',i->>'purchase_order','') purchase_order,coalesce(i->>'source_line',i->>'purchase_order_item','') purchase_order_item,
 i->'qty' qty,case when a.item_id is not null then 'PDF' else coalesce(i->>'source','Legado') end source
 from public.picking_documents d cross join lateral jsonb_array_elements(d.items) i
 left join (select x.item_id,l.order_number source_order from smart_private.pdf_order_allocations x join smart_private.pdf_order_lines l on l.id=x.line_id where x.cancelled_at is null) a on a.item_id::text=i->>'id'
 where d.status<>'cancelled' and d.import_state is distinct from 'cancelled' and i->>'code'=p_item->>'code'
 and smart_private.destination_code(i->>'project')=smart_private.destination_code(p_item->>'project')
 and smart_private.destination_code(i->>'station')=smart_private.destination_code(p_item->>'station')
 and not (d.id=p_document and i->>'id'=p_item->>'id')
 ), summary as (select count(*) n,md5(coalesce(jsonb_agg(to_jsonb(c) order by document_id,item_id)::text,'[]')) digest from candidates c)
 select s.n,md5(jsonb_build_object('document',p_document,'item',p_item->>'id','code',p_item->>'code','project',smart_private.destination_code(p_item->>'project'),'station',smart_private.destination_code(p_item->>'station'),'order',coalesce(p_item->>'purchase_order',''),'line',coalesce(p_item->>'purchase_order_item',''),'qty',p_item->'qty','matches',s.digest)::text),
 (select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select * from candidates order by document_id,item_id limit 20) x)
 into total,fingerprint,matches from summary s;
 return jsonb_build_object('total',total,'matches',matches,'fingerprint',fingerprint);
end $function$
;

-- Verified exact deployed definition: supplier_suggestions()
do $verify$ begin if replace(pg_get_functiondef('supplier_suggestions()'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.supplier_suggestions()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$declare r jsonb;begin perform smart_private.require_operator();select coalesce(jsonb_agg(to_jsonb(s)),'[]') into r from (select distinct i->>'supplier_code' supplier_code,i->>'supplier_name' supplier_name from public.picking_documents d cross join lateral jsonb_array_elements(d.items) i where btrim(coalesce(i->>'supplier_name',''))<>'' order by 2 limit 200) s;return r;end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: supplier_suggestions()';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.supplier_suggestions()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$declare r jsonb;begin perform smart_private.require_operator();select coalesce(jsonb_agg(to_jsonb(s)),'[]') into r from (select distinct i->>'supplier_code' supplier_code,i->>'supplier_name' supplier_name from public.picking_documents d cross join lateral jsonb_array_elements(d.items) i where d.status<>'cancelled' and d.import_state is distinct from 'cancelled' and btrim(coalesce(i->>'supplier_name',''))<>'' order by 2 limit 200) s;return r;end $function$
;

-- Verified exact deployed definition: lookup_item_metadata(text,text,text,text,text)
do $verify$ begin if replace(pg_get_functiondef('lookup_item_metadata(text,text,text,text,text)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.lookup_item_metadata(p_code text, p_order text, p_line text, p_project text, p_station text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare matches jsonb;begin perform smart_private.require_operator();
 if coalesce(p_code,'') !~ '^(BMA|BPZ)[0-9]{7}$' or coalesce(p_line,'') !~ '^[0-9]{1,20}$' or coalesce(p_order,'') !~ '^([A-Z]{2}[0-9]{1,20}|[0-9]{1,40})$' then raise exception 'Informe código, pedido e linha completos.';end if;
 select coalesce(jsonb_agg(to_jsonb(m)),'[]') into matches from (select distinct l.id,l.order_number,l.original from smart_private.pdf_order_lines l join smart_private.pdf_order_allocations a on a.line_id=l.id where a.cancelled_at is null and l.code=p_code and l.original_line=p_line and (l.order_number=p_order or substring(l.order_number from 3)=p_order) and a.corrected->>'project'=smart_private.destination_code(p_project) and a.corrected->>'station'=smart_private.destination_code(p_station)) m;
 if jsonb_array_length(matches)<>1 then return jsonb_build_object('matches',jsonb_array_length(matches));end if;
 return jsonb_build_object('matches',1,'metadata',smart_private.item_metadata(matches->0->'original')||jsonb_build_object('purchase_order_full',matches->0->>'order_number'));
 end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: lookup_item_metadata(text,text,text,text,text)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.lookup_item_metadata(p_code text, p_order text, p_line text, p_project text, p_station text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare matches jsonb;begin perform smart_private.require_operator();
 if coalesce(p_code,'') !~ '^(BMA|BPZ)[0-9]{7}$' or coalesce(p_line,'') !~ '^[0-9]{1,20}$' or coalesce(p_order,'') !~ '^([A-Z]{2}[0-9]{1,20}|[0-9]{1,40})$' then raise exception 'Informe código, pedido e linha completos.';end if;
 select coalesce(jsonb_agg(to_jsonb(m)),'[]') into matches from (select distinct l.id,l.order_number,l.original from smart_private.pdf_order_lines l join smart_private.pdf_order_allocations a on a.line_id=l.id where a.cancelled_at is null and exists(select 1 from public.picking_documents d where d.id=a.document_id and d.status<>'cancelled') and l.code=p_code and l.original_line=p_line and (l.order_number=p_order or substring(l.order_number from 3)=p_order) and a.corrected->>'project'=smart_private.destination_code(p_project) and a.corrected->>'station'=smart_private.destination_code(p_station)) m;
 if jsonb_array_length(matches)<>1 then return jsonb_build_object('matches',jsonb_array_length(matches));end if;
 return jsonb_build_object('matches',1,'metadata',smart_private.item_metadata(matches->0->'original')||jsonb_build_object('purchase_order_full',matches->0->>'order_number'));
 end $function$
;

-- Verified exact deployed definition: get_physical_box(uuid)
do $verify$ begin if replace(pg_get_functiondef('get_physical_box(uuid)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.get_physical_box(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare box smart_private.physical_boxes; result jsonb;
begin
 perform smart_private.require_member();
 select * into box from smart_private.physical_boxes where id=p_id;
 if not found then raise exception 'Caixa física não encontrada.'; end if;
 with linked as materialized (
 select d.id,d.number,d.status,d.responsible,d.created_at,d.items,b->>'id' as volume_id
 from public.picking_documents d
 cross join lateral jsonb_array_elements(d.boxes) b
 where d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',p_id::text))
 and b->>'physical_box_id'=p_id::text
 ), entries as (
 select d.id as document_id,d.number as document_number,d.status,d.responsible,d.created_at,
 i->>'id' as item_id,i->>'code' as code,(i->>'qty')::numeric as qty,
 i->>'supplier_code' as supplier_code,i->>'supplier_name' as supplier_name,i->>'manufacturer_reference' as manufacturer_reference,i->>'drawing_code' as drawing_code,i->>'order_sequence' as order_sequence,i->>'invoice_number' as invoice_number,i->>'purchase_order' as purchase_order,i->>'source_order' as source_order,i->>'source_line' as source_line,
 i->>'purchase_order_item' as purchase_order_item,i->>'scanned_at' as scanned_at,
 coalesce(i->>'operator',d.responsible) as operator
 from linked d cross join lateral jsonb_array_elements(d.items) i where i->>'box'=d.volume_id
 )
 select jsonb_build_object('box',smart_private.physical_box_public(box),
 'documents',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'number',number,'status',status) order by number),'[]') from linked),
 'items',(select coalesce(jsonb_agg(to_jsonb(e) order by document_number,scanned_at,item_id),'[]') from entries e),
 'total_units',(select coalesce(sum(qty),0) from entries)) into result;
 return result;
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: get_physical_box(uuid)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.get_physical_box(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare box smart_private.physical_boxes; result jsonb;
begin
 perform smart_private.require_member();
 select * into box from smart_private.physical_boxes where id=p_id;
 if exists(select 1 from public.picking_documents d where d.status='cancelled' and d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',p_id::text))) then raise exception 'Vínculo físico histórico com separação cancelada exige conferência administrativa.';end if;
 if not found then raise exception 'Caixa física não encontrada.'; end if;
 with linked as materialized (
 select d.id,d.number,d.status,d.responsible,d.created_at,d.items,b->>'id' as volume_id
 from public.picking_documents d
 cross join lateral jsonb_array_elements(d.boxes) b
 where d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',p_id::text))
 and b->>'physical_box_id'=p_id::text
 ), entries as (
 select d.id as document_id,d.number as document_number,d.status,d.responsible,d.created_at,
 i->>'id' as item_id,i->>'code' as code,(i->>'qty')::numeric as qty,
 i->>'supplier_code' as supplier_code,i->>'supplier_name' as supplier_name,i->>'manufacturer_reference' as manufacturer_reference,i->>'drawing_code' as drawing_code,i->>'order_sequence' as order_sequence,i->>'invoice_number' as invoice_number,i->>'purchase_order' as purchase_order,i->>'source_order' as source_order,i->>'source_line' as source_line,
 i->>'purchase_order_item' as purchase_order_item,i->>'scanned_at' as scanned_at,
 coalesce(i->>'operator',d.responsible) as operator
 from linked d cross join lateral jsonb_array_elements(d.items) i where i->>'box'=d.volume_id
 )
 select jsonb_build_object('box',smart_private.physical_box_public(box),
 'documents',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'number',number,'status',status) order by number),'[]') from linked),
 'items',(select coalesce(jsonb_agg(to_jsonb(e) order by document_number,scanned_at,item_id),'[]') from entries e),
 'total_units',(select coalesce(sum(qty),0) from entries)) into result;
 return result;
end $function$
;

-- Verified exact deployed definition: cancel_pdf_import(uuid,text)
do $verify$ begin if replace(pg_get_functiondef('cancel_pdf_import(uuid,text)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.cancel_pdf_import(p_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b smart_private.pdf_import_batches;
begin
 perform smart_private.require_operator();perform pg_advisory_xact_lock(20261123);
 select * into b from smart_private.pdf_import_batches where id=p_id for update;
 if b.id is null or (b.actor_id<>auth.uid() and not smart_private.is_member(true)) or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Cancelamento não autorizado ou sem justificativa.';end if;
 if b.state='cancelled' then return;end if;
 perform 1 from public.picking_documents where id in(select document_id from smart_private.pdf_order_allocations where batch_id=p_id) order by id for update;
 if exists(select 1 from public.picking_documents d join smart_private.pdf_order_allocations a on a.document_id=d.id where a.batch_id=p_id and (d.import_state is distinct from 'pending' or d.status<>'draft')) then raise exception 'Somente lotes com todas as separações pendentes podem ser cancelados.';end if;
 update public.picking_documents set import_state='cancelled' where id in(select document_id from smart_private.pdf_order_allocations where batch_id=p_id);
 update smart_private.pdf_order_allocations set cancelled_at=now() where batch_id=p_id;
 update smart_private.pdf_import_batches set state='cancelled' where id=p_id;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'pdf.cancel',p_id::text,jsonb_build_object('reason',p_reason));
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: cancel_pdf_import(uuid,text)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.cancel_pdf_import(p_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b smart_private.pdf_import_batches;
begin
 perform smart_private.require_operator();perform pg_advisory_xact_lock(20261123);
 select * into b from smart_private.pdf_import_batches where id=p_id for update;
 if b.id is null or (b.actor_id<>auth.uid() and not smart_private.is_member(true)) or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Cancelamento não autorizado ou sem justificativa.';end if;
 if b.state='cancelled' then return;end if;
 perform 1 from public.picking_documents where id in(select document_id from smart_private.pdf_order_allocations where batch_id=p_id) order by id for update;
 if exists(select 1 from public.picking_documents d join smart_private.pdf_order_allocations a on a.document_id=d.id where a.batch_id=p_id and d.status<>'cancelled' and (d.import_state is distinct from 'pending' or d.status<>'draft')) then raise exception 'Somente lotes com todas as separações pendentes podem ser cancelados.';end if;
 update public.picking_documents set import_state='cancelled' where status='draft' and id in(select document_id from smart_private.pdf_order_allocations where batch_id=p_id);
 update smart_private.pdf_order_allocations set cancelled_at=now() where batch_id=p_id and cancelled_at is null;
 update smart_private.pdf_import_batches set state='cancelled' where id=p_id;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'pdf.cancel',p_id::text,jsonb_build_object('reason',p_reason));
end $function$
;

-- Verified exact deployed definition: pdf_import_details(uuid)
do $verify$ begin if replace(pg_get_functiondef('pdf_import_details(uuid)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION public.pdf_import_details(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform smart_private.require_member(false);
 return jsonb_build_object('allocations',(select coalesce(jsonb_agg(jsonb_build_object('document',a.document_id,'item',a.item_id,'quantity',a.quantity,'cancelled_at',a.cancelled_at,'order',l.order_number,'line',l.original_line,'code',l.code,'correction',a.corrected,'reason',a.reason)),'[]') from smart_private.pdf_order_allocations a join smart_private.pdf_order_lines l on l.id=a.line_id where a.batch_id=p_id),
 'audit',case when smart_private.is_member(true) then (select coalesce(jsonb_agg(jsonb_build_object('actor',actor_id,'at',created_at,'action',action,'details',details)),'[]') from smart_private.audit_log where action like 'pdf.%' and (details->>'batch'=p_id::text or target_id=p_id::text or target_id in(select line_id::text from smart_private.pdf_order_allocations where batch_id=p_id))) else '[]'::jsonb end);
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição vigente divergente: pdf_import_details(uuid)';end if;end $verify$;
CREATE OR REPLACE FUNCTION public.pdf_import_details(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform smart_private.require_member(false);
 return jsonb_build_object('documents',(select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'number',d.number,'status',d.status,'import_state',d.import_state,'cancelled_at',d.cancelled_at,'cancellation_reason',d.cancellation_reason) order by d.number),'[]') from public.picking_documents d where d.id in(select document_id from smart_private.pdf_order_allocations where batch_id=p_id)), 'allocations',(select coalesce(jsonb_agg(jsonb_build_object('document',a.document_id,'item',a.item_id,'quantity',a.quantity,'cancelled_at',a.cancelled_at,'order',l.order_number,'line',l.original_line,'code',l.code,'correction',a.corrected,'reason',a.reason)),'[]') from smart_private.pdf_order_allocations a join smart_private.pdf_order_lines l on l.id=a.line_id where a.batch_id=p_id),
 'audit',case when smart_private.is_member(true) then (select coalesce(jsonb_agg(jsonb_build_object('actor',actor_id,'at',created_at,'action',action,'details',details)),'[]') from smart_private.audit_log where action like 'pdf.%' and (details->>'batch'=p_id::text or target_id=p_id::text or target_id in(select line_id::text from smart_private.pdf_order_allocations where batch_id=p_id))) else '[]'::jsonb end);
end $function$
;


do $verify$ begin if replace(pg_get_functiondef('smart_private.save_picking_impl(uuid,text,text,jsonb,jsonb,bigint)'::regprocedure),E'\r\n',E'\n') <> replace($expected$CREATE OR REPLACE FUNCTION smart_private.save_picking_impl(p_id uuid, p_project text, p_station text, p_boxes jsonb, p_items jsonb, p_revision bigint)
 RETURNS picking_documents
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare doc public.picking_documents; item jsonb; previous_item jsonb; normalized jsonb := '[]'; operator_name text; target_project text; target_station text; invoice text; old_bindings jsonb; new_bindings jsonb; invoice_changes jsonb;
begin
 perform smart_private.require_operator();perform pg_advisory_xact_lock(20261123);
 select full_name into operator_name from public.app_members where user_id=auth.uid() and active;
 if operator_name is null then raise exception 'Usuário não autorizado.'; end if;
 select * into doc from public.picking_documents where id=p_id for update;
 if doc.id is null or doc.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.'; end if;
 if doc.status<>'draft' then raise exception 'Romaneio já confirmado.'; end if;
 if p_revision is not null and doc.revision<>p_revision then
  raise exception using errcode='P4093',message='Esta separação foi atualizada em outra aba. Reabra o rascunho e tente novamente.';
 end if;
 if p_project is null or p_station is null or length(p_project)>120 or length(p_station)>120 then raise exception 'Projeto ou estação inválido.'; end if;
 if p_boxes is null or p_items is null or jsonb_typeof(p_boxes)<>'array' or jsonb_typeof(p_items)<>'array' then raise exception 'Formato inválido.'; end if;
 if jsonb_array_length(p_boxes)<1 or jsonb_array_length(p_boxes)>100 or jsonb_array_length(p_items)>5000 then raise exception 'Limite de volumes ou itens excedido.'; end if;
 if exists(select 1 from jsonb_array_elements(p_boxes) b where coalesce(b->>'id','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or coalesce(trim(b->>'name'),'')='' or length(b->>'name')>60)
 or (select count(distinct b->>'id') from jsonb_array_elements(p_boxes) b)<>jsonb_array_length(p_boxes)
 or (select count(distinct b->>'name') from jsonb_array_elements(p_boxes) b)<>jsonb_array_length(p_boxes)
 then raise exception 'Caixas inválidas ou duplicadas.'; end if;
 if (select count(distinct i->>'id') from jsonb_array_elements(p_items) i)<>jsonb_array_length(p_items) then raise exception 'IDs de itens duplicados.'; end if;
 target_project:=smart_private.destination_code(p_project);target_station:=smart_private.destination_code(p_station);
 if jsonb_array_length(p_items)>0 then
  target_project:=coalesce(nullif(target_project,''),nullif(smart_private.destination_code(doc.project),''),smart_private.destination_code(p_items->0->>'project'));
  target_station:=coalesce(nullif(target_station,''),nullif(smart_private.destination_code(doc.station),''),smart_private.destination_code(p_items->0->>'station'));
  if ((jsonb_array_length(doc.items)>0 or smart_private.destination_code(doc.project)<>'') and smart_private.destination_code(doc.project)<>target_project)
   or ((jsonb_array_length(doc.items)>0 or smart_private.destination_code(doc.station)<>'') and smart_private.destination_code(doc.station)<>target_station)
  then raise exception using errcode='P4224',message='Projeto e estação de referência não podem ser alterados ao registrar peças. Antes da primeira peça, salve o destino desejado; após a primeira, remova todas as peças para redefini-lo.';end if;
  if smart_private.destination_mismatch(doc.project,doc.station,doc.items) and exists(select 1 from jsonb_array_elements(p_items) n where not exists(select 1 from jsonb_array_elements(doc.items) o where o->>'id'=n->>'id'))
  then raise exception using errcode='P4223',message='Rascunho com destinos inconsistentes. Novas inclusões estão bloqueadas até a regularização controlada.';end if;
  perform smart_private.assert_uniform_destination(target_project,target_station,p_items);
 end if;
 old_bindings:=smart_private.physical_box_bindings(doc.boxes);
 new_bindings:=smart_private.physical_box_bindings(p_boxes);
 if p_revision is null and (old_bindings<>'{}'::jsonb or new_bindings<>'{}'::jsonb
   or exists(select 1 from jsonb_array_elements(doc.items || p_items) i where coalesce(i->>'invoice_number','')<>'')) then
  raise exception using errcode='P4093',message='Atualize a página para editar separações com caixa física ou Nota Fiscal.';
 end if;
 if old_bindings<>'{}'::jsonb and
    (target_project<>smart_private.destination_code(doc.project) or target_station<>smart_private.destination_code(doc.station)) then
  raise exception 'Desvincule as caixas físicas antes de redefinir o destino.';
 end if;
 perform smart_private.check_physical_boxes(p_boxes,target_project,target_station);
 -- The printable code is immutable and copied from the locked registry, never
 -- trusted from the browser. The UUID remains the only relationship key.
 select jsonb_agg((v.value-'physical_box_code') || case when b.id is not null
    then jsonb_build_object('physical_box_code',b.code) else '{}'::jsonb end order by v.ordinality)
 into p_boxes
 from jsonb_array_elements(p_boxes) with ordinality v
 left join smart_private.physical_boxes b on b.id=(v.value->>'physical_box_id')::uuid;
 for item in select value from jsonb_array_elements(p_items) loop
 item:=item||jsonb_build_object('code',upper(btrim(item->>'code')));
 if coalesce(item->>'id','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or coalesce(item->>'code','') !~ '^(BMA|BPZ)[0-9]{7}$'
 or coalesce(trim(item->>'project'),'')='' or length(item->>'project')>120
 or coalesce(trim(item->>'station'),'')='' or length(item->>'station')>120
 or coalesce(item->>'qty','') !~ '^[0-9]{1,6}(\.[0-9]{1,2})?$' then raise exception 'Dados da peça inválidos.'; end if;
 if (item->>'qty')::numeric<=0 or (item->>'qty')::numeric>999999 then raise exception 'Quantidade inválida.'; end if;
 if coalesce(item->>'purchase_order','')<>'' or coalesce(item->>'purchase_order_item','')<>'' then
 if coalesce(item->>'purchase_order','') !~ '^([A-Z]{2}[0-9]{1,20}|[0-9]{1,40})$' or coalesce(item->>'purchase_order_item','') !~ '^[0-9]{1,20}$' then raise exception 'Pedido de compras ou item inválido.'; end if;
 end if;
 if length(coalesce(item->>'qr_prefix',''))>80 then raise exception 'Prefixo QR inválido.'; end if;
 if not exists(select 1 from jsonb_array_elements(p_boxes) b where b->>'id'=item->>'box') then raise exception 'Caixa não encontrada.'; end if;
 select value into previous_item from jsonb_array_elements(doc.items) where value->>'id'=item->>'id';
 if item ? 'invoice_number' and jsonb_typeof(item->'invoice_number') is distinct from 'string' then
  raise exception 'Nota Fiscal inválida.';
 end if;
 invoice:=btrim(coalesce(item->>'invoice_number',previous_item->>'invoice_number',''));
 if invoice<>'' and invoice !~ '^[A-Za-z0-9][A-Za-z0-9 ./_:-]{0,59}$' then
  raise exception 'Nota Fiscal inválida: até 60 caracteres, começando por letra ou número.';
 end if;
 normalized := normalized || jsonb_build_array(jsonb_build_object(
 'id',item->>'id','code',item->>'code','project',smart_private.destination_code(item->>'project'),'station',smart_private.destination_code(item->>'station'),
 'qty',(item->>'qty')::numeric,'box',item->>'box',
 'purchase_order',coalesce(item->>'purchase_order',''),'purchase_order_item',coalesce(item->>'purchase_order_item',''),
 'invoice_number',invoice,'qr_prefix',coalesce(item->>'qr_prefix',''),
 'scanned_at',coalesce(previous_item->>'scanned_at',now()::text),
 'operator',coalesce(previous_item->>'operator',operator_name)
 ) || (select coalesce(jsonb_object_agg(k,case when item ? k then item->k else previous_item->k end),'{}') from unnest(array['source','source_order','source_line','pdf_allocation_id','duplicate_ack','supplier_name','supplier_code','manufacturer_reference','manufacturer_name','drawing_code','order_sequence','purchase_order_full','destination_type','supplier_change_origin']) k where item ? k or (k<>'duplicate_ack' and previous_item ? k)));
 end loop;
 select jsonb_agg(jsonb_build_object('item_id',n->>'id','before',coalesce(o->>'invoice_number',''),'after',coalesce(n->>'invoice_number','')) order by n->>'id')
 into invoice_changes from jsonb_array_elements(normalized) n
 left join jsonb_array_elements(doc.items) o on o->>'id'=n->>'id'
 where coalesce(n->>'invoice_number','')<>coalesce(o->>'invoice_number','');
 if invoice_changes is not null then
  insert into smart_private.audit_log(actor_id,action,target_id,details)
   values(auth.uid(),'picking.invoice',p_id::text,jsonb_build_object('changes',invoice_changes));
 end if;
 if old_bindings<>new_bindings then
  insert into smart_private.audit_log(actor_id,action,target_id,details)
   values(auth.uid(),'picking.physical_boxes',p_id::text,jsonb_build_object('before',old_bindings,'after',new_bindings));
 end if;
 update smart_private.physical_boxes b set status='in_use',updated_at=now()
 where b.id in (
  select (v->>'physical_box_id')::uuid from jsonb_array_elements(p_boxes) v
   where v ? 'physical_box_id' and exists(select 1 from jsonb_array_elements(normalized) i where i->>'box'=v->>'id'));
 update public.picking_documents set project=target_project,station=target_station,boxes=p_boxes,items=normalized,revision=revision+1
  where id=p_id returning * into doc;
 return doc;
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Salvamento vigente divergente.';end if;end $verify$;
CREATE OR REPLACE FUNCTION smart_private.save_picking_impl(p_id uuid, p_project text, p_station text, p_boxes jsonb, p_items jsonb, p_revision bigint)
 RETURNS picking_documents
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare released record; doc public.picking_documents; item jsonb; previous_item jsonb; normalized jsonb := '[]'; operator_name text; target_project text; target_station text; invoice text; old_bindings jsonb; new_bindings jsonb; invoice_changes jsonb;
begin
 perform smart_private.require_operator();perform pg_advisory_xact_lock(20261123);
 select full_name into operator_name from public.app_members where user_id=auth.uid() and active;
 if operator_name is null then raise exception 'Usuário não autorizado.'; end if;
 select * into doc from public.picking_documents where id=p_id for update;
 if doc.id is null or doc.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.'; end if;
 if doc.status<>'draft' then raise exception 'Romaneio já confirmado.'; end if;
 if p_revision is not null and doc.revision<>p_revision then
  raise exception using errcode='P4093',message='Esta separação foi atualizada em outra aba. Reabra o rascunho e tente novamente.';
 end if;
 if p_project is null or p_station is null or length(p_project)>120 or length(p_station)>120 then raise exception 'Projeto ou estação inválido.'; end if;
 if p_boxes is null or p_items is null or jsonb_typeof(p_boxes)<>'array' or jsonb_typeof(p_items)<>'array' then raise exception 'Formato inválido.'; end if;
 if jsonb_array_length(p_boxes)<1 or jsonb_array_length(p_boxes)>100 or jsonb_array_length(p_items)>5000 then raise exception 'Limite de volumes ou itens excedido.'; end if;
 if exists(select 1 from jsonb_array_elements(p_boxes) b where coalesce(b->>'id','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or coalesce(trim(b->>'name'),'')='' or length(b->>'name')>60)
 or (select count(distinct b->>'id') from jsonb_array_elements(p_boxes) b)<>jsonb_array_length(p_boxes)
 or (select count(distinct b->>'name') from jsonb_array_elements(p_boxes) b)<>jsonb_array_length(p_boxes)
 then raise exception 'Caixas inválidas ou duplicadas.'; end if;
 if (select count(distinct i->>'id') from jsonb_array_elements(p_items) i)<>jsonb_array_length(p_items) then raise exception 'IDs de itens duplicados.'; end if;
 target_project:=smart_private.destination_code(p_project);target_station:=smart_private.destination_code(p_station);
 if jsonb_array_length(p_items)>0 then
  target_project:=coalesce(nullif(target_project,''),nullif(smart_private.destination_code(doc.project),''),smart_private.destination_code(p_items->0->>'project'));
  target_station:=coalesce(nullif(target_station,''),nullif(smart_private.destination_code(doc.station),''),smart_private.destination_code(p_items->0->>'station'));
  if ((jsonb_array_length(doc.items)>0 or smart_private.destination_code(doc.project)<>'') and smart_private.destination_code(doc.project)<>target_project)
   or ((jsonb_array_length(doc.items)>0 or smart_private.destination_code(doc.station)<>'') and smart_private.destination_code(doc.station)<>target_station)
  then raise exception using errcode='P4224',message='Projeto e estação de referência não podem ser alterados ao registrar peças. Antes da primeira peça, salve o destino desejado; após a primeira, remova todas as peças para redefini-lo.';end if;
  if smart_private.destination_mismatch(doc.project,doc.station,doc.items) and exists(select 1 from jsonb_array_elements(p_items) n where not exists(select 1 from jsonb_array_elements(doc.items) o where o->>'id'=n->>'id'))
  then raise exception using errcode='P4223',message='Rascunho com destinos inconsistentes. Novas inclusões estão bloqueadas até a regularização controlada.';end if;
  perform smart_private.assert_uniform_destination(target_project,target_station,p_items);
 end if;
 old_bindings:=smart_private.physical_box_bindings(doc.boxes);
 new_bindings:=smart_private.physical_box_bindings(p_boxes);
 if p_revision is null and (old_bindings<>'{}'::jsonb or new_bindings<>'{}'::jsonb
   or exists(select 1 from jsonb_array_elements(doc.items || p_items) i where coalesce(i->>'invoice_number','')<>'')) then
  raise exception using errcode='P4093',message='Atualize a página para editar separações com caixa física ou Nota Fiscal.';
 end if;
 if old_bindings<>'{}'::jsonb and
    (target_project<>smart_private.destination_code(doc.project) or target_station<>smart_private.destination_code(doc.station)) then
  raise exception 'Desvincule as caixas físicas antes de redefinir o destino.';
 end if;
 if exists(select 1 from jsonb_each_text(old_bindings) v left join smart_private.physical_boxes b on b.id::text=v.value where b.id is null or b.project<>smart_private.destination_code(doc.project) or b.station<>smart_private.destination_code(doc.station)) then raise exception 'Vínculo físico histórico inconsistente exige conferência administrativa.';end if;
 -- Lock old and new references together in the existing UUID order, including unlinks.
 for released in select distinct b.id,b.status from smart_private.physical_boxes b join jsonb_array_elements(doc.boxes||p_boxes) v on v->>'physical_box_id'=b.id::text order by b.id loop
  perform 1 from smart_private.physical_boxes where id=released.id for update;
  if exists(select 1 from smart_private.physical_boxes where id=released.id and status='closed') or exists(select 1 from smart_private.physical_box_deliveries where physical_box_id=released.id) then raise exception 'Caixa física fechada ou entregue não pode ser desvinculada.';end if;
 end loop;
 perform smart_private.check_physical_boxes(p_boxes,target_project,target_station);
 -- The printable code is immutable and copied from the locked registry, never
 -- trusted from the browser. The UUID remains the only relationship key.
 select jsonb_agg((v.value-'physical_box_code') || case when b.id is not null
    then jsonb_build_object('physical_box_code',b.code) else '{}'::jsonb end order by v.ordinality)
 into p_boxes
 from jsonb_array_elements(p_boxes) with ordinality v
 left join smart_private.physical_boxes b on b.id=(v.value->>'physical_box_id')::uuid;
 for item in select value from jsonb_array_elements(p_items) loop
 item:=item||jsonb_build_object('code',upper(btrim(item->>'code')));
 if coalesce(item->>'id','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or coalesce(item->>'code','') !~ '^(BMA|BPZ)[0-9]{7}$'
 or coalesce(trim(item->>'project'),'')='' or length(item->>'project')>120
 or coalesce(trim(item->>'station'),'')='' or length(item->>'station')>120
 or coalesce(item->>'qty','') !~ '^[0-9]{1,6}(\.[0-9]{1,2})?$' then raise exception 'Dados da peça inválidos.'; end if;
 if (item->>'qty')::numeric<=0 or (item->>'qty')::numeric>999999 then raise exception 'Quantidade inválida.'; end if;
 if coalesce(item->>'purchase_order','')<>'' or coalesce(item->>'purchase_order_item','')<>'' then
 if coalesce(item->>'purchase_order','') !~ '^([A-Z]{2}[0-9]{1,20}|[0-9]{1,40})$' or coalesce(item->>'purchase_order_item','') !~ '^[0-9]{1,20}$' then raise exception 'Pedido de compras ou item inválido.'; end if;
 end if;
 if length(coalesce(item->>'qr_prefix',''))>80 then raise exception 'Prefixo QR inválido.'; end if;
 if not exists(select 1 from jsonb_array_elements(p_boxes) b where b->>'id'=item->>'box') then raise exception 'Caixa não encontrada.'; end if;
 select value into previous_item from jsonb_array_elements(doc.items) where value->>'id'=item->>'id';
 if item ? 'invoice_number' and jsonb_typeof(item->'invoice_number') is distinct from 'string' then
  raise exception 'Nota Fiscal inválida.';
 end if;
 invoice:=btrim(coalesce(item->>'invoice_number',previous_item->>'invoice_number',''));
 if invoice<>'' and invoice !~ '^[A-Za-z0-9][A-Za-z0-9 ./_:-]{0,59}$' then
  raise exception 'Nota Fiscal inválida: até 60 caracteres, começando por letra ou número.';
 end if;
 normalized := normalized || jsonb_build_array(jsonb_build_object(
 'id',item->>'id','code',item->>'code','project',smart_private.destination_code(item->>'project'),'station',smart_private.destination_code(item->>'station'),
 'qty',(item->>'qty')::numeric,'box',item->>'box',
 'purchase_order',coalesce(item->>'purchase_order',''),'purchase_order_item',coalesce(item->>'purchase_order_item',''),
 'invoice_number',invoice,'qr_prefix',coalesce(item->>'qr_prefix',''),
 'scanned_at',coalesce(previous_item->>'scanned_at',now()::text),
 'operator',coalesce(previous_item->>'operator',operator_name)
 ) || (select coalesce(jsonb_object_agg(k,case when item ? k then item->k else previous_item->k end),'{}') from unnest(array['source','source_order','source_line','pdf_allocation_id','duplicate_ack','supplier_name','supplier_code','manufacturer_reference','manufacturer_name','drawing_code','order_sequence','purchase_order_full','destination_type','supplier_change_origin']) k where item ? k or (k<>'duplicate_ack' and previous_item ? k)));
 end loop;
 select jsonb_agg(jsonb_build_object('item_id',n->>'id','before',coalesce(o->>'invoice_number',''),'after',coalesce(n->>'invoice_number','')) order by n->>'id')
 into invoice_changes from jsonb_array_elements(normalized) n
 left join jsonb_array_elements(doc.items) o on o->>'id'=n->>'id'
 where coalesce(n->>'invoice_number','')<>coalesce(o->>'invoice_number','');
 if invoice_changes is not null then
  insert into smart_private.audit_log(actor_id,action,target_id,details)
   values(auth.uid(),'picking.invoice',p_id::text,jsonb_build_object('changes',invoice_changes));
 end if;
 if old_bindings<>new_bindings then
  insert into smart_private.audit_log(actor_id,action,target_id,details)
   values(auth.uid(),'picking.physical_boxes',p_id::text,jsonb_build_object('before',old_bindings,'after',new_bindings));
 end if;
 update smart_private.physical_boxes b set status='in_use',updated_at=now()
 where b.id in (
  select (v->>'physical_box_id')::uuid from jsonb_array_elements(p_boxes) v
   where v ? 'physical_box_id' and exists(select 1 from jsonb_array_elements(normalized) i where i->>'box'=v->>'id'));
 update public.picking_documents set project=target_project,station=target_station,boxes=p_boxes,items=normalized,revision=revision+1
  where id=p_id returning * into doc;
 -- Separate authorized unlink flow; the cancellation RPC never changes a physical box.
 for released in select b.id,b.code from smart_private.physical_boxes b where b.status='in_use' and exists(select 1 from jsonb_each_text(old_bindings) v where v.value=b.id::text) and not exists(select 1 from public.picking_documents d where d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',b.id::text))) loop
  update smart_private.physical_boxes set status='available',updated_at=now() where id=released.id;
  insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'physical_box.release',released.id::text,jsonb_build_object('document',p_id,'code',released.code));
 end loop;
 return doc;
end $function$
;

CREATE OR REPLACE FUNCTION public.search_physical_boxes(p_code text DEFAULT NULL::text, p_name text DEFAULT NULL::text, p_project text DEFAULT NULL::text, p_station text DEFAULT NULL::text, p_bma text DEFAULT NULL::text, p_document_number text DEFAULT NULL::text, p_status text DEFAULT NULL::text, p_closed_by text DEFAULT NULL::text, p_date_type text DEFAULT 'created'::text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_page integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 result jsonb;
 box_code text:=nullif(lower(btrim(p_code)),'');
 box_name text:=nullif(lower(btrim(p_name)),'');
 project_code text:=nullif(smart_private.destination_code(p_project),'');
 station_code text:=nullif(smart_private.destination_code(p_station),'');
 closer text:=nullif(lower(btrim(p_closed_by)),'');
 bma text:=nullif(upper(btrim(p_bma)),'');
 manifest text:=nullif(btrim(p_document_number),'');
 manifest_number bigint;
 date_from timestamptz;
 date_until timestamptz;
begin
 perform smart_private.require_member();
 if p_page is null or p_page<1 or p_date_type is null or p_date_type not in ('created','closed')
  or (p_status is not null and p_status not in ('available','in_use','closed'))
  or length(box_code)>60 or length(box_name)>60 or length(closer)>120
  or length(project_code)>120 or length(station_code)>120
  or (bma is not null and bma !~ '^(BMA|BPZ)[0-9]{7}$')
  or (p_from is not null and not isfinite(p_from)) or (p_to is not null and not isfinite(p_to))
  or p_from>p_to then
  raise exception using errcode='22023',message='Filtros, página ou período inválidos.';
 end if;
 if manifest is not null then
  if manifest !~ '^[0-9]{1,30}$' then
   raise exception using errcode='22023',message='Número do romaneio inválido.';
  end if;
  if manifest::numeric>9223372036854775807 then
   raise exception using errcode='22023',message='Número do romaneio inválido.';
  end if;
  manifest_number:=manifest::bigint;
 end if;
 date_from:=p_from::timestamp at time zone 'America/Sao_Paulo';
 date_until:=(p_to::timestamp+interval '1 day') at time zone 'America/Sao_Paulo';

 with filtered as materialized (
  select b.id,b.code,b.name,b.project,b.station,b.status,b.created_at,
   d.closed_at,d.closed_by_name,
   case when d.physical_box_id is null then null
    when latest.state='sending' and latest.created_at<now()-interval '5 minutes' then 'uncertain'
    else coalesce(latest.state,'pending')
   end as email_state,
   case b.status when 'in_use' then 1 when 'available' then 2 else 3 end as status_order,
   coalesce(d.closed_at,b.created_at) as recent_at
  from smart_private.physical_boxes b
  left join smart_private.physical_box_deliveries d on d.physical_box_id=b.id
  left join lateral (
   select a.state,a.created_at from smart_private.physical_box_delivery_email_attempts a
   where a.physical_box_id=d.physical_box_id order by a.created_at desc,a.token desc limit 1
  ) latest on true
  where (box_code is null or strpos(lower(b.code),box_code)>0)
   and (box_name is null or strpos(lower(b.name),box_name)>0)
   and (project_code is null or b.project=project_code)
   and (station_code is null or b.station=station_code)
   and (p_status is null or b.status=p_status)
   and (closer is null or strpos(lower(d.closed_by_name),closer)>0)
   and (date_from is null or case when p_date_type='closed' then d.closed_at else b.created_at end >= date_from)
   and (date_until is null or case when p_date_type='closed' then d.closed_at else b.created_at end < date_until)
   and ((bma is null and manifest_number is null) or exists (
    select 1 from public.picking_documents doc
    where doc.status<>'cancelled' and doc.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',b.id::text))
     and (manifest_number is null or doc.number=manifest_number)
     and (bma is null or exists (
      select 1 from jsonb_array_elements(doc.boxes) v
      join lateral jsonb_array_elements(doc.items) i on i->>'box'=v->>'id'
      where v->>'physical_box_id'=b.id::text and upper(btrim(i->>'code'))=bma
     ))
   ))
 ), stats as (
  select count(*) as total,count(*) filter(where status='available') as available,
   count(*) filter(where status='in_use') as in_use,count(*) filter(where status='closed') as closed,
   count(*) filter(where status='closed' and email_state in ('pending','failed','uncertain')) as pending,
   count(*) filter(where status='closed' and email_state='sending') as sending
  from filtered
 ), bounds as (
  select least(p_page::bigint,greatest(1,(stats.total+19)/20)) as page from stats
 ), page_boxes as materialized (
  select * from filtered order by status_order,recent_at desc,code
  limit 20 offset ((select page from bounds)-1)*20
 ), page_totals as (
  select b.id,count(distinct doc.id) as document_count,count(i.value) as item_count,
   coalesce(sum((i.value->>'qty')::numeric),0) as total_units
  from page_boxes b
  join public.picking_documents doc on doc.status<>'cancelled' and doc.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',b.id::text))
  join lateral jsonb_array_elements(doc.boxes) v on v->>'physical_box_id'=b.id::text
  left join lateral jsonb_array_elements(doc.items) i on i->>'box'=v->>'id'
  group by b.id
 ), page_rows as (
  select b.*,coalesce(t.document_count,0) as document_count,
   coalesce(t.item_count,0) as item_count,coalesce(t.total_units,0) as total_units
  from page_boxes b left join page_totals t using(id)
 )
 select jsonb_build_object('rows',coalesce((
  select jsonb_agg(to_jsonb(r)-'status_order'-'recent_at' order by r.status_order,r.recent_at desc,r.code)
  from page_rows r
 ),'[]'::jsonb),'total',stats.total,'page',bounds.page,'page_size',20,'indicators',to_jsonb(stats))
 into result from stats cross join bounds;
 return result;
end $function$
;
CREATE OR REPLACE FUNCTION public.search_picking_documents(p_number text DEFAULT NULL::text, p_project text DEFAULT NULL::text, p_station text DEFAULT NULL::text, p_bma text DEFAULT NULL::text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_page integer DEFAULT 1, p_scope text DEFAULT 'confirmed'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare result jsonb; n bigint; project_code text; station_code text; bma_code text;
begin
 if auth.uid() is null or not exists(select 1 from public.app_members where user_id=auth.uid() and active)
 then raise exception using errcode='42501',message='Usuário não autorizado no almoxarifado.';end if;
 if p_page is null or p_page<1 or p_scope is null or p_scope not in ('confirmed','all')
 or (p_from is not null and not isfinite(p_from)) or (p_to is not null and not isfinite(p_to))
 or p_from>p_to then raise exception using errcode='22023',message='Página ou intervalo de datas inválido.';end if;
 if nullif(btrim(p_number),'') is not null then
  if btrim(p_number) !~ '^[0-9]{1,30}$' or btrim(p_number)::numeric>9223372036854775807
  then raise exception using errcode='22023',message='Número do romaneio inválido.';end if;
  n:=btrim(p_number)::bigint;
 end if;
 -- Same ASCII whitespace/case normalization as destination_code; keep leading zeros.
 project_code:=nullif(translate(btrim(coalesce(p_project,''),E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ'),'');
 station_code:=nullif(translate(btrim(coalesce(p_station,''),E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ'),'');
 bma_code:=nullif(upper(btrim(coalesce(p_bma,''))),'');
 if length(project_code)>120 or length(station_code)>120 or (bma_code is not null and bma_code !~ '^(BMA|BPZ)[0-9]{7}$')
 then raise exception using errcode='22023',message='Informe projeto/estação válidos e o código BMA completo.';end if;
 with filtered as materialized (
  select d.* from public.picking_documents d
  where ((p_scope='all' and d.status<>'cancelled') or d.status='confirmed') and (n is null or d.number=n)
   and (project_code is null or translate(btrim(d.project,E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ')=project_code)
   and (station_code is null or translate(btrim(d.station,E' \t\n\r\f\013'),'abcdefghijklmnopqrstuvwxyz','ABCDEFGHIJKLMNOPQRSTUVWXYZ')=station_code)
   and (p_from is null or d.confirmed_at >= (p_from::timestamp at time zone 'America/Sao_Paulo'))
   and (p_to is null or d.confirmed_at < ((p_to+1)::timestamp at time zone 'America/Sao_Paulo'))
   and (bma_code is null or exists(select 1 from jsonb_array_elements(d.items) i where upper(btrim(i->>'code'))=bma_code))
 ), page_rows as (
  select id,number,owner_id,responsible,project,station,status,import_state,created_at,confirmed_at,
   jsonb_array_length(items) as item_count,jsonb_array_length(boxes) as box_count,
   coalesce((select sum((i->>'qty')::numeric) from jsonb_array_elements(items) i),0) as total_qty
  from filtered order by case when p_scope='all' then number end desc,confirmed_at desc nulls last,number desc
  limit 20 offset (p_page::bigint-1)*20
 )
 select jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(r) order by case when p_scope='all' then number end desc,confirmed_at desc nulls last,number desc) from page_rows r),'[]'::jsonb),
  'total',(select count(*) from filtered),'page',p_page,'page_size',20) into result;
 return result;
end $function$
;
notify pgrst,'reload schema';
commit;
