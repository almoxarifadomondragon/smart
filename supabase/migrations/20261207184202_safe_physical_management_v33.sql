begin;
set local lock_timeout='5s';
do $guard$ begin
if replace(pg_get_functiondef('public.finalize_picking(uuid,jsonb,text,text)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION public.finalize_picking(p_id uuid, p_additional jsonb DEFAULT '[]'::jsonb, p_exception_reason text DEFAULT NULL::text, p_expected text DEFAULT NULL::text)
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
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: finalize_picking';end if;
if replace(pg_get_functiondef('smart_private.check_physical_boxes(jsonb,text,text)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION smart_private.check_physical_boxes(p_boxes jsonb, p_project text, p_station text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare target uuid; box smart_private.physical_boxes;
begin
 if exists(select 1 from jsonb_array_elements(p_boxes) b where b ? 'physical_box_id' and
   coalesce(b->>'physical_box_id','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
 then raise exception 'Identificação de caixa física inválida.'; end if;
 if exists(select 1 from jsonb_array_elements(p_boxes) b where b ? 'physical_box_id'
   group by b->>'physical_box_id' having count(*)>1)
 then raise exception 'Uma caixa física só pode ocupar um volume neste romaneio.'; end if;
 -- All saves lock their document first, then physical boxes by UUID order.
 for target in select (b->>'physical_box_id')::uuid from jsonb_array_elements(p_boxes) b
   where b ? 'physical_box_id' order by 1
 loop
  select * into box from smart_private.physical_boxes where id=target for update;
  if not found then raise exception 'Caixa física não encontrada.'; end if;
  if box.project<>p_project or box.station<>p_station then
   raise exception using errcode='P4225',message=format('Esta caixa pertence ao projeto %s, estação %s. A separação atual pertence ao projeto %s, estação %s. Selecione outra caixa.',box.project,box.station,coalesce(nullif(p_project,''),'não definido'),coalesce(nullif(p_station,''),'não definida'));
  end if;
  if box.status='closed' then raise exception using errcode='P4226',message='Esta caixa física está fechada. Selecione outra caixa.'; end if;
 end loop;
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: check_physical_boxes';end if;
if replace(pg_get_functiondef('smart_private.physical_box_public(smart_private.physical_boxes)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION smart_private.physical_box_public(p_box smart_private.physical_boxes)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object('id',p_box.id,'code',p_box.code,'project',p_box.project,
  'station',p_box.station,'name',p_box.name,'status',p_box.status,
  'created_at',p_box.created_at,'updated_at',p_box.updated_at,
  'can_close',p_box.status<>'closed' and smart_private.is_operator())
$function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: physical_box_public';end if;
if replace(pg_get_functiondef('public.list_physical_boxes(text,text,text)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION public.list_physical_boxes(p_project text, p_station text, p_search text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb; search text:=left(btrim(coalesce(p_search,'')),60);
begin
 perform smart_private.require_member();
 select coalesce(jsonb_agg(smart_private.physical_box_public(b) order by b.code),'[]'::jsonb) into result
 from (select * from smart_private.physical_boxes where status<>'closed'
   and project=smart_private.destination_code(p_project) and station=smart_private.destination_code(p_station)
   and (search='' or strpos(lower(code),lower(search))>0 or strpos(lower(name),lower(search))>0)
   order by code limit 100) b;
 return result;
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: list_physical_boxes';end if;
if replace(pg_get_functiondef('smart_private.save_picking_impl(uuid,text,text,jsonb,jsonb,bigint)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION smart_private.save_picking_impl(p_id uuid, p_project text, p_station text, p_boxes jsonb, p_items jsonb, p_revision bigint)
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
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: save_picking_impl';end if;
if replace(pg_get_functiondef('smart_private.box_delivery_review(uuid,text)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION smart_private.box_delivery_review(p_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 contents jsonb; documents jsonb; roles jsonb; emails jsonb;
 manager public.project_managers; member_name text;
 reason text:=btrim(coalesce(p_reason,'')); project text; station text;
begin
 perform smart_private.require_operator();
 contents:=public.get_physical_box(p_id);
 if contents->'box'->>'status'='closed' then raise exception 'Esta caixa já está fechada.'; end if;
 if exists(select 1 from jsonb_array_elements(contents->'documents') d where d->>'status'<>'confirmed') then
  raise exception 'Conclua ou desvincule os rascunhos antes de fechar a caixa.';
 end if;
 if jsonb_array_length(contents->'items')=0 then raise exception 'A caixa precisa ter materiais registrados.'; end if;
 project:=contents->'box'->>'project';
 station:=contents->'box'->>'station';
 if project='' or station='' or project<>smart_private.destination_code(project)
   or station<>smart_private.destination_code(station) then raise exception 'Destino da caixa inválido.'; end if;
 if exists(
  select 1 from jsonb_array_elements(contents->'items') i
   where coalesce(i->>'item_id','')='' or coalesce(i->>'code','')=''
    or coalesce((i->>'qty')::numeric,0)<=0 or i->>'qty' in ('NaN','Infinity','-Infinity')
 ) then raise exception 'A caixa contém registros de materiais inválidos.'; end if;

 select jsonb_agg(jsonb_build_object('id',d.id,'number',d.number,'responsible',d.responsible,
  'confirmed_at',d.confirmed_at,'item_count',totals.item_count,'total_units',totals.total_units,
  'project',d.project,'station',d.station) order by d.number)
 into documents
 from public.picking_documents d
 join jsonb_array_elements(contents->'documents') linked on d.id=(linked->>'id')::uuid
 cross join lateral (
  select count(*) item_count,coalesce(sum((i->>'qty')::numeric),0) total_units
  from jsonb_array_elements(contents->'items') i where i->>'document_id'=d.id::text
 ) totals;
 if exists(select 1 from jsonb_array_elements(documents) d
  where d->>'project' is distinct from project or d->>'station' is distinct from station
   or (d->>'item_count')::int=0 or d->>'confirmed_at' is null)
  or (select count(*) from jsonb_array_elements(documents)) <>
     (select count(distinct d->>'id') from jsonb_array_elements(documents) d)
  or exists(select 1 from jsonb_array_elements(contents->'items') i
     group by i->>'document_id',i->>'item_id' having count(*)>1)
 then raise exception 'Os vínculos com os romaneios estão inconsistentes.'; end if;

 -- Keep the official directory stable while the approval is checked and frozen.
 lock table public.notification_recipients,public.project_managers in share mode;
 select * into manager from public.project_managers where project_code=project and active;
 if manager.id is null then
  if not smart_private.is_member(true) or length(reason) not between 10 and 500 then
   raise exception using errcode='P4221',message='Projeto sem gestor ativo. Cadastre o gestor ou informe uma exceção administrativa justificada.';
  end if;
 elsif reason<>'' then
  raise exception 'O projeto possui gestor ativo. Remova a justificativa de exceção.';
 end if;
 select jsonb_agg(jsonb_build_object('role',r.role,'email',lower(btrim(r.email))) order by r.role,lower(btrim(r.email)))
 into roles from public.notification_recipients r where r.role in ('PCP','Almoxarifado');
 if not exists(select 1 from jsonb_array_elements(roles) r where r->>'role'='PCP')
  or not exists(select 1 from jsonb_array_elements(roles) r where r->>'role'='Almoxarifado')
 then raise exception 'Cadastre os e-mails do PCP e do Almoxarifado.'; end if;
 if manager.id is not null then
  roles:=roles||jsonb_build_array(jsonb_build_object('role','Gestor','email',manager.email));
 end if;
 if exists(select 1 from jsonb_array_elements(roles) r where length(r->>'email')>254
  or r->>'email' !~ '^[A-Za-z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$')
 then raise exception 'Há um destinatário inválido no cadastro oficial.'; end if;
 select jsonb_agg(email order by email) into emails
 from (select distinct r->>'email' email from jsonb_array_elements(roles) r) members;
 select full_name into strict member_name from public.app_members where user_id=auth.uid() and active;
 return jsonb_build_object(
  'snapshot',jsonb_build_object('box',((contents->'box')-'can_close')||'{"status":"closed"}',
   'documents',documents,'items',contents->'items','total_units',contents->'total_units'),
  'recipient_snapshot',jsonb_build_object('roles',roles,'emails',emails,'manager_id',manager.id,'exception_reason',nullif(reason,'')),
  'closed_by_name',member_name);
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: box_delivery_review';end if;
if replace(pg_get_functiondef('public.create_physical_box(uuid,uuid,text)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION public.create_physical_box(p_document uuid, p_id uuid, p_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare doc public.picking_documents; box smart_private.physical_boxes; requested_name text:=btrim(p_name);
begin
 perform smart_private.require_operator();
 if p_id is null or requested_name is null or length(requested_name) not between 1 and 60 then
  raise exception 'Informe uma identificação de caixa de até 60 caracteres.';
 end if;
 select * into doc from public.picking_documents where id=p_document for update;
 if not found or doc.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.'; end if;
 if doc.import_state in ('pending','cancelled') then raise exception 'Inicie a separação pendente antes de criar caixas físicas.';end if; if doc.status<>'draft' then raise exception 'Romaneio já confirmado.'; end if;
 if smart_private.destination_code(doc.project)='' or smart_private.destination_code(doc.station)='' then
  raise exception 'Defina projeto e estação antes de cadastrar uma caixa física.';
 end if;
 -- A repeated request for this ID cannot allocate a second box.
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,472310));
 select * into box from smart_private.physical_boxes where id=p_id;
 if found then
  if box.created_by<>auth.uid() or box.project<>smart_private.destination_code(doc.project)
     or box.station<>smart_private.destination_code(doc.station) or box.name<>requested_name then
   raise exception 'Identificação de caixa já utilizada por outra operação.';
  end if;
 else
  -- An old client could have stored arbitrary extra JSON properties. Never
  -- materialize a new ID already present in an unverified historical volume.
  if exists(select 1 from public.picking_documents
    where boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',p_id::text))) then
   raise exception 'Identificação de caixa já referenciada em outro registro.';
  end if;
  insert into smart_private.physical_boxes(id,project,station,name,created_by)
   values(p_id,smart_private.destination_code(doc.project),smart_private.destination_code(doc.station),requested_name,auth.uid())
   returning * into box;
  insert into smart_private.audit_log(actor_id,action,target_id,details)
   values(auth.uid(),'physical_box.create',box.id::text,jsonb_build_object('code',box.code,'document_id',p_document));
 end if;
 return smart_private.physical_box_public(box);
end $function$
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: create_physical_box';end if;
if replace(pg_get_functiondef('public.get_physical_box(uuid)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION public.get_physical_box(p_id uuid)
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
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: get_physical_box';end if;
if replace(pg_get_functiondef('public.finalize_picking(uuid,jsonb,text,text,boolean)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION public.finalize_picking(p_id uuid, p_additional jsonb, p_exception_reason text, p_expected text, p_material_eletrico boolean)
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
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: finalize_picking';end if;
if replace(pg_get_functiondef('public.search_physical_boxes(text,text,text,text,text,text,text,text,text,date,date,integer)'::regprocedure),E'\r\n',E'\n') is distinct from replace($expected$CREATE OR REPLACE FUNCTION public.search_physical_boxes(p_code text DEFAULT NULL::text, p_name text DEFAULT NULL::text, p_project text DEFAULT NULL::text, p_station text DEFAULT NULL::text, p_bma text DEFAULT NULL::text, p_document_number text DEFAULT NULL::text, p_status text DEFAULT NULL::text, p_closed_by text DEFAULT NULL::text, p_date_type text DEFAULT 'created'::text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_page integer DEFAULT 1)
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
$expected$,E'\r\n',E'\n') then raise exception 'Definição divergente: search_physical_boxes';end if;
end $guard$;
-- Source assembled into the incremental migration by scripts/build-v33-migration.mjs.
-- Existing confirmed documents, allocation rows and delivery snapshots are never updated.
alter table smart_private.physical_boxes drop constraint physical_boxes_status_check;
alter table smart_private.physical_boxes add constraint physical_boxes_status_v33 check(status in ('available','in_use','closed','cancelled'));
alter table smart_private.physical_boxes add column cancelled_at timestamptz,
 add column cancelled_by uuid references auth.users(id),add column cancelled_by_name text,add column cancellation_reason text,
 add column cancellation_notes text,add column cancellation_operation_id uuid,
 add column physical_confirmation boolean;
alter table smart_private.physical_boxes add constraint physical_box_cancel_metadata check(
 (status='cancelled' and cancelled_at is not null and cancelled_by is not null and cancelled_by_name is not null and length(cancellation_reason) between 10 and 500 and cancellation_operation_id is not null and physical_confirmation is true)
 or (status<>'cancelled' and cancelled_at is null and cancelled_by is null and cancelled_by_name is null and cancellation_reason is null and cancellation_notes is null and cancellation_operation_id is null and physical_confirmation is null));

create table smart_private.physical_box_operations(
 id uuid primary key,actor_id uuid not null references auth.users(id),kind text not null,
 input jsonb not null,result jsonb,created_at timestamptz not null default now());
create table smart_private.physical_box_link_adjustments(
 id uuid primary key,document_id uuid not null references public.picking_documents(id),volume_id uuid not null,
 previous_physical_box_id uuid references smart_private.physical_boxes(id),
 new_physical_box_id uuid not null references smart_private.physical_boxes(id),
 reason text not null check(length(reason) between 10 and 500),notes text,
 created_by uuid not null references auth.users(id),created_at timestamptz not null default now(),
 operation_id uuid not null unique references smart_private.physical_box_operations(id),
 physical_confirmation boolean not null check(physical_confirmation),link_revision bigint not null,
 snapshot jsonb not null,unique(document_id,volume_id,link_revision));
create table smart_private.physical_box_current_links(
 document_id uuid not null references public.picking_documents(id),volume_id uuid not null,
 physical_box_id uuid not null references smart_private.physical_boxes(id),revision bigint not null,
 adjustment_id uuid references smart_private.physical_box_link_adjustments(id),
 primary key(document_id,volume_id));
create index physical_box_current_target_idx on smart_private.physical_box_current_links(physical_box_id,document_id);
create index physical_box_adjustment_history_idx on smart_private.physical_box_link_adjustments(document_id,created_at,id);
create index physical_box_adjustment_origin_idx on smart_private.physical_box_link_adjustments(previous_physical_box_id);
create index physical_box_adjustment_target_idx on smart_private.physical_box_link_adjustments(new_physical_box_id);
create trigger immutable_physical_adjustment before update or delete on smart_private.physical_box_link_adjustments for each row execute function smart_private.prevent_delivery_change();
create table smart_private.physical_box_usage(
 physical_box_id uuid primary key references smart_private.physical_boxes(id),first_seen_at timestamptz not null default now());
create table smart_private.unbound_volume_approvals(
 document_id uuid primary key references public.picking_documents(id),revision bigint not null,
 actor_id uuid not null references auth.users(id),created_at timestamptz not null default now());
create table smart_private.physical_management_settings(id boolean primary key default true check(id),enforce_unbound boolean not null default false);
insert into smart_private.physical_management_settings values(true,false);
do $$declare t text;begin foreach t in array array['physical_box_operations','physical_box_link_adjustments','physical_box_current_links','physical_box_usage','unbound_volume_approvals','physical_management_settings'] loop
 execute format('alter table smart_private.%I enable row level security',t);
 execute format('revoke all on smart_private.%I from public,anon,authenticated,service_role',t);
end loop;end $$;

create function smart_private.effective_physical_box(p_document uuid,p_volume text,p_original text) returns uuid language sql stable set search_path='' as $$
 select coalesce((select physical_box_id from smart_private.physical_box_current_links where document_id=p_document and volume_id=p_volume::uuid),nullif(p_original,'')::uuid)
$$;
create function smart_private.physical_box_document_ids(p_box uuid) returns setof uuid language sql stable set search_path='' as $$
 select distinct document_id from smart_private.physical_box_current_links where physical_box_id=p_box
$$;
create function smart_private.assert_physical_box_contents(p_box uuid) returns void language plpgsql stable set search_path='' as $$
declare b smart_private.physical_boxes;d public.picking_documents;
begin
 select * into b from smart_private.physical_boxes where id=p_box;
 if not found then raise exception 'Caixa física não encontrada.';end if;
 for d in select * from public.picking_documents where id in(select smart_private.physical_box_document_ids(p_box)) loop
  if d.status='cancelled' or smart_private.destination_code(d.project)<>b.project or smart_private.destination_code(d.station)<>b.station then raise exception 'Vínculo físico histórico inconsistente exige regularização controlada.';end if;
  perform smart_private.assert_uniform_destination(d.project,d.station,d.items);
 end loop;
end $$;

-- All mutators lock the document first, then boxes by UUID. Closing/cancellation
-- lock only boxes and never wait on document rows. No new global advisory lock.
create function smart_private.track_physical_box_usage() returns trigger language plpgsql security definer set search_path='' as $$
declare b record;
begin
 if tg_op='UPDATE' and old.status='confirmed' then
  if new.boxes is distinct from old.boxes then raise exception 'Volumes de romaneios confirmados são imutáveis.';end if;
  return new;
 end if;
 if tg_op='UPDATE' and new.boxes is not distinct from old.boxes then return new;end if;
 if exists(select 1 from jsonb_array_elements(new.boxes) v where nullif(v->>'physical_box_id','') is not null) then
  perform smart_private.require_operator();
  perform smart_private.check_physical_boxes(new.boxes,smart_private.destination_code(new.project),smart_private.destination_code(new.station));
  perform smart_private.assert_uniform_destination(new.project,new.station,new.items);
 end if;
 for b in select distinct x.id from smart_private.physical_boxes x join jsonb_array_elements(new.boxes) v on v->>'physical_box_id'=x.id::text order by x.id loop
  perform 1 from smart_private.physical_boxes where id=b.id for update;
  if exists(select 1 from smart_private.physical_boxes where id=b.id and status not in ('available','in_use')) and (tg_op='INSERT' or old.status='draft') then raise exception 'Caixa física fechada ou cancelada não pode receber vínculos.';end if;
  insert into smart_private.physical_box_usage(physical_box_id) values(b.id) on conflict do nothing;
 end loop;
 delete from smart_private.physical_box_current_links c where c.document_id=new.id and not exists(select 1 from jsonb_array_elements(new.boxes) v where v->>'id'=c.volume_id::text and nullif(v->>'physical_box_id','') is not null);
 insert into smart_private.physical_box_current_links(document_id,volume_id,physical_box_id,revision)
 select new.id,(v->>'id')::uuid,(v->>'physical_box_id')::uuid,0 from jsonb_array_elements(new.boxes) v where nullif(v->>'physical_box_id','') is not null
 on conflict(document_id,volume_id) do update set physical_box_id=excluded.physical_box_id;
 return new;
end $$;
create trigger track_physical_box_usage after insert or update of boxes on public.picking_documents for each row execute function smart_private.track_physical_box_usage();
insert into smart_private.physical_box_current_links(document_id,volume_id,physical_box_id,revision)
 select d.id,(v->>'id')::uuid,(v->>'physical_box_id')::uuid,0 from public.picking_documents d cross join lateral jsonb_array_elements(d.boxes) v where nullif(v->>'physical_box_id','') is not null;
-- Seed only the new tracking table, never mutate historical documents.
insert into smart_private.physical_box_usage(physical_box_id)
 select distinct b.id from smart_private.physical_boxes b join public.picking_documents d on d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',b.id::text)) on conflict do nothing;
create function smart_private.guard_physical_box_identity() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op='DELETE' then raise exception 'Caixas físicas não podem ser excluídas.';end if;
 if old.status='cancelled' or row(new.id,new.project,new.station,new.created_by,new.created_at) is distinct from row(old.id,old.project,old.station,old.created_by,old.created_at) then raise exception 'Identificação ou destino de caixa física é imutável.';end if;
 return new;
end $$;
create trigger guard_physical_box_identity before update or delete on smart_private.physical_boxes for each row execute function smart_private.guard_physical_box_identity();

create function public.get_physical_box_operation(p_operation_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare op smart_private.physical_box_operations;
begin
 perform smart_private.require_operator();
 select * into op from smart_private.physical_box_operations where id=p_operation_id and actor_id=auth.uid();
 return coalesce(op.result,jsonb_build_object('state','unknown','operation_id',p_operation_id));
end $$;
create function public.cancel_physical_box(p_id uuid,p_reason text,p_notes text,p_physical_confirmation boolean,p_operation_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare b smart_private.physical_boxes;op smart_private.physical_box_operations;input jsonb;result jsonb;actor text;
begin
 perform smart_private.require_operator();
 if p_operation_id is null or p_physical_confirmation is distinct from true or length(btrim(coalesce(p_reason,''))) not between 10 and 500 or length(coalesce(p_notes,''))>2000 then raise exception 'Informe motivo, operação e conferência física.';end if;
 input:=jsonb_build_object('id',p_id,'reason',btrim(p_reason),'notes',coalesce(p_notes,''),'physical_confirmation',p_physical_confirmation);
 perform pg_advisory_xact_lock(hashtextextended(p_operation_id::text,330033));
 select * into op from smart_private.physical_box_operations where id=p_operation_id;
 if found then
  if op.actor_id<>auth.uid() or op.kind<>'cancel' or op.input<>input then raise exception 'Identificador reutilizado com parâmetros incompatíveis.';end if;
  return op.result;
 end if;
 select * into b from smart_private.physical_boxes where id=p_id for update;
 if not found or (b.created_by<>auth.uid() and not smart_private.is_member(true)) then raise exception using errcode='42501',message='Cancelamento não autorizado.';end if;
 if b.status<>'available' or exists(select 1 from smart_private.physical_box_document_ids(p_id))
 or exists(select 1 from smart_private.physical_box_usage where physical_box_id=p_id)
 or exists(select 1 from smart_private.physical_box_deliveries where physical_box_id=p_id)
 or exists(select 1 from smart_private.physical_box_link_adjustments where previous_physical_box_id=p_id or new_physical_box_id=p_id)
 or exists(select 1 from smart_private.audit_log where (target_id=p_id::text and action not in ('physical_box.create','physical_box.create_intent')) or (action='picking.physical_boxes' and strpos(details::text,p_id::text)>0))
 or not exists(select 1 from smart_private.audit_log where target_id=p_id::text and action='physical_box.create' and actor_id=b.created_by)
 then raise exception 'A caixa possui estado, vínculo ou histórico incompatível com cancelamento seguro.';end if;
 select full_name into actor from public.app_members where user_id=auth.uid();
 update smart_private.physical_boxes set status='cancelled',cancelled_at=now(),cancelled_by=auth.uid(),cancelled_by_name=actor,cancellation_reason=btrim(p_reason),cancellation_notes=nullif(p_notes,''),cancellation_operation_id=p_operation_id,physical_confirmation=true,updated_at=now() where id=p_id;
 result:=jsonb_build_object('state','completed','operation_id',p_operation_id,'box_id',p_id,'code',b.code,'status','cancelled');
 insert into smart_private.physical_box_operations(id,actor_id,kind,input,result) values(p_operation_id,auth.uid(),'cancel',input,result);
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'physical_box.cancel',p_id::text,input||jsonb_build_object('code',b.code,'name',b.name,'project',b.project,'station',b.station,'previous_status',b.status,'status','cancelled','created_by',b.created_by,'actor_name',actor,'operation_id',p_operation_id,'cancelled_at',now()));
 return result;
end $$;

create function smart_private.physical_adjustment_preview(p_document uuid,p_volume uuid,p_target uuid) returns jsonb language plpgsql stable set search_path='' as $$
declare d public.picking_documents;v jsonb;target smart_private.physical_boxes;origin smart_private.physical_boxes;current_id uuid;items jsonb;rev bigint;result jsonb;
begin
 perform smart_private.require_member();
 select * into d from public.picking_documents where id=p_document;
 if not found or d.status<>'confirmed' then raise exception 'A regularização exige um romaneio confirmado.';end if;
 select value into v from jsonb_array_elements(d.boxes) where value->>'id'=p_volume::text;
 if v is null then raise exception 'Volume não encontrado.';end if;
 perform smart_private.assert_uniform_destination(d.project,d.station,d.items);
 select coalesce(jsonb_agg(i),'[]') into items from jsonb_array_elements(d.items) i where i->>'box'=p_volume::text;
 if jsonb_array_length(items)=0 then raise exception 'Volume sem materiais não pode ser regularizado.';end if;
 current_id:=smart_private.effective_physical_box(d.id,p_volume::text,v->>'physical_box_id');
 select * into target from smart_private.physical_boxes where id=p_target;
 if not found or target.status not in ('available','in_use') then raise exception 'Caixa de destino indisponível, fechada ou cancelada.';end if;
 if target.project<>smart_private.destination_code(d.project) or target.station<>smart_private.destination_code(d.station) then raise exception 'Esta caixa física pertence a outro projeto ou estação. Não é possível realizar o vínculo.';end if;
 if exists(select 1 from smart_private.physical_box_deliveries where physical_box_id=p_target) then raise exception 'Caixa de destino já entregue.';end if;
 if current_id is not null then
  select * into origin from smart_private.physical_boxes where id=current_id;
  if not found or origin.status not in ('available','in_use') or exists(select 1 from smart_private.physical_box_deliveries where physical_box_id=current_id) then raise exception 'Caixa de origem fechada, cancelada ou entregue.';end if;
  if origin.project<>target.project or origin.station<>target.station then raise exception 'Vínculo de origem inconsistente exige regularização controlada.';end if;
 end if;
 perform smart_private.assert_physical_box_contents(p_target);
 if exists(select 1 from jsonb_array_elements(d.boxes) x where x->>'id'<>p_volume::text and smart_private.effective_physical_box(d.id,x->>'id',x->>'physical_box_id')=p_target) then raise exception 'O destino já contém outro volume deste romaneio.';end if;
 select revision into rev from smart_private.physical_box_current_links where document_id=d.id and volume_id=p_volume;
 result:=jsonb_build_object('document_id',d.id,'document_number',d.number,'volume_id',p_volume,'volume_name',v->>'name','project',d.project,'station',d.station,'item_count',jsonb_array_length(items),'total_units',(select sum((i->>'qty')::numeric) from jsonb_array_elements(items) i),'original_physical_box_id',v->>'physical_box_id','previous_box',case when origin.id is null then null else smart_private.physical_box_public(origin) end,'target_box',smart_private.physical_box_public(target),'link_revision',coalesce(rev,0),'items',items,'document_revision',d.revision);
 return result||jsonb_build_object('fingerprint',encode(sha256(convert_to(result::text,'UTF8')),'hex'));
end $$;
create function public.preview_physical_box_adjustment(p_document_id uuid,p_volume_id uuid,p_target_box_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin perform smart_private.require_member();if not smart_private.is_member(true) then raise exception using errcode='42501',message='Somente administradores podem regularizar vínculos.';end if;
return smart_private.physical_adjustment_preview(p_document_id,p_volume_id,p_target_box_id);end $$;
create function public.adjust_confirmed_physical_box_link(p_document_id uuid,p_volume_id uuid,p_target_box_id uuid,p_expected_fingerprint text,p_reason text,p_physical_confirmation boolean,p_operation_id uuid,p_notes text default '') returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.picking_documents;op smart_private.physical_box_operations;input jsonb;review jsonb;previous uuid;target uuid;adjustment uuid:=gen_random_uuid();result jsonb;actor text;
begin
 perform smart_private.require_operator();if not smart_private.is_member(true) then raise exception using errcode='42501',message='Somente administradores podem regularizar vínculos.';end if;
 if p_operation_id is null or p_physical_confirmation is distinct from true or length(btrim(coalesce(p_reason,''))) not between 10 and 500 or length(coalesce(p_notes,''))>2000 then raise exception 'Informe motivo e conferência física.';end if;
 input:=jsonb_build_object('document_id',p_document_id,'volume_id',p_volume_id,'target_box_id',p_target_box_id,'fingerprint',p_expected_fingerprint,'reason',btrim(p_reason),'notes',p_notes,'physical_confirmation',p_physical_confirmation);
 perform pg_advisory_xact_lock(hashtextextended(p_operation_id::text,330033));
 select * into op from smart_private.physical_box_operations where id=p_operation_id;
 if found then if op.actor_id<>auth.uid() or op.kind<>'adjust' or op.input<>input then raise exception 'Identificador reutilizado com parâmetros incompatíveis.';end if;return op.result;end if;
 select * into d from public.picking_documents where id=p_document_id for update;
 previous:=smart_private.effective_physical_box(d.id,p_volume_id::text,(select v->>'physical_box_id' from jsonb_array_elements(d.boxes) v where v->>'id'=p_volume_id::text));
 for target in select id from smart_private.physical_boxes where id in(previous,p_target_box_id) order by id loop perform 1 from smart_private.physical_boxes where id=target for update;end loop;
 review:=smart_private.physical_adjustment_preview(p_document_id,p_volume_id,p_target_box_id);
 if p_expected_fingerprint is distinct from review->>'fingerprint' then raise exception using errcode='P4093',message='O vínculo ou a caixa mudou. Confira novamente.';end if;
 if previous=p_target_box_id then
  result:=jsonb_build_object('state','completed','operation_id',p_operation_id,'unchanged',true);
  insert into smart_private.physical_box_operations values(p_operation_id,auth.uid(),'adjust',input,result,now());return result;
 end if;
 select full_name into actor from public.app_members where user_id=auth.uid();
 review:=review||jsonb_build_object('id',adjustment,'reason',btrim(p_reason),'notes',p_notes,'actor_id',auth.uid(),'actor_name',actor,'created_at',now(),'physical_confirmation',true,'operation_id',p_operation_id);
 result:=jsonb_build_object('state','completed','operation_id',p_operation_id,'adjustment_id',adjustment,'document_id',p_document_id,'volume_id',p_volume_id,'target_box_id',p_target_box_id);
 insert into smart_private.physical_box_operations values(p_operation_id,auth.uid(),'adjust',input,result,now());
 insert into smart_private.physical_box_link_adjustments values(adjustment,p_document_id,p_volume_id,previous,p_target_box_id,btrim(p_reason),nullif(p_notes,''),auth.uid(),now(),p_operation_id,true,(review->>'link_revision')::bigint+1,review);
 insert into smart_private.physical_box_current_links values(p_document_id,p_volume_id,p_target_box_id,(review->>'link_revision')::bigint+1,adjustment)
 on conflict(document_id,volume_id) do update set physical_box_id=excluded.physical_box_id,revision=excluded.revision,adjustment_id=excluded.adjustment_id;
 insert into smart_private.physical_box_usage values(p_target_box_id,now()) on conflict do nothing;
 update smart_private.physical_boxes set status='in_use',updated_at=now() where id=p_target_box_id;
 if previous is not null and not exists(select 1 from smart_private.physical_box_document_ids(previous)) then update smart_private.physical_boxes set status='available',updated_at=now() where id=previous;end if;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'physical_box.adjust',p_document_id::text,input||jsonb_build_object('adjustment_id',adjustment,'previous_box_id',previous,'actor_name',actor,'link_revision',(review->>'link_revision')::bigint+1));
 return result;
end $$;
create function public.get_physical_box_adjustment_history(p_document_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin perform smart_private.require_member();return coalesce((select jsonb_agg(snapshot order by created_at,id) from smart_private.physical_box_link_adjustments where document_id=p_document_id),'[]'::jsonb);end $$;
create function public.get_physical_box_links(p_document_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin perform smart_private.require_member();return coalesce((select jsonb_agg(jsonb_build_object('volume_id',v->>'id','original_box_id',v->>'physical_box_id','current_box_id',b.id,'current_box_code',b.code,'current_box_status',b.status,'adjustment_id',c.adjustment_id,'link_revision',coalesce(c.revision,0))) from public.picking_documents d cross join lateral jsonb_array_elements(d.boxes) v left join smart_private.physical_box_current_links c on c.document_id=d.id and c.volume_id=(v->>'id')::uuid left join smart_private.physical_boxes b on b.id=coalesce(c.physical_box_id,nullif(v->>'physical_box_id','')::uuid) where d.id=p_document_id),'[]'::jsonb);end $$;

create function public.acknowledge_unbound_volumes(p_id uuid,p_revision bigint,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.picking_documents;
begin perform smart_private.require_operator();select * into d from public.picking_documents where id=p_id for update;
 if not found or d.owner_id<>auth.uid() or d.status<>'draft' or d.revision is distinct from p_revision or p_confirmed is distinct from true then raise exception using errcode='P4093',message='A separação mudou ou a declaração está ausente. Confira novamente.';end if;
 insert into smart_private.unbound_volume_approvals values(p_id,p_revision,auth.uid(),now()) on conflict(document_id) do update set revision=excluded.revision,actor_id=excluded.actor_id,created_at=excluded.created_at;
 return jsonb_build_object('revision',d.revision,'approved',true);
end $$;
create function smart_private.assert_unbound_approval(p_doc public.picking_documents) returns void language plpgsql set search_path='' as $$
begin
 if (select enforce_unbound from smart_private.physical_management_settings where id) and exists(select 1 from jsonb_array_elements(p_doc.boxes) v where nullif(v->>'physical_box_id','') is null and exists(select 1 from jsonb_array_elements(p_doc.items) i where i->>'box'=v->>'id'))
 and not exists(select 1 from smart_private.unbound_volume_approvals where document_id=p_doc.id and revision=p_doc.revision and actor_id=auth.uid()) then raise exception using errcode='P4227',message='Confira os volumes sem caixa física e confirme explicitamente a operação sem vínculo.';end if;
end $$;
create function public.finalize_picking_v33(p_id uuid,p_revision bigint,p_additional jsonb,p_exception_reason text,p_expected text,p_material_eletrico boolean,p_unbound_ack boolean) returns public.picking_documents language plpgsql security definer set search_path='' as $$
declare d public.picking_documents;
begin
 perform smart_private.require_operator();select * into d from public.picking_documents where id=p_id for update;
 if not found or d.owner_id<>auth.uid() then raise exception using errcode='42501',message='Esta separação pertence a outro usuário.';end if;
 if d.status='confirmed' then return d;end if;
 if d.revision is distinct from p_revision then raise exception using errcode='P4093',message='A separação mudou. Confira novamente volumes, vínculos e destinatários.';end if;
 if p_unbound_ack is true then perform public.acknowledge_unbound_volumes(p_id,p_revision,true);end if;
 return public.finalize_picking(p_id,p_additional,p_exception_reason,p_expected,p_material_eletrico);
end $$;

create function smart_private.physical_box_normalized_name(p_name text) returns text language sql immutable set search_path='' as $$select regexp_replace(lower(btrim(p_name)),'[[:space:]]+',' ','g')$$;
create function public.find_similar_physical_boxes(p_project text,p_station text,p_name text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin perform smart_private.require_member();
 with candidates as materialized (
 select * from smart_private.physical_boxes where project=smart_private.destination_code(p_project) and station=smart_private.destination_code(p_station) and status in ('available','in_use') and smart_private.physical_box_normalized_name(name)=smart_private.physical_box_normalized_name(p_name) order by code limit 100
 ), totals as (
 select c.physical_box_id,count(i.value) item_count,coalesce(sum((i.value->>'qty')::numeric),0) total_units from smart_private.physical_box_current_links c join candidates b on b.id=c.physical_box_id join public.picking_documents d on d.id=c.document_id left join lateral jsonb_array_elements(d.items) i on i->>'box'=c.volume_id::text group by c.physical_box_id
 ) select coalesce(jsonb_agg(smart_private.physical_box_public(b)||jsonb_build_object('created_by_name',m.full_name,'item_count',coalesce(t.item_count,0),'total_units',coalesce(t.total_units,0)) order by b.code),'[]'::jsonb) into result from candidates b left join public.app_members m on m.user_id=b.created_by left join totals t on t.physical_box_id=b.id;
 return result;
end $$;
create function public.create_and_bind_physical_box(p_document_id uuid,p_volume_id uuid,p_revision bigint,p_box_id uuid,p_name text,p_duplicate_confirmed boolean,p_reason text,p_operation_id uuid,p_bind boolean default true) returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.picking_documents;op smart_private.physical_box_operations;input jsonb;operation_result jsonb;b jsonb;volumes jsonb;
begin
 perform smart_private.require_operator();
 if p_operation_id is null or p_box_id is null or p_bind is null or p_duplicate_confirmed is null then raise exception 'Identificadores e escolhas obrigatórios.';end if;
 input:=jsonb_build_object('document_id',p_document_id,'volume_id',p_volume_id,'revision',p_revision,'box_id',p_box_id,'name',btrim(p_name),'duplicate_confirmed',p_duplicate_confirmed,'reason',coalesce(p_reason,''),'bind',p_bind);
 perform pg_advisory_xact_lock(hashtextextended(p_operation_id::text,330033));
 select * into op from smart_private.physical_box_operations where id=p_operation_id;
 if found then if op.actor_id<>auth.uid() or op.kind<>'create' or op.input<>input then raise exception 'Identificador reutilizado com parâmetros incompatíveis.';end if;return op.result;end if;
 -- The existing save implementation requires this documentary lock BEFORE its row.
 if p_bind then perform pg_advisory_xact_lock(20261123);end if;
 select * into d from public.picking_documents where id=p_document_id for update;
 if not found or d.owner_id<>auth.uid() or d.status<>'draft' or d.import_state in ('pending','cancelled') or d.revision is distinct from p_revision then raise exception using errcode='P4093',message='Rascunho indisponível ou revisão alterada. Reabra a separação.';end if;
 if p_bind and not exists(select 1 from jsonb_array_elements(d.boxes) v where v->>'id'=p_volume_id::text) then raise exception 'Volume não encontrado.';end if;
 if p_duplicate_confirmed and length(btrim(coalesce(p_reason,''))) not between 10 and 500 then raise exception 'Justifique o novo cadastro semelhante com 10 a 500 caracteres.';end if;
 insert into smart_private.physical_box_operations(id,actor_id,kind,input) values(p_operation_id,auth.uid(),'create',input);
 b:=public.create_physical_box(p_document_id,p_box_id,p_name);
 if p_bind then
  select jsonb_agg(case when v->>'id'=p_volume_id::text then (v-'physical_box_code')||jsonb_build_object('physical_box_id',p_box_id) else v end order by ordinal) into volumes from jsonb_array_elements(d.boxes) with ordinality e(v,ordinal);
  d:=smart_private.save_picking_impl(d.id,d.project,d.station,volumes,d.items,d.revision);
 end if;
 operation_result:=jsonb_build_object('state','completed','operation_id',p_operation_id,'box',b,'document_id',d.id,'revision',d.revision,'bound',p_bind);
 update smart_private.physical_box_operations set result=operation_result where id=p_operation_id;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'physical_box.create_intent',p_box_id::text,input||jsonb_build_object('operation_id',p_operation_id));
 return operation_result;
end $$;

-- New routines are an authenticated RPC surface; helpers remain private.
do $$declare f record;begin
 for f in select p.oid::regprocedure signature,n.nspname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where
 (n.nspname='smart_private' and p.proname in ('effective_physical_box','physical_box_document_ids','assert_physical_box_contents','track_physical_box_usage','guard_physical_box_identity','physical_adjustment_preview','assert_unbound_approval','physical_box_normalized_name'))
 or (n.nspname='public' and p.proname in ('get_physical_box_operation','cancel_physical_box','preview_physical_box_adjustment','adjust_confirmed_physical_box_link','get_physical_box_adjustment_history','get_physical_box_links','acknowledge_unbound_volumes','find_similar_physical_boxes','create_and_bind_physical_box','finalize_picking_v33')) loop
 execute format('revoke all on function %s from public,anon,authenticated,service_role',f.signature);
 if f.nspname='public' then execute format('grant execute on function %s to authenticated',f.signature);end if;
 end loop;
end $$;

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
 perform smart_private.check_physical_boxes(doc.boxes,doc.project,doc.station);
 perform smart_private.assert_unbound_approval(doc);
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
CREATE OR REPLACE FUNCTION smart_private.check_physical_boxes(p_boxes jsonb, p_project text, p_station text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare target uuid; box smart_private.physical_boxes;
begin
 if exists(select 1 from jsonb_array_elements(p_boxes) b where b ? 'physical_box_id' and
   coalesce(b->>'physical_box_id','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
 then raise exception 'Identificação de caixa física inválida.'; end if;
 if exists(select 1 from jsonb_array_elements(p_boxes) b where b ? 'physical_box_id'
   group by b->>'physical_box_id' having count(*)>1)
 then raise exception 'Uma caixa física só pode ocupar um volume neste romaneio.'; end if;
 -- All saves lock their document first, then physical boxes by UUID order.
 for target in select (b->>'physical_box_id')::uuid from jsonb_array_elements(p_boxes) b
   where b ? 'physical_box_id' order by 1
 loop
  select * into box from smart_private.physical_boxes where id=target for update;
  if not found then raise exception 'Caixa física não encontrada.'; end if;
  if box.project<>p_project or box.station<>p_station then
   raise exception using errcode='P4225',message=format('Esta caixa pertence ao projeto %s, estação %s. A separação atual pertence ao projeto %s, estação %s. Selecione outra caixa.',box.project,box.station,coalesce(nullif(p_project,''),'não definido'),coalesce(nullif(p_station,''),'não definida'));
  end if;
  if box.status not in ('available','in_use') then raise exception using errcode='P4226',message='Esta caixa física está fechada. Selecione outra caixa.'; end if;
 end loop;
end $function$
;
CREATE OR REPLACE FUNCTION smart_private.physical_box_public(p_box smart_private.physical_boxes)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object('id',p_box.id,'code',p_box.code,'project',p_box.project,
  'station',p_box.station,'name',p_box.name,'status',p_box.status,
  'created_by',p_box.created_by,'cancelled_at',p_box.cancelled_at,'cancelled_by_name',p_box.cancelled_by_name,'cancelled_by',p_box.cancelled_by,'cancellation_reason',p_box.cancellation_reason,'cancellation_notes',p_box.cancellation_notes,'created_at',p_box.created_at,'updated_at',p_box.updated_at,
  'can_cancel',p_box.status='available' and smart_private.is_operator() and (p_box.created_by=auth.uid() or smart_private.is_member(true)) and not exists(select 1 from smart_private.physical_box_usage u where u.physical_box_id=p_box.id),'can_close',p_box.status in ('available','in_use') and smart_private.is_operator())
$function$
;
CREATE OR REPLACE FUNCTION public.list_physical_boxes(p_project text, p_station text, p_search text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb; search text:=left(btrim(coalesce(p_search,'')),60);
begin
 perform smart_private.require_member();
 select coalesce(jsonb_agg(smart_private.physical_box_public(b) order by b.code),'[]'::jsonb) into result
 from (select * from smart_private.physical_boxes where status in ('available','in_use')
   and project=smart_private.destination_code(p_project) and station=smart_private.destination_code(p_station)
   and (search='' or strpos(lower(code),lower(search))>0 or strpos(lower(name),lower(search))>0)
   order by code limit 100) b;
 return result;
end $function$
;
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
 for released in select b.id,b.code from smart_private.physical_boxes b where b.status='in_use' and exists(select 1 from jsonb_each_text(old_bindings) v where v.value=b.id::text) and not exists(select 1 from smart_private.physical_box_document_ids(b.id)) loop
  update smart_private.physical_boxes set status='available',updated_at=now() where id=released.id;
  insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'physical_box.release',released.id::text,jsonb_build_object('document',p_id,'code',released.code));
 end loop;
 return doc;
end $function$
;
CREATE OR REPLACE FUNCTION smart_private.box_delivery_review(p_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 contents jsonb; documents jsonb; roles jsonb; emails jsonb;
 manager public.project_managers; member_name text;
 reason text:=btrim(coalesce(p_reason,'')); project text; station text;
begin
 perform smart_private.require_operator();
 contents:=public.get_physical_box(p_id);
 if contents->'box'->>'status' not in ('available','in_use') then raise exception 'Esta caixa já está fechada.'; end if;
 if exists(select 1 from jsonb_array_elements(contents->'documents') d where d->>'status'<>'confirmed') then
  raise exception 'Conclua ou desvincule os rascunhos antes de fechar a caixa.';
 end if;
 if jsonb_array_length(contents->'items')=0 then raise exception 'A caixa precisa ter materiais registrados.'; end if;
 project:=contents->'box'->>'project';
 station:=contents->'box'->>'station';
 if project='' or station='' or project<>smart_private.destination_code(project)
   or station<>smart_private.destination_code(station) then raise exception 'Destino da caixa inválido.'; end if;
 if exists(
  select 1 from jsonb_array_elements(contents->'items') i
   where coalesce(i->>'item_id','')='' or coalesce(i->>'code','')=''
    or coalesce((i->>'qty')::numeric,0)<=0 or i->>'qty' in ('NaN','Infinity','-Infinity')
 ) then raise exception 'A caixa contém registros de materiais inválidos.'; end if;

 select jsonb_agg(jsonb_build_object('id',d.id,'number',d.number,'responsible',d.responsible,
  'confirmed_at',d.confirmed_at,'item_count',totals.item_count,'total_units',totals.total_units,
  'project',d.project,'station',d.station) order by d.number)
 into documents
 from public.picking_documents d
 join jsonb_array_elements(contents->'documents') linked on d.id=(linked->>'id')::uuid
 cross join lateral (
  select count(*) item_count,coalesce(sum((i->>'qty')::numeric),0) total_units
  from jsonb_array_elements(contents->'items') i where i->>'document_id'=d.id::text
 ) totals;
 if exists(select 1 from jsonb_array_elements(documents) d
  where d->>'project' is distinct from project or d->>'station' is distinct from station
   or (d->>'item_count')::int=0 or d->>'confirmed_at' is null)
  or (select count(*) from jsonb_array_elements(documents)) <>
     (select count(distinct d->>'id') from jsonb_array_elements(documents) d)
  or exists(select 1 from jsonb_array_elements(contents->'items') i
     group by i->>'document_id',i->>'item_id' having count(*)>1)
 then raise exception 'Os vínculos com os romaneios estão inconsistentes.'; end if;

 -- Keep the official directory stable while the approval is checked and frozen.
 lock table public.notification_recipients,public.project_managers in share mode;
 select * into manager from public.project_managers where project_code=project and active;
 if manager.id is null then
  if not smart_private.is_member(true) or length(reason) not between 10 and 500 then
   raise exception using errcode='P4221',message='Projeto sem gestor ativo. Cadastre o gestor ou informe uma exceção administrativa justificada.';
  end if;
 elsif reason<>'' then
  raise exception 'O projeto possui gestor ativo. Remova a justificativa de exceção.';
 end if;
 select jsonb_agg(jsonb_build_object('role',r.role,'email',lower(btrim(r.email))) order by r.role,lower(btrim(r.email)))
 into roles from public.notification_recipients r where r.role in ('PCP','Almoxarifado');
 if not exists(select 1 from jsonb_array_elements(roles) r where r->>'role'='PCP')
  or not exists(select 1 from jsonb_array_elements(roles) r where r->>'role'='Almoxarifado')
 then raise exception 'Cadastre os e-mails do PCP e do Almoxarifado.'; end if;
 if manager.id is not null then
  roles:=roles||jsonb_build_array(jsonb_build_object('role','Gestor','email',manager.email));
 end if;
 if exists(select 1 from jsonb_array_elements(roles) r where length(r->>'email')>254
  or r->>'email' !~ '^[A-Za-z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$')
 then raise exception 'Há um destinatário inválido no cadastro oficial.'; end if;
 select jsonb_agg(email order by email) into emails
 from (select distinct r->>'email' email from jsonb_array_elements(roles) r) members;
 select full_name into strict member_name from public.app_members where user_id=auth.uid() and active;
 return jsonb_build_object(
  'snapshot',jsonb_build_object('box',((contents->'box')-'can_close')||'{"status":"closed"}',
   'documents',documents,'items',contents->'items','total_units',contents->'total_units'),
  'recipient_snapshot',jsonb_build_object('roles',roles,'emails',emails,'manager_id',manager.id,'exception_reason',nullif(reason,'')),
  'closed_by_name',member_name);
end $function$
;
CREATE OR REPLACE FUNCTION public.create_physical_box(p_document uuid, p_id uuid, p_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare doc public.picking_documents; box smart_private.physical_boxes; requested_name text:=btrim(p_name);
begin
 perform smart_private.require_operator();
 if p_id is null or requested_name is null or length(requested_name) not between 1 and 60 then
  raise exception 'Informe uma identificação de caixa de até 60 caracteres.';
 end if;
 select * into doc from public.picking_documents where id=p_document for update;
 if not found or doc.owner_id<>auth.uid() then raise exception 'Esta separação pertence a outro usuário.'; end if;
 if doc.import_state in ('pending','cancelled') then raise exception 'Inicie a separação pendente antes de criar caixas físicas.';end if; if doc.status<>'draft' then raise exception 'Romaneio já confirmado.'; end if;
 if smart_private.destination_code(doc.project)='' or smart_private.destination_code(doc.station)='' then
  raise exception 'Defina projeto e estação antes de cadastrar uma caixa física.';
 end if;
 -- A repeated request for this ID cannot allocate a second box.
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,472310));
 select * into box from smart_private.physical_boxes where id=p_id;
 if found then
  if box.created_by<>auth.uid() or box.project<>smart_private.destination_code(doc.project)
     or box.station<>smart_private.destination_code(doc.station) or box.name<>requested_name then
   raise exception 'Identificação de caixa já utilizada por outra operação.';
  end if;
 else
  -- An old client could have stored arbitrary extra JSON properties. Never
  -- materialize a new ID already present in an unverified historical volume.
  if exists(select 1 from public.picking_documents
    where boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',p_id::text))) then
   raise exception 'Identificação de caixa já referenciada em outro registro.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(doc.project||'|'||doc.station||'|'||smart_private.physical_box_normalized_name(requested_name),330034));
  if exists(select 1 from smart_private.physical_boxes b where b.project=smart_private.destination_code(doc.project) and b.station=smart_private.destination_code(doc.station) and b.status in ('available','in_use') and smart_private.physical_box_normalized_name(b.name)=smart_private.physical_box_normalized_name(requested_name))
  and not exists(select 1 from smart_private.physical_box_operations o where o.actor_id=auth.uid() and o.kind='create' and o.result is null and o.input->>'document_id'=p_document::text and o.input->>'box_id'=p_id::text and o.input->>'duplicate_confirmed'='true' and length(btrim(o.input->>'reason')) between 10 and 500)
  then raise exception using errcode='P4228',message='Existem caixas semelhantes. Utilize uma existente ou confirme justificadamente outra caixa.';end if;
  insert into smart_private.physical_boxes(id,project,station,name,created_by)
   values(p_id,smart_private.destination_code(doc.project),smart_private.destination_code(doc.station),requested_name,auth.uid())
   returning * into box;
  insert into smart_private.audit_log(actor_id,action,target_id,details)
   values(auth.uid(),'physical_box.create',box.id::text,jsonb_build_object('code',box.code,'document_id',p_document));
 end if;
 return smart_private.physical_box_public(box);
end $function$
;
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
 if exists(select 1 from public.picking_documents d where d.status='cancelled' and (d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',p_id::text)) or d.id in (select document_id from smart_private.physical_box_current_links where physical_box_id=p_id))) then raise exception 'Vínculo físico histórico com separação cancelada exige conferência administrativa.';end if;
 if not found then raise exception 'Caixa física não encontrada.'; end if;
 perform smart_private.assert_physical_box_contents(p_id);
 with linked as materialized (
 select d.id,d.number,d.status,d.responsible,d.created_at,d.items,b->>'id' as volume_id
 from public.picking_documents d
 cross join lateral jsonb_array_elements(d.boxes) b
 where d.id in (select document_id from smart_private.physical_box_current_links where physical_box_id=p_id)
 and exists(select 1 from smart_private.physical_box_current_links c where c.document_id=d.id and c.volume_id=(b->>'id')::uuid and c.physical_box_id=p_id)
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
 perform smart_private.check_physical_boxes(doc.boxes,doc.project,doc.station);
 perform smart_private.assert_unbound_approval(doc);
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
  or (p_status is not null and p_status not in ('available','in_use','closed','cancelled','all','active','empty'))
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
   and ((p_status is null and b.status<>'cancelled') or p_status='all' or (p_status='active' and b.status in ('available','in_use')) or (p_status='empty' and b.status in ('available','in_use') and not exists(select 1 from public.picking_documents x where x.id in(select document_id from smart_private.physical_box_current_links where physical_box_id=b.id) and exists(select 1 from jsonb_array_elements(x.boxes) v join lateral jsonb_array_elements(x.items) i on i->>'box'=v->>'id' where exists(select 1 from smart_private.physical_box_current_links c where c.document_id=x.id and c.volume_id=(v->>'id')::uuid and c.physical_box_id=b.id)))) or b.status=p_status)
   and (closer is null or strpos(lower(d.closed_by_name),closer)>0)
   and (date_from is null or case when p_date_type='closed' then d.closed_at else b.created_at end >= date_from)
   and (date_until is null or case when p_date_type='closed' then d.closed_at else b.created_at end < date_until)
   and ((bma is null and manifest_number is null) or exists (
    select 1 from public.picking_documents doc
    where doc.status<>'cancelled' and doc.id in (select document_id from smart_private.physical_box_current_links where physical_box_id=b.id)
     and (manifest_number is null or doc.number=manifest_number)
     and (bma is null or exists (
      select 1 from jsonb_array_elements(doc.boxes) v
      join lateral jsonb_array_elements(doc.items) i on i->>'box'=v->>'id'
      where exists(select 1 from smart_private.physical_box_current_links c where c.document_id=doc.id and c.volume_id=(v->>'id')::uuid and c.physical_box_id=b.id) and upper(btrim(i->>'code'))=bma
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
  join public.picking_documents doc on doc.status<>'cancelled' and doc.id in (select document_id from smart_private.physical_box_current_links where physical_box_id=b.id)
  join lateral jsonb_array_elements(doc.boxes) v on exists(select 1 from smart_private.physical_box_current_links c where c.document_id=doc.id and c.volume_id=(v->>'id')::uuid and c.physical_box_id=b.id)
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
notify pgrst,'reload schema';
commit;
