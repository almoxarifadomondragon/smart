import {fixture,staged} from './performance-fixture.mjs';import {randomUUID} from 'node:crypto';import {writeFileSync} from 'node:fs';
const {db,rpc}=await fixture(),results=[];
try{for(const count of [100,500,1000]){
 const batch=await staged(db,rpc,count,1,'VH'+(91000+count));const imported=await rpc('confirm_pdf_import',[batch.batch,JSON.stringify(batch.selection)],['uuid','jsonb']);const doc=await rpc('start_pdf_picking',[imported[0].id],['uuid']);
 const items=doc.items.map(i=>({...i,supplier_name:'Atualizado',supplier_code:'',supplier_change_origin:'batch'}));
 for(const phase of ['before','after']){
  const times=[];const payload=phase==='before'?{p_id:doc.id,p_project:doc.project,p_station:doc.station,p_boxes:doc.boxes,p_items:items,p_revision:doc.revision}:{p_id:doc.id,p_operation:randomUUID(),p_revision:doc.revision,p_ids:[],p_all:true,p_name:'Atualizado',p_code:'',p_mode:'replace',p_overwrite:true};
  for(let n=0;n<6;n++){await db.exec('begin');const started=performance.now();if(phase==='before')await rpc('save_picking_versioned',Object.values(payload),['uuid','text','text','jsonb','jsonb','bigint']);else await rpc('update_picking_supplier_batch',Object.values(payload),['uuid','uuid','bigint','jsonb','boolean','text','text','text','boolean']);const ms=performance.now()-started;await db.exec('rollback');if(n)times.push(ms);}
  const ordered=[...times].sort((a,b)=>a-b);const r={scenario:'supplier_pdf',phase,count,n:5,median_ms:ordered[2],p95_ms:ordered[4],request_bytes:Buffer.byteLength(JSON.stringify(payload)),samples_ms:times};results.push(r);console.log(JSON.stringify(r));writeFileSync('tmp/v31-supplier-pdf.json',JSON.stringify(results,null,2));
 }
 // Next case can start after this synthetic document is finalized in the fixture only.
 await db.exec('alter table public.picking_documents disable trigger user');await db.query("update public.picking_documents set import_state='cancelled' where id=$1",[doc.id]);await db.exec('alter table public.picking_documents enable trigger user');
}}finally{await db.close();}
