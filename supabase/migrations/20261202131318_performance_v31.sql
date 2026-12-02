begin;
set local lock_timeout='5s';

create table smart_private.supplier_operations(
 id uuid primary key,document_id uuid not null references public.picking_documents(id),actor_id uuid not null,
 created_at timestamptz not null default clock_timestamp(),input jsonb not null,result jsonb
);
alter table smart_private.supplier_operations enable row level security;
revoke all on smart_private.supplier_operations from public,anon,authenticated,service_role;

-- Fast path is admitted only for the private operation inserted in this same transaction.
-- No user-supplied JSON can authorize it: the trigger verifies all other fields byte-for-byte.
do $migration$
declare definition text; fast_path text:=$branch$
 if nullif(current_setting('smart.supplier_operation',true),'') is not null then
  perform smart_private.require_operator();
  if exists(select 1 from smart_private.supplier_operations op
    where op.id::text=current_setting('smart.supplier_operation',true) and op.document_id=old.id
      and op.actor_id=auth.uid() and op.result is null and (op.input->>'revision')::bigint=old.revision)
  then
   if old.owner_id<>auth.uid() or old.status<>'draft' or old.import_state in ('pending','cancelled')
    or new.revision<>old.revision+1
    or (to_jsonb(new)-'items'-'revision'-'updated_at') is distinct from (to_jsonb(old)-'items'-'revision'-'updated_at')
    or (select jsonb_agg(value-'supplier_name'-'supplier_code' order by ordinality) from jsonb_array_elements(new.items) with ordinality)
       is distinct from (select jsonb_agg(value-'supplier_name'-'supplier_code' order by ordinality) from jsonb_array_elements(old.items) with ordinality)
   then raise exception 'Operação de fornecedor tentou alterar dados protegidos.';end if;
   return new;
  end if;
 end if;
$branch$;
begin
 definition:=pg_get_functiondef('smart_private.guard_pdf_document()'::regprocedure);
 if position('item_duplicate_review' in definition)=0 or position('begin' in definition)=0 then raise exception 'Trigger documental não reconhecido. Inspecione antes de implantar.';end if;
 definition:=regexp_replace(definition,'begin', 'begin'||chr(10)||fast_path);
 definition:=replace(definition,'normalized jsonb:=''[]''','normalized_items jsonb[]:=array[]::jsonb[]');
 definition:=replace(definition,'normalized:=normalized||jsonb_build_array(item);','normalized_items:=array_append(normalized_items,item);');
 definition:=replace(definition,'new.items:=normalized;','new.items:=to_jsonb(normalized_items);');
 execute definition;
end $migration$;

