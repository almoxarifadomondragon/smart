begin;set local lock_timeout='5s';
select set_config('smart.v3_documents',(select md5(coalesce(jsonb_agg(to_jsonb(d) order by id)::text,'[]')) from public.picking_documents d),true);
select set_config('smart.v3_allocations',(select md5(coalesce(jsonb_agg(to_jsonb(a) order by id)::text,'[]')) from smart_private.pdf_order_allocations a),true);
do $$ begin if position('item_duplicate_review' in pg_get_functiondef('smart_private.guard_pdf_document()'::regprocedure))=0 then raise exception 'Versão documental não reconhecida; inspecione antes de migrar.';end if;end $$;
create function smart_private.valid_destination(p_project text,p_station text) returns boolean language sql immutable set search_path='' as $$select coalesce((smart_private.destination_code(p_project) ~ '^[0-9]{1,20}$' and smart_private.destination_code(p_station) ~ '^[0-9]{1,20}$') or (smart_private.destination_code(p_project) ~ '^ORDSAT[0-9]{1,20}$' and smart_private.destination_code(p_station)='0'),false)$$;
revoke all on function smart_private.valid_destination(text,text) from public,anon,authenticated,service_role;
create function smart_private.item_metadata(p_item jsonb) returns jsonb language plpgsql immutable set search_path='' as $$
declare r jsonb:='{}';k text;v text;
begin
 foreach k in array array['supplier_name','supplier_code','manufacturer_reference','manufacturer_name','drawing_code','order_sequence','purchase_order_full','destination_type'] loop
 if p_item ? k then
  if jsonb_typeof(p_item->k) is distinct from 'string' then raise exception 'Metadado textual inválido: %',k;end if;
  v:=btrim(p_item->>k);if length(v)>(case when k='supplier_name' then 240 else 500 end) or v ~ '[[:cntrl:]]' then raise exception 'Metadado inválido: %',k;end if;
  if k='drawing_code' and v<>'' and v !~ '^BP[0-9]+-[0-9]+-[0-9]+[^[:space:]]*$' then raise exception 'Código BP inválido.';end if;
  r:=r||jsonb_build_object(k,v);
 end if;end loop;return r;end $$;
revoke all on function smart_private.item_metadata(jsonb) from public,anon,authenticated,service_role;
-- Compare immutable legacy fields without inventing metadata for historical allocations.
create function smart_private.pdf_original_matches(p_old jsonb,p_new jsonb) returns boolean language sql immutable set search_path='' as $$select case when p_old ? 'parser_version' then p_old=p_new else p_old=(select jsonb_object_agg(k,p_new->k) from jsonb_object_keys(p_old) k) end$$;
revoke all on function smart_private.pdf_original_matches(jsonb,jsonb) from public,anon,authenticated,service_role;


create or replace function smart_private.assert_uniform_destination(p_project text,p_station text,p_items jsonb) returns void
language plpgsql immutable set search_path='' as $$
declare item jsonb;
begin
 if jsonb_array_length(p_items)>0 and not smart_private.valid_destination(p_project,p_station) then raise exception using errcode='P4223',message='Destino inválido: use projeto/estação numéricos ou ORDSAT com estação 0.';end if;
 select i into item from jsonb_array_elements(p_items) i where smart_private.destination_code(p_project)='' or smart_private.destination_code(p_station)=''
 or smart_private.destination_code(i->>'project')<>smart_private.destination_code(p_project) or smart_private.destination_code(i->>'station')<>smart_private.destination_code(p_station) limit 1;
 if found then raise exception using errcode='P4223',message=format(E'Peça não pertence a esta separação.\nProjeto esperado: %s\nEstação esperada: %s\nProjeto identificado no QR Code: %s\nEstação identificada no QR Code: %s',coalesce(nullif(smart_private.destination_code(p_project),''),'Não definido'),coalesce(nullif(smart_private.destination_code(p_station),''),'Não definida'),coalesce(nullif(smart_private.destination_code(item->>'project'),''),'Não informado'),coalesce(nullif(smart_private.destination_code(item->>'station'),''),'Não informada'));end if;
