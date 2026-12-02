import {fixture,staged} from './performance-fixture.mjs';import {writeFileSync,mkdirSync} from 'node:fs';import {randomUUID} from 'node:crypto';
const phase=process.argv[2]||'before',baseline=phase==='before',samples=[];mkdirSync('tmp',{recursive:true});
const {db,rpc}=await fixture({baseline});
const record=(scenario,count,times,extra={})=>{const sorted=[...times].sort((a,b)=>a-b);const result={scenario,count,n:times.length,median_ms:sorted[Math.floor(sorted.length/2)],p95_ms:sorted[Math.ceil(sorted.length*.95)-1],samples_ms:times,...extra};samples.push(result);writeFileSync('tmp/v31-'+phase+'.json',JSON.stringify(samples,null,2));console.log(JSON.stringify(result));};
try{
 for(const count of [20,142,521,...(!baseline&&process.argv.includes('--limit')?[5000]:[])]){
  const {batch,selection}=await staged(db,rpc,count,Math.min(8,count));const times=[];
  for(let repeat=0;repeat<6;repeat++){
   await db.exec('begin');const start=performance.now();const result=await rpc('confirm_pdf_import',[batch,JSON.stringify(selection)],['uuid','jsonb']);const ms=performance.now()-start;await db.exec('rollback');if(repeat)times.push(ms);if(result.length!==Math.min(8,count))throw Error('Grupos incorretos');
  }
  record('confirm_pdf_import',count,times,{groups:Math.min(8,count)});
  // Staging belongs to a unique batch; isolate documentary identity for each scenario.
  await db.query('delete from smart_private.pdf_import_files where batch_id=$1',[batch]);await db.query('delete from smart_private.pdf_import_batches where id=$1',[batch]);
 }
 for(const count of [10,20,50,100,250,500,1000]){
  const d=await rpc('create_picking',['26005','31050'],['text','text']);
  const items=Array.from({length:count},(_,i)=>({id:randomUUID(),code:'BMA'+String(i+1).padStart(7,'0'),project:'26005',station:'31050',qty:1,box:d.boxes[0].id,scanned_at:new Date().toISOString(),operator:'Benchmark',source:'Manual',supplier_name:'Original',supplier_code:''}));
  // Fixture setup is outside measured work; no production data is used.
  await db.exec('alter table public.picking_documents disable trigger user');await db.query('update public.picking_documents set items=$2::jsonb where id=$1',[d.id,JSON.stringify(items)]);await db.exec('alter table public.picking_documents enable trigger user');
  const next=items.map(i=>({...i,supplier_name:'Atualizado',supplier_code:'',supplier_change_origin:'batch'})),times=[];
  const payload=baseline?{p_id:d.id,p_project:d.project,p_station:d.station,p_boxes:d.boxes,p_items:next,p_revision:d.revision}:{p_id:d.id,p_operation:randomUUID(),p_revision:d.revision,p_ids:[],p_all:true,p_name:'Atualizado',p_code:'',p_mode:'replace',p_overwrite:true};
  for(let repeat=0;repeat<6;repeat++){
   await db.exec('begin');const start=performance.now();
   if(baseline)await rpc('save_picking_versioned',Object.values(payload),['uuid','text','text','jsonb','jsonb','bigint']);
   else await rpc('update_picking_supplier_batch',Object.values(payload),['uuid','uuid','bigint','jsonb','boolean','text','text','text','boolean']);
   const ms=performance.now()-start;await db.exec('rollback');if(repeat)times.push(ms);
  }
  record('supplier_batch',count,times,{request_bytes:Buffer.byteLength(JSON.stringify(payload))});
  await db.query('delete from public.picking_documents where id=$1',[d.id]);
 }
}finally{await db.close();}
