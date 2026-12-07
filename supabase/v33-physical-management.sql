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