end $$;


create or replace function public.create_picking(p_project text, p_station text)
returns public.picking_documents language plpgsql security definer set search_path='' as $$
declare result public.picking_documents; operator_name text;
begin
 perform smart_private.require_operator();
 select full_name into operator_name from public.app_members where user_id=auth.uid() and active;
 if operator_name is null then raise exception 'Usuário não autorizado no almoxarifado.'; end if;
 if length(p_project)>120 or length(p_station)>120 then raise exception 'Projeto ou estação muito longo.'; end if;
 if (btrim(coalesce(p_project,''))<>'' or btrim(coalesce(p_station,''))<>'') and not smart_private.valid_destination(p_project,p_station) then raise exception 'Destino inválido: ORDSAT exige estação 0; projetos normais usam números.';end if;
 insert into public.picking_documents(owner_id,responsible,project,station,boxes)
 values(auth.uid(),operator_name,smart_private.destination_code(p_project),smart_private.destination_code(p_station),jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'name','Caixa 01')))
 returning * into result;
 return result;
end $$;


create or replace function smart_private.save_picking_impl(p_id uuid, p_project text, p_station text, p_boxes jsonb, p_items jsonb, p_revision bigint)
 RETURNS public.picking_documents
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
end $function$;


create or replace function smart_private.guard_pdf_document() returns trigger
language plpgsql security definer set search_path='' as $$
declare a record; item jsonb; previous_item jsonb; normalized jsonb:='[]'; review jsonb; ack jsonb; origin text; old_origin text; meta jsonb; factual jsonb; meta_key text;
begin
 if old.import_state in ('pending','cancelled') and (new.items is distinct from old.items or new.boxes is distinct from old.boxes or new.status is distinct from old.status)
 and not exists(select 1 from smart_private.pdf_import_batches b join smart_private.pdf_order_allocations x on x.batch_id=b.id where x.document_id=old.id and b.state='review' and b.actor_id=auth.uid()) then raise exception 'Inicie a separação pendente antes de editar ou confirmar.';end if;
 -- Email/status bookkeeping must never rewrite frozen item JSON.
 if new.items is not distinct from old.items and new.boxes is not distinct from old.boxes and new.status is not distinct from old.status then return new;end if;
 if exists(select 1 from jsonb_array_elements(new.items) i group by i->>'id' having count(*)>1) then raise exception 'Identidade de item repetida.';end if;
 -- A regular edit cannot remove, replace or recycle any persisted documentary UUID.
 if exists(select 1 from smart_private.pdf_order_allocations x join jsonb_array_elements(old.items) i on x.item_id::text=i->>'id'
 where x.document_id=old.id and not exists(select 1 from jsonb_array_elements(new.items) n where n->>'id'=x.item_id::text)) then
 raise exception 'Item PDF vinculado não pode ser excluído ou ter o UUID substituído por edição comum. Use o fluxo autorizado de cancelamento documental.';end if;
 for item in select value from jsonb_array_elements(new.items) loop
  origin:=null;meta:=smart_private.item_metadata(item);item:=item||meta;
  if coalesce(item->>'code','') !~ '^(BMA|BPZ)[0-9]{7}$' then raise exception 'Código BMA/BPZ inválido.';end if;
  select value into previous_item from jsonb_array_elements(old.items) i where i->>'id'=item->>'id';
  select x.*,l.order_number,l.original_line,l.code,l.original into a from smart_private.pdf_order_allocations x join smart_private.pdf_order_lines l on l.id=x.line_id where x.item_id=(item->>'id')::uuid;
  if found then
   if a.document_id<>new.id or a.cancelled_at is not null then raise exception 'UUID documental não pertence a este registro ativo.';end if;
   if (item ? 'source' and item->>'source' is distinct from 'PDF') or (item ? 'pdf_allocation_id' and item->>'pdf_allocation_id' is distinct from a.id::text) or (item ? 'source_order' and item->>'source_order' is distinct from a.order_number) or (item ? 'source_line' and item->>'source_line' is distinct from a.original_line) then raise exception 'Origem e alocação PDF são imutáveis.';end if;
   if item->>'code' is distinct from a.code or item->>'project' is distinct from (a.corrected->>'project') or item->>'station' is distinct from (a.corrected->>'station') or ((item->>'qty')::numeric<=0 or (item->>'qty')::numeric>a.quantity)
    or item->>'purchase_order' is distinct from substring(a.order_number from 3) or item->>'purchase_order_item' is distinct from a.original_line then raise exception 'O item PDF deve respeitar código, destino, pedido, linha e quantidade reservados. Faça outra importação para o saldo.';end if;
   factual:=smart_private.item_metadata(a.original)||jsonb_build_object('order_sequence',coalesce(a.original->>'sequence',''),'purchase_order_full',a.order_number,'destination_type',case when item->>'project' ~ '^ORDSAT[0-9]+$' then 'SAT' else 'PROJECT' end);
   foreach meta_key in array array['manufacturer_reference','manufacturer_name','drawing_code','order_sequence','purchase_order_full','destination_type'] loop
    if item ? meta_key and factual ? meta_key and item->meta_key is distinct from factual->meta_key then raise exception 'Metadado PDF imutável: %',meta_key;end if;
   end loop;
   item:=item||factual||jsonb_build_object('supplier_name',coalesce(meta->>'supplier_name',previous_item->>'supplier_name',a.original->>'supplier_name',''),'supplier_code',coalesce(meta->>'supplier_code',previous_item->>'supplier_code',a.original->>'supplier_code',''));
   item:=item||jsonb_build_object('source','PDF','source_order',a.order_number,'source_line',a.original_line,'pdf_allocation_id',a.id,'description',a.corrected->>'description');
  else
   if item->>'source'='PDF' or item ? 'pdf_allocation_id' or item ? 'source_order' or item ? 'source_line' then raise exception 'Origem PDF exige uma alocação documental real validada pelo servidor.';end if;
   item:=item||jsonb_build_object('drawing_code',case when coalesce(item->>'manufacturer_reference','') ~ '^BP[0-9]+-[0-9]+-[0-9]+[^[:space:]]*$' then item->>'manufacturer_reference' else '' end,'destination_type',case when item->>'project' ~ '^ORDSAT[0-9]+$' then 'SAT' else 'PROJECT' end);old_origin:=previous_item->>'source';origin:=coalesce(item->>'source',old_origin,case when previous_item is null then 'Manual' end);
   if origin is not null and origin not in ('Manual','QR') then raise exception 'Origem operacional inválida.';end if;
   if old_origin is not null and old_origin is distinct from origin then raise exception 'A origem operacional original não pode ser alterada.';end if;
   if origin is not null then item:=item||jsonb_build_object('source',origin);end if;
   if previous_item is null or (previous_item->>'code',previous_item->>'project',previous_item->>'station',previous_item->'qty',previous_item->>'purchase_order',previous_item->>'purchase_order_item') is distinct from
    (item->>'code',item->>'project',item->>'station',item->'qty',item->>'purchase_order',item->>'purchase_order_item') then
    if exists(select 1 from jsonb_array_elements(new.items) n where n->>'id'<>item->>'id' and n->>'code'=item->>'code' and not exists(select 1 from jsonb_array_elements(old.items) o where o->>'id'=n->>'id')) then raise exception 'Registre possíveis duplicidades uma peça por vez, conferindo o alerta.';end if;
    review:=smart_private.item_duplicate_review(new.id,item);ack:=item->'duplicate_ack';
    if (review->>'total')::bigint>0 then
     if ack->>'fingerprint' is distinct from review->>'fingerprint' or length(btrim(coalesce(ack->>'reason',''))) not between 10 and 1000 then raise exception using errcode='P4094',message='Este código já possui registro para o mesmo projeto e estação. Confira os possíveis duplicados e justifique o registro adicional. Havendo vínculo PDF, utilize o saldo documental quando aplicável.';end if;
     item:=item||jsonb_build_object('duplicate_review',review||jsonb_build_object('reason',btrim(ack->>'reason'),'actor',auth.uid(),'at',now()));
    else item:=item-'duplicate_review';end if;
    insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),case when previous_item is null then 'picking.item.add' else 'picking.item.edit' end,new.id::text,jsonb_build_object('item',item->>'id','before',previous_item,'after',item-'duplicate_ack','source',origin,'duplicate_review',item->'duplicate_review'));
   elsif previous_item ? 'duplicate_review' then item:=item||jsonb_build_object('duplicate_review',previous_item->'duplicate_review');end if;
   item:=item-'duplicate_ack';
  end if;
  if (coalesce(previous_item->>'supplier_name',''),coalesce(previous_item->>'supplier_code','')) is distinct from (coalesce(item->>'supplier_name',''),coalesce(item->>'supplier_code','')) then
  insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'picking.supplier',new.id::text,jsonb_build_object('item',item->>'id','before',jsonb_build_object('name',previous_item->>'supplier_name','code',previous_item->>'supplier_code'),'after',jsonb_build_object('name',item->>'supplier_name','code',item->>'supplier_code'),'source',coalesce(origin,'PDF'),'change_origin',case when item->>'supplier_change_origin'='batch' then 'batch' else 'individual' end));end if;item:=item-'supplier_change_origin';
  normalized:=normalized||jsonb_build_array(item);
 end loop;
 for previous_item in select value from jsonb_array_elements(old.items) o where not exists(select 1 from jsonb_array_elements(new.items) n where n->>'id'=o->>'id') loop
  insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'picking.item.remove',new.id::text,jsonb_build_object('before',previous_item));
 end loop;
 new.items:=normalized;return new;