create function public.update_picking_supplier_batch(p_id uuid,p_operation uuid,p_revision bigint,p_ids jsonb,p_all boolean,p_name text,p_code text,p_mode text,p_overwrite boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d public.picking_documents; op smart_private.supplier_operations; input jsonb; normalized jsonb;
 changes jsonb; outcome jsonb; changed integer; overwrites integer; supplier text; supplier_code text; previous_setting text;
begin
 perform smart_private.require_operator();
 if p_id is null or p_operation is null or p_revision is null or p_revision<0 or p_all is null or p_overwrite is null
  or p_mode not in ('empty','replace') or p_mode is null or jsonb_typeof(p_ids) is distinct from 'array'
  or jsonb_array_length(p_ids)>5000 or (p_all and jsonb_array_length(p_ids)<>0)
  or (not p_all and jsonb_array_length(p_ids)=0)
 then raise exception 'Operação de fornecedor inválida.';end if;
 supplier:=regexp_replace(btrim(coalesce(p_name,'')),'[[:space:]]+',' ','g');supplier_code:=btrim(coalesce(p_code,''));
 if length(supplier) not between 1 and 240 or length(supplier_code)>500 or p_name ~ '[[:cntrl:]]' or supplier_code ~ '[[:cntrl:]]'
  or exists(select 1 from jsonb_array_elements(p_ids) i where jsonb_typeof(i) is distinct from 'string' or i#>>'{}' !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
  or (select count(distinct value) from jsonb_array_elements(p_ids))<>jsonb_array_length(p_ids)
 then raise exception 'Fornecedor ou seleção inválidos.';end if;
 input:=jsonb_build_object('revision',p_revision,'ids',p_ids,'all',p_all,'name',supplier,'code',supplier_code,'mode',p_mode,'overwrite',p_overwrite);
 -- This operation never touches quantities or allocations; document row lock is sufficient.
 select * into d from public.picking_documents where id=p_id for update;
 if d.id is null or d.owner_id<>auth.uid() then raise exception using errcode='42501',message='Esta separação pertence a outro usuário.';end if;
 select * into op from smart_private.supplier_operations where id=p_operation;
 if found then
  if op.document_id<>p_id or op.actor_id<>auth.uid() or op.input<>input then raise exception 'Identificador de operação já utilizado com outros parâmetros.';end if;
  return op.result;
 end if;
 if d.status<>'draft' or d.import_state in ('pending','cancelled') then raise exception 'Inicie a separação pendente antes de editar; romaneios confirmados são imutáveis.';end if;
 if d.revision<>p_revision then raise exception using errcode='P4093',message='Esta separação foi atualizada em outra aba. Confira os dados atuais.';end if;
 if jsonb_array_length(d.items)>5000 or exists(select 1 from jsonb_array_elements_text(p_ids) id where not exists(select 1 from jsonb_array_elements(d.items) i where i->>'id'=id)) then raise exception 'IDs de itens inexistentes ou limite excedido.';end if;
 with candidates as (
  select i,ordinality,(p_all or p_ids ? (i->>'id')) and (p_mode='replace' or coalesce(i->>'supplier_name','')='')
   and (coalesce(i->>'supplier_name','') is distinct from supplier or (supplier_code<>'' and coalesce(i->>'supplier_code','') is distinct from supplier_code)) as change
  from jsonb_array_elements(d.items) with ordinality x(i,ordinality)
 ) select jsonb_agg(case when change then i||jsonb_build_object('supplier_name',supplier,'supplier_code',supplier_code) else i end order by ordinality),
  coalesce(jsonb_agg(jsonb_build_object('item',i->>'id','before',jsonb_build_object('name',i->>'supplier_name','code',i->>'supplier_code'),'after',jsonb_build_object('name',supplier,'code',supplier_code))) filter(where change),'[]'),
  count(*) filter(where change),count(*) filter(where change and coalesce(i->>'supplier_name','')<>'')
 into normalized,changes,changed,overwrites from candidates;
 if overwrites>0 and not p_overwrite then raise exception 'Confirme explicitamente a substituição de fornecedores existentes.';end if;
 insert into smart_private.supplier_operations(id,document_id,actor_id,input) values(p_operation,p_id,auth.uid(),input);
 if changed>0 then
  previous_setting:=current_setting('smart.supplier_operation',true);
  perform set_config('smart.supplier_operation',p_operation::text,true);
  update public.picking_documents set items=normalized,revision=revision+1 where id=p_id returning * into d;
  perform set_config('smart.supplier_operation',coalesce(previous_setting,''),true);
 end if;
 outcome:=jsonb_build_object('state','completed','operation',p_operation,'document',p_id,'revision',d.revision,'changed',changed);
 update smart_private.supplier_operations set result=outcome where id=p_operation;
 insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'picking.supplier_batch',p_id::text,
  jsonb_build_object('operation',p_operation,'mode',p_mode,'all',p_all,'changed',changed,'changes',changes,'revision',d.revision));
 return outcome;
end $$;

create function public.get_picking_supplier_operation(p_id uuid,p_operation uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform smart_private.require_operator();
 if not exists(select 1 from public.picking_documents where id=p_id and owner_id=auth.uid()) then raise exception using errcode='42501',message='Separação indisponível.';end if;
 select op.result into result from smart_private.supplier_operations op where op.id=p_operation and op.document_id=p_id and op.actor_id=auth.uid();
 return coalesce(result,jsonb_build_object('state','unknown','operation',p_operation));
end $$;
revoke all on function public.update_picking_supplier_batch(uuid,uuid,bigint,jsonb,boolean,text,text,text,boolean),public.get_picking_supplier_operation(uuid,uuid) from public,anon,authenticated;
grant execute on function public.update_picking_supplier_batch(uuid,uuid,bigint,jsonb,boolean,text,text,text,boolean),public.get_picking_supplier_operation(uuid,uuid) to authenticated;

-- Retain global documentary serialization; supplier-only work no longer takes it.
create or replace function public.confirm_pdf_import(p_id uuid,p_selection jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare b smart_private.pdf_import_batches; r jsonb; s jsonb; l smart_private.pdf_order_lines;
 qty numeric; used numeric; d public.picking_documents; target_project text; target_station text; item_id uuid; box_id text;
 selected_row record; entry_values jsonb[]:=array[]::jsonb[]; entry_documents uuid[]:=array[]::uuid[]; group_entry record; groups jsonb:='{}'; output_result jsonb:='[]'; key text; entry jsonb; reason text;
begin
 perform smart_private.require_operator();
 -- Serialize allocation checks across batches, in addition to row locks.
 perform pg_advisory_xact_lock(20261123);
 select * into b from smart_private.pdf_import_batches where id=p_id for update;
 if b.id is null or b.actor_id<>auth.uid() then raise exception 'Lote indisponível.';end if;
 if b.state='confirmed' then
  if b.selection is distinct from p_selection then raise exception 'Lote já confirmado com outra seleção.';end if;
  return b.result;
 end if;
 if b.state<>'review' or jsonb_typeof(p_selection) is distinct from 'array' or jsonb_array_length(p_selection) not between 1 and 5000 then raise exception 'Seleção inválida.';end if;
 for selected_row in
  with files as materialized(select id,parsed->>'origin' origin,parsed->'rows' rows from smart_private.pdf_import_files where batch_id=p_id),
  source_rows as materialized(select f.id file_id,f.origin,r.value row_value,r.ordinality position
    from files f cross join lateral jsonb_array_elements(f.rows) with ordinality r),
  totals as materialized(select file_id,row_value->>'sequence' sequence,
    case when bool_and(coalesce(row_value->>'ordered','') ~ '^[0-9]{1,6}(\.[0-9]{1,2})?$') then sum((row_value->>'ordered')::numeric) end distribution_total
    from source_rows group by file_id,row_value->>'sequence'),
  selection as(select value s,ordinality from jsonb_array_elements(p_selection) with ordinality)
  select x.s,r.file_id,r.origin,r.row_value r,t.distribution_total
  from selection x left join source_rows r on r.file_id=(x.s->>'file_id')::uuid
   and r.position=case when coalesce(x.s->>'index','') ~ '^[0-9]{1,5}$' then (x.s->>'index')::int else -1 end
  left join totals t on t.file_id=r.file_id and t.sequence=r.row_value->>'sequence' order by x.ordinality
 loop
  s:=selected_row.s;r:=selected_row.r;
  if selected_row.file_id is null or coalesce(s->>'index','') !~ '^[0-9]{1,5}$' then raise exception 'Arquivo ou índice inválido.';end if;
  if coalesce((r->>'parser_version')::int,0)>=3 and selected_row.distribution_total is distinct from (r->>'commercial_quantity')::numeric then raise exception 'Distribuição comercial incompleta.';end if;
  if r is null or r->>'order' !~ '^[A-Z]{2}[0-9]{1,20}$' or r->>'line' !~ '^[0-9]{1,20}$' or r->>'code' !~ '^(BMA|BPZ)[0-9]{7}$'
   or coalesce(r->>'ordered','') !~ '^[0-9]{1,6}(\.[0-9]{1,2})?$' or (r->>'ordered')::numeric<=0
   or coalesce(r->>'sequence','') !~ '^[0-9]{1,20}$' then raise exception 'Linha original inválida.';end if;
  target_project:=smart_private.destination_code(s->>'project');target_station:=smart_private.destination_code(s->>'station');
  if not smart_private.valid_destination(target_project,target_station)
   or length(btrim(coalesce(s->>'description',''))) not between 1 and 500 or coalesce(s->>'quantity','') !~ '^[0-9]{1,6}(\.[0-9]{1,2})?$'
   then raise exception 'Corrija destino, descrição e quantidade.';end if;
  reason:=btrim(coalesce(s->>'reason',''));
  if ((r->>'project',r->>'station',r->>'description') is distinct from (target_project,target_station,btrim(s->>'description')) or (jsonb_array_length(coalesce(r->'warnings','[]'))>0 or jsonb_array_length(coalesce(r->'reconciliation_warnings','[]'))>0))
   and length(reason)<5 then raise exception 'Justifique a correção ou divergência da etiqueta.';end if;
  if length(reason)>1000 then raise exception 'Justificativa muito longa.';end if;
  qty:=(s->>'quantity')::numeric;
  insert into smart_private.pdf_order_lines(origin,order_number,original_line,code,original,ordered)
  values(selected_row.origin,r->>'order',r->>'line',r->>'code',r-'errors'-'warnings'-'page',(r->>'ordered')::numeric) on conflict do nothing;
  select * into l from smart_private.pdf_order_lines where origin=selected_row.origin and order_number=r->>'order' and original_line=r->>'line' and code=r->>'code' for update;
  if l.id is null or not smart_private.pdf_original_matches(l.original,r-'errors'-'warnings'-'page') then raise exception 'Pedido alterado desde a importação anterior. Revisão administrativa necessária.';end if;
  select coalesce(sum(quantity),0) into used from smart_private.pdf_order_allocations where line_id=l.id and cancelled_at is null;
  if qty<=0 or qty+used>l.ordered then raise exception 'Quantidade superior ao saldo importável do pedido %, linha %.',l.order_number,l.original_line;end if;
  key:=target_project||'|'||target_station;
  if not groups ? key then
   select * into d from public.create_picking(target_project,target_station);
   update public.picking_documents set import_state='pending' where id=d.id;
   groups:=groups||jsonb_build_object(key,d.id);
  else select * into d from public.picking_documents where id=(groups->>key)::uuid;end if;
  item_id:=gen_random_uuid();box_id:=d.boxes->0->>'id';
  insert into smart_private.pdf_order_allocations(batch_id,file_id,line_id,document_id,item_id,quantity,corrected,reason)
   values(p_id,selected_row.file_id,l.id,d.id,item_id,qty,s,reason);
  entry:=smart_private.item_metadata(r)||jsonb_build_object('purchase_order_full',l.order_number,'order_sequence',r->>'sequence','destination_type',case when target_project ~ '^ORDSAT[0-9]+$' then 'SAT' else 'PROJECT' end)||jsonb_build_object('id',item_id,'code',l.code,'qty',qty,'project',target_project,'station',target_station,'box',box_id,
   'purchase_order',substring(l.order_number from 3),'purchase_order_item',l.original_line,'invoice_number','','qr_prefix','',
   'scanned_at',now(),'operator',d.responsible,'description',btrim(s->>'description'),'source','PDF','source_order',l.order_number,'source_line',l.original_line);
  entry_values:=array_append(entry_values,entry);entry_documents:=array_append(entry_documents,d.id);
  insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'pdf.allocate',l.id::text,jsonb_build_object('batch',p_id,'document',d.id,'item',item_id,'before',r,'after',s,'quantity',qty,'reason',reason));
 end loop;
 -- All selected rows, balances and allocations are validated before any item array is published.
 for group_entry in select document_id as key,jsonb_agg(value order by n) as value from unnest(entry_values,entry_documents) with ordinality u(value,document_id,n) group by document_id order by document_id loop
  update public.picking_documents set items=group_entry.value where id=group_entry.key::uuid;
 end loop;
 select jsonb_agg(jsonb_build_object('id',id,'number',number,'project',project,'station',station,'items',jsonb_array_length(items),'status','pending') order by project,station)
 into output_result from public.picking_documents where id in(select value::text::uuid from jsonb_each_text(groups));
 update smart_private.pdf_import_batches set state='confirmed',selection=p_selection,result=output_result,confirmed_at=now() where id=p_id;
 return output_result;
end $$;

create function public.lookup_staged_pdf_order(p_actor uuid,p_batch uuid,p_hash text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not exists(select 1 from public.app_members where user_id=p_actor and active and role in ('admin','operator'))
  or not exists(select 1 from smart_private.pdf_import_batches where id=p_batch and actor_id=p_actor and state='review')
 then raise exception 'Lote indisponível.';end if;
 select jsonb_build_object('id',f.id,'hash',f.sha256,'rows',jsonb_array_length(f.parsed->'rows'),'pages',f.pages,'cached',true)
 into result from smart_private.pdf_import_files f where f.batch_id=p_batch and f.sha256=p_hash;
 return result;
end $$;
revoke all on function public.lookup_staged_pdf_order(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.lookup_staged_pdf_order(uuid,uuid,text) to service_role;

do $migration$
declare definition text;anchor text:=' insert into smart_private.pdf_import_files(batch_id,name,sha256,path,pages,parsed)';
begin
 definition:=pg_get_functiondef('public.stage_pdf_order(uuid,uuid,text,text,text,integer,jsonb)'::regprocedure);
 if position(anchor in definition)=0 then raise exception 'Staging não reconhecido. Inspecione antes de implantar.';end if;
 definition:=replace(definition,anchor,
  ' if (select coalesce(sum(jsonb_array_length(parsed->''rows'')),0) from smart_private.pdf_import_files where batch_id=p_batch and sha256<>p_hash)+jsonb_array_length(p_parsed->''rows'')>5000 then raise exception ''Limite de 5.000 linhas por lote excedido.'';end if;'||chr(10)||anchor);
 execute definition;
end $migration$;
notify pgrst, 'reload schema';
commit;
