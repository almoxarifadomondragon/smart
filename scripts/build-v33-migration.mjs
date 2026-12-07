// Deterministic assembly from the inspected V3.2 definitions. No remote connection.
import fs from 'node:fs';
const defs=JSON.parse(fs.readFileSync('supabase/v33-base-functions.json','utf8'));
const base=fs.readFileSync('supabase/v33-physical-management.sql','utf8');
const changed=[];
function replace(f,find,value){if(!f.definition.includes(find))throw Error('Expected fragment absent: '+f.name+' '+find);f.definition=f.definition.replaceAll(find,value);}
for(const original of defs){const f={...original};
 if(f.name==='check_physical_boxes')replace(f,"if box.status='closed'", "if box.status not in ('available','in_use')");
 if(f.name==='list_physical_boxes')replace(f,"status<>'closed'","status in ('available','in_use')");
 if(f.name==='physical_box_public'){
  replace(f,"p_box.status<>'closed'", "p_box.status in ('available','in_use')");
  replace(f,"'created_at',p_box.created_at", "'created_by',p_box.created_by,'cancelled_at',p_box.cancelled_at,'cancelled_by',p_box.cancelled_by,'cancellation_reason',p_box.cancellation_reason,'cancellation_notes',p_box.cancellation_notes,'created_at',p_box.created_at");
  replace(f,"'can_close',", "'can_cancel',p_box.status='available' and smart_private.is_operator() and (p_box.created_by=auth.uid() or smart_private.is_member(true)) and not exists(select 1 from smart_private.physical_box_usage u where u.physical_box_id=p_box.id),'can_close',");
  replace(f,"'cancelled_by',p_box.cancelled_by", "'cancelled_by_name',p_box.cancelled_by_name,'cancelled_by',p_box.cancelled_by");
 }
 if(f.name==='get_physical_box'){
  replace(f,"d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',p_id::text))", "d.id in (select smart_private.physical_box_document_ids(p_id))");
  replace(f,"b->>'physical_box_id'=p_id::text", "smart_private.effective_physical_box(d.id,b->>'id',b->>'physical_box_id')=p_id");
  replace(f,'with linked as materialized (',"perform smart_private.assert_physical_box_contents(p_id);\n with linked as materialized (");
 }
 if(f.name==='search_physical_boxes'){
  replace(f,"('available','in_use','closed')", "('available','in_use','closed','cancelled','all','active','empty')");
  replace(f,'(p_status is null or b.status=p_status)',"((p_status is null and b.status<>'cancelled') or p_status='all' or (p_status='active' and b.status in ('available','in_use')) or (p_status='empty' and b.status in ('available','in_use') and not exists(select 1 from public.picking_documents x where x.id in(select smart_private.physical_box_document_ids(b.id)) and exists(select 1 from jsonb_array_elements(x.boxes) v join lateral jsonb_array_elements(x.items) i on i->>'box'=v->>'id' where smart_private.effective_physical_box(x.id,v->>'id',v->>'physical_box_id')=b.id))) or b.status=p_status)");
  replace(f,"doc.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',b.id::text))", "doc.id in (select smart_private.physical_box_document_ids(b.id))");
  replace(f,"v->>'physical_box_id'=b.id::text", "smart_private.effective_physical_box(doc.id,v->>'id',v->>'physical_box_id')=b.id");
 }
 if(['get_physical_box','search_physical_boxes'].includes(f.name)){
  f.definition=f.definition.replaceAll('select smart_private.physical_box_document_ids(p_id)','select document_id from smart_private.physical_box_current_links where physical_box_id=p_id')
   .replaceAll('select smart_private.physical_box_document_ids(b.id)','select document_id from smart_private.physical_box_current_links where physical_box_id=b.id')
   .replaceAll("smart_private.effective_physical_box(d.id,b->>'id',b->>'physical_box_id')=p_id","exists(select 1 from smart_private.physical_box_current_links c where c.document_id=d.id and c.volume_id=(b->>'id')::uuid and c.physical_box_id=p_id)")
   .replaceAll("smart_private.effective_physical_box(doc.id,v->>'id',v->>'physical_box_id')=b.id","exists(select 1 from smart_private.physical_box_current_links c where c.document_id=doc.id and c.volume_id=(v->>'id')::uuid and c.physical_box_id=b.id)")
   .replaceAll("smart_private.effective_physical_box(x.id,v->>'id',v->>'physical_box_id')=b.id","exists(select 1 from smart_private.physical_box_current_links c where c.document_id=x.id and c.volume_id=(v->>'id')::uuid and c.physical_box_id=b.id)");
  if(f.name==='get_physical_box')replace(f,"d.status='cancelled' and d.id in (select document_id from smart_private.physical_box_current_links where physical_box_id=p_id)","d.status='cancelled' and (d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',p_id::text)) or d.id in (select document_id from smart_private.physical_box_current_links where physical_box_id=p_id))");
 }
 if(f.name==='box_delivery_review')replace(f,"contents->'box'->>'status'='closed'", "contents->'box'->>'status' not in ('available','in_use')");
 if(f.name==='save_picking_impl')replace(f,"not exists(select 1 from public.picking_documents d where d.boxes @> jsonb_build_array(jsonb_build_object('physical_box_id',b.id::text)))", "not exists(select 1 from smart_private.physical_box_document_ids(b.id))");
 if(f.name==='finalize_picking')replace(f,"if doc.status='confirmed' then return doc; end if;", "if doc.status='confirmed' then return doc; end if;\n perform smart_private.check_physical_boxes(doc.boxes,doc.project,doc.station);\n perform smart_private.assert_unbound_approval(doc);");
 if(f.name==='create_physical_box')replace(f,'  insert into smart_private.physical_boxes(id,project,station,name,created_by)',`  perform pg_advisory_xact_lock(hashtextextended(doc.project||'|'||doc.station||'|'||smart_private.physical_box_normalized_name(requested_name),330034));
  if exists(select 1 from smart_private.physical_boxes b where b.project=smart_private.destination_code(doc.project) and b.station=smart_private.destination_code(doc.station) and b.status in ('available','in_use') and smart_private.physical_box_normalized_name(b.name)=smart_private.physical_box_normalized_name(requested_name))
  and not exists(select 1 from smart_private.physical_box_operations o where o.actor_id=auth.uid() and o.kind='create' and o.result is null and o.input->>'document_id'=p_document::text and o.input->>'box_id'=p_id::text and o.input->>'duplicate_confirmed'='true' and length(btrim(o.input->>'reason')) between 10 and 500)
  then raise exception using errcode='P4228',message='Existem caixas semelhantes. Utilize uma existente ou confirme justificadamente outra caixa.';end if;
  insert into smart_private.physical_boxes(id,project,station,name,created_by)`);
 if(f.definition!==original.definition)changed.push(f);
}
const normalize=s=>s.replaceAll('\r\n','\n');
// Definition literals normalize both sides, including Monaco's Windows paste.
const guards=changed.map(f=>{const o=defs.find(x=>x.schema===f.schema&&x.name===f.name&&x.identity===f.identity);const signature=o.schema+'.'+o.name+'('+o.identity.split(',').map(s=>s.trim().replace(/^\w+\s+/, '')).join(',')+')';return `if replace(pg_get_functiondef('${signature}'::regprocedure),E'\\r\\n',E'\\n') is distinct from replace($expected$${normalize(o.definition)}$expected$,E'\\r\\n',E'\\n') then raise exception 'Definição divergente: ${o.name}';end if;`;}).join('\n');
const sql=`begin;\nset local lock_timeout='5s';\ndo $guard$ begin\n${guards}\nend $guard$;\n${base}\n${changed.map(f=>normalize(f.definition)+';').join('\n')}\nnotify pgrst,'reload schema';\ncommit;\n`;
fs.writeFileSync('supabase/migrations/20261207184202_safe_physical_management_v33.sql',sql);
console.log({changed:changed.map(f=>f.schema+'.'+f.name),bytes:sql.length});