end $$;


create or replace function public.stage_pdf_order(p_actor uuid,p_batch uuid,p_name text,p_hash text,p_path text,p_pages integer,p_parsed jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare f uuid;
begin
 if not exists(select 1 from public.app_members where user_id=p_actor and active and role in ('admin','operator')) then raise exception 'Operador não autorizado.'; end if;
 perform 1 from smart_private.pdf_import_batches where id=p_batch and actor_id=p_actor and state='review' for update;
 if not found then raise exception 'Lote indisponível.';end if;
 if p_name is null or length(p_name)>255 or p_path<>p_actor::text||'/'||p_batch::text||'/'||p_hash||'.pdf'
 or jsonb_typeof(p_parsed->'rows') is distinct from 'array' or jsonb_array_length(p_parsed->'rows') not between 1 and 5000
 or coalesce(p_parsed->>'order','') !~ '^[A-Z]{2}[0-9]{1,20}$' then raise exception 'Documento inválido.';end if;
 if (select count(*) from smart_private.pdf_import_files where batch_id=p_batch)>=25
 and not exists(select 1 from smart_private.pdf_import_files where batch_id=p_batch and sha256=p_hash) then raise exception 'Limite de 25 arquivos.';end if;
 insert into smart_private.pdf_import_files(batch_id,name,sha256,path,pages,parsed)
 values(p_batch,p_name,p_hash,p_path,p_pages,p_parsed) on conflict(batch_id,sha256) do update set name=smart_private.pdf_import_files.name returning id into f;
 return f;
end $$;


create or replace function public.confirm_pdf_import(p_id uuid,p_selection jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare b smart_private.pdf_import_batches; f smart_private.pdf_import_files; r jsonb; s jsonb; l smart_private.pdf_order_lines;
 qty numeric; used numeric; d public.picking_documents; target_project text; target_station text; item_id uuid; box_id text;
 groups jsonb:='{}'; output_result jsonb:='[]'; key text; entry jsonb; reason text;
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
 for s in select value from jsonb_array_elements(p_selection) loop
  select * into f from smart_private.pdf_import_files where id=(s->>'file_id')::uuid and batch_id=p_id;
  if f.id is null or coalesce(s->>'index','') !~ '^[0-9]{1,5}$' then raise exception 'Arquivo ou índice inválido.';end if;
  r:=f.parsed->'rows'->((s->>'index')::int-1);
  if coalesce((r->>'parser_version')::int,0)>=3 then
   if (select sum((v->>'ordered')::numeric) from jsonb_array_elements(f.parsed->'rows') v where v->>'sequence'=r->>'sequence') is distinct from (r->>'commercial_quantity')::numeric then raise exception 'Distribuição comercial incompleta.';end if;
  end if;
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
  values(f.parsed->>'origin',r->>'order',r->>'line',r->>'code',r-'errors'-'warnings'-'page',(r->>'ordered')::numeric) on conflict do nothing;
  select * into l from smart_private.pdf_order_lines where origin=f.parsed->>'origin' and order_number=r->>'order' and original_line=r->>'line' and code=r->>'code' for update;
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
   values(p_id,f.id,l.id,d.id,item_id,qty,s,reason);
  entry:=smart_private.item_metadata(r)||jsonb_build_object('purchase_order_full',l.order_number,'order_sequence',r->>'sequence','destination_type',case when target_project ~ '^ORDSAT[0-9]+$' then 'SAT' else 'PROJECT' end)||jsonb_build_object('id',item_id,'code',l.code,'qty',qty,'project',target_project,'station',target_station,'box',box_id,
   'purchase_order',substring(l.order_number from 3),'purchase_order_item',l.original_line,'invoice_number','','qr_prefix','',
   'scanned_at',now(),'operator',d.responsible,'description',btrim(s->>'description'),'source','PDF','source_order',l.order_number,'source_line',l.original_line);
  update public.picking_documents set items=items||jsonb_build_array(entry) where id=d.id;
  insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'pdf.allocate',l.id::text,jsonb_build_object('batch',p_id,'document',d.id,'item',item_id,'before',r,'after',s,'quantity',qty,'reason',reason));
 end loop;
 select jsonb_agg(jsonb_build_object('id',id,'number',number,'project',project,'station',station,'items',jsonb_array_length(items),'status','pending') order by project,station)
 into output_result from public.picking_documents where id in(select value::text::uuid from jsonb_each_text(groups));
 update smart_private.pdf_import_batches set state='confirmed',selection=p_selection,result=output_result,confirmed_at=now() where id=p_id;
 return output_result;
end $$;


create or replace function public.preview_pdf_import(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare b smart_private.pdf_import_batches; output jsonb;
begin
 perform smart_private.require_operator();
 select * into b from smart_private.pdf_import_batches where id=p_id;
 if b.id is null or b.actor_id<>auth.uid() then raise exception 'Lote indisponível.';end if;
 select jsonb_build_object('batch',b.id,'state',b.state,'result',b.result,'files',coalesce(jsonb_agg(jsonb_build_object(
 'id',f.id,'name',f.name,'hash',f.sha256,'pages',f.pages,'header',f.parsed-'rows','rows',(
 select coalesce(jsonb_agg(r||jsonb_build_object('index',n,'file_id',f.id,'allocated',coalesce((select sum(a.quantity) from smart_private.pdf_order_allocations a where a.line_id=l.id and a.cancelled_at is null),0),
 'conflict',l.id is not null and not smart_private.pdf_original_matches(l.original,r-'errors'-'warnings'-'page')) order by n),'[]')
 from jsonb_array_elements(f.parsed->'rows') with ordinality as src(r,n)
 left join smart_private.pdf_order_lines l on l.origin=f.parsed->>'origin' and l.order_number=r->>'order' and l.original_line=r->>'line'
 )) order by f.name),'[]')) into output from smart_private.pdf_import_files f where f.batch_id=p_id;
 return output;
end $$;


create or replace function public.preview_recipients(p_id uuid,p_additional jsonb default '[]',p_exception_reason text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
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
end $$;

create function public.lookup_item_metadata(p_code text,p_order text,p_line text,p_project text,p_station text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare matches jsonb;begin perform smart_private.require_operator();
 if coalesce(p_code,'') !~ '^(BMA|BPZ)[0-9]{7}$' or coalesce(p_line,'') !~ '^[0-9]{1,20}$' or coalesce(p_order,'') !~ '^([A-Z]{2}[0-9]{1,20}|[0-9]{1,40})$' then raise exception 'Informe código, pedido e linha completos.';end if;
 select coalesce(jsonb_agg(to_jsonb(m)),'[]') into matches from (select distinct l.id,l.order_number,l.original from smart_private.pdf_order_lines l join smart_private.pdf_order_allocations a on a.line_id=l.id where a.cancelled_at is null and l.code=p_code and l.original_line=p_line and (l.order_number=p_order or substring(l.order_number from 3)=p_order) and a.corrected->>'project'=smart_private.destination_code(p_project) and a.corrected->>'station'=smart_private.destination_code(p_station)) m;
 if jsonb_array_length(matches)<>1 then return jsonb_build_object('matches',jsonb_array_length(matches));end if;
 return jsonb_build_object('matches',1,'metadata',smart_private.item_metadata(matches->0->'original')||jsonb_build_object('purchase_order_full',matches->0->>'order_number'));
 end $$;
 revoke all on function public.lookup_item_metadata(text,text,text,text,text) from public,anon,authenticated;grant execute on function public.lookup_item_metadata(text,text,text,text,text) to authenticated;

create or replace function public.search_picking_documents_v3(

 p_number text default null, p_project text default null, p_station text default null,

 p_bma text default null, p_from date default null, p_to date default null,

 p_page integer default 1, p_scope text default 'confirmed', p_supplier text default null,p_reference text default null,p_order text default null

) returns jsonb language plpgsql stable security invoker set search_path='' as $$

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

end $$;

revoke all on function public.search_picking_documents_v3(text,text,text,text,date,date,integer,text,text,text,text) from public,anon;grant execute on function public.search_picking_documents_v3(text,text,text,text,date,date,integer,text,text,text,text) to authenticated;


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


create function public.supplier_suggestions() returns jsonb language plpgsql stable security definer set search_path='' as $$declare r jsonb;begin perform smart_private.require_operator();select coalesce(jsonb_agg(to_jsonb(s)),'[]') into r from (select distinct i->>'supplier_code' supplier_code,i->>'supplier_name' supplier_name from public.picking_documents d cross join lateral jsonb_array_elements(d.items) i where btrim(coalesce(i->>'supplier_name',''))<>'' order by 2 limit 200) s;return r;end $$;
revoke all on function public.supplier_suggestions() from public,anon,authenticated;grant execute on function public.supplier_suggestions() to authenticated;
alter table public.project_managers add column responsible_name text check(length(responsible_name)<=160);
create function public.save_project_manager_named(p_id uuid,p_project text,p_email text,p_active boolean,p_name text) returns public.project_managers language plpgsql security definer set search_path='' as $$declare r public.project_managers;begin perform smart_private.require_member(true);if length(btrim(coalesce(p_name,'')))>160 then raise exception 'Nome inválido.';end if;r:=public.save_project_manager(p_id,p_project,p_email,p_active);update public.project_managers set responsible_name=nullif(btrim(p_name),'') where id=r.id returning * into r;insert into smart_private.audit_log(actor_id,action,target_id,details) values(auth.uid(),'manager.name',r.id::text,jsonb_build_object('name',r.responsible_name));return r;end $$;
revoke all on function public.save_project_manager_named(uuid,text,text,boolean,text) from public,anon,authenticated;grant execute on function public.save_project_manager_named(uuid,text,text,boolean,text) to authenticated;
do $$ begin
 if current_setting('smart.v3_documents') is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(d) order by id)::text,'[]')) from public.picking_documents d) then raise exception 'Histórico modificado; migração revertida.';end if;
 if current_setting('smart.v3_allocations') is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(a) order by id)::text,'[]')) from smart_private.pdf_order_allocations a) then raise exception 'Alocações modificadas; migração revertida.';end if;
end $$;notify pgrst,'reload schema';commit;