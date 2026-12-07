// Paired V3.2/V3.3, disposable PGlite, same rows and rollback per sample.
import {fixture,staged,operator} from './performance-fixture.mjs';import {randomUUID} from 'node:crypto';import fs from 'node:fs';import os from 'node:os';
const migration='supabase/migrations/20261207184202_safe_physical_management_v33.sql';
const {db,rpc}=await fixture({through:'20261207184202'});const results=[];
try{
 await db.exec(`update public.app_members set role='admin';insert into public.notification_recipients(role,email) values('PCP','p@example.invalid'),('Almoxarifado','a@example.invalid');insert into public.project_managers(project_code,email,active,created_by,updated_by) values('26005','g@example.invalid',true,'${operator}','${operator}');`);
 const pdf=await staged(db,rpc,521,8,'VH90081'),s=await staged(db,rpc,500,1,'VH90082');const imported=await rpc('confirm_pdf_import',[s.batch,JSON.stringify(s.selection)],['uuid','jsonb']);const supplier=await rpc('start_pdf_picking',[imported[0].id],['uuid']);
 let draft=await rpc('create_picking',['26005','31050'],['text','text']);const box=await rpc('create_physical_box',[draft.id,randomUUID(),'Benchmark box'],['uuid','uuid','text']);
 const save=(d,boxes=d.boxes,items=d.items)=>rpc('save_picking_versioned',[d.id,d.project,d.station,JSON.stringify(boxes),JSON.stringify(items),d.revision],['uuid','text','text','jsonb','jsonb','bigint']);
 draft=await save(draft,draft.boxes,Array.from({length:500},(_,i)=>({id:randomUUID(),code:'BMA'+String(1000000+i),qty:1,project:draft.project,station:draft.station,box:draft.boxes[0].id,source:'Manual'})));
 let confirmed=await rpc('create_picking',['26005','31050'],['text','text']);confirmed=await save(confirmed,confirmed.boxes.map(v=>({...v,physical_box_id:box.id})),[{id:randomUUID(),code:'BMA2000000',qty:1,box:confirmed.boxes[0].id,project:confirmed.project,station:confirmed.station,source:'Manual'}]);const p=await rpc('preview_recipients',[confirmed.id,'[]',null,false],['uuid','jsonb','text','boolean']);confirmed=await rpc('finalize_picking',[confirmed.id,'[]',null,p.fingerprint,false],['uuid','jsonb','text','text','boolean']);
 const approval=await rpc('preview_recipients',[draft.id,'[]',null,false],['uuid','jsonb','text','boolean']);
 const unbound=await rpc('create_picking',['26005','31050'],['text','text']),empty=await rpc('create_physical_box',[unbound.id,randomUUID(),'Empty box'],['uuid','uuid','text']);
 let adjustmentPreview;
 for(const phase of ['before','after']){
  if(phase==='after'){await db.exec(fs.readFileSync(migration,'utf8'));await db.exec('update smart_private.physical_management_settings set enforce_unbound=true');adjustmentPreview=await rpc('preview_physical_box_adjustment',[confirmed.id,confirmed.boxes[0].id,empty.id],['uuid','uuid','uuid']);}
  const scenarios={
   box_search:()=>rpc('search_physical_boxes',[],[]),box_get:()=>rpc('get_physical_box',[box.id],['uuid']),
   binding:()=>save(unbound,unbound.boxes.map(v=>({...v,physical_box_id:empty.id}))),
   create:()=>rpc('create_physical_box',[unbound.id,randomUUID(),'New benchmark '+randomUUID().slice(0,8)],['uuid','uuid','text']),
   confirm:()=>phase==='after'?rpc('finalize_picking_v33',[draft.id,draft.revision,'[]',null,approval.fingerprint,false,true],['uuid','bigint','jsonb','text','text','boolean','boolean']):rpc('finalize_picking',[draft.id,'[]',null,approval.fingerprint,false],['uuid','jsonb','text','text','boolean']),
   close:async()=>{const r=await rpc('preview_box_delivery',[box.id,null],['uuid','text']);return rpc('close_physical_box',[box.id,r.fingerprint,null,null],['uuid','text','text','text']);},
   dashboard:()=>rpc('get_picking_dashboard',[],[]),search:()=>rpc('search_picking_documents_v3',[],[]),
   pdf_import_521:()=>rpc('confirm_pdf_import',[pdf.batch,JSON.stringify(pdf.selection)],['uuid','jsonb']),
   supplier_500:()=>rpc('update_picking_supplier_batch',[supplier.id,randomUUID(),supplier.revision,'[]',true,'Benchmark','','replace',true],['uuid','uuid','bigint','jsonb','boolean','text','text','text','boolean']),
   invoice_500:()=>save(draft,draft.boxes,draft.items.map(i=>({...i,invoice_number:'NF001'}))),
   ...(phase==='after'?{
    cancel:()=>rpc('cancel_physical_box',[empty.id,'Caixa criada por engano','',true,randomUUID()],['uuid','text','text','boolean','uuid']),
    adjustment:()=>rpc('adjust_confirmed_physical_box_link',[confirmed.id,confirmed.boxes[0].id,empty.id,adjustmentPreview.fingerprint,'Conferência de regularização',true,randomUUID(),''],['uuid','uuid','uuid','text','text','boolean','uuid','text']),
    create_bind:()=>rpc('create_and_bind_physical_box',[unbound.id,unbound.boxes[0].id,unbound.revision,randomUUID(),'Atomic benchmark',false,'',randomUUID(),true],['uuid','uuid','bigint','uuid','text','boolean','text','uuid','boolean'])}:{}),
  };
  for(const [scenario,run] of Object.entries(scenarios)){const samples=[];for(let i=0;i<12;i++){await db.exec('begin');const start=performance.now();await run();const ms=performance.now()-start;await db.exec('rollback');if(i>=2)samples.push(ms);}const sorted=samples.toSorted((a,b)=>a-b);results.push({phase,scenario,n:samples.length,median_ms:(sorted[4]+sorted[5])/2,p95_empirical_ms:sorted[9],samples_ms:samples});}
 }
 const plans={};for(const [name,sql,args] of [['current_target','select document_id from smart_private.physical_box_current_links where physical_box_id=$1',[box.id]],['current_volume','select physical_box_id from smart_private.physical_box_current_links where document_id=$1 and volume_id=$2',[confirmed.id,confirmed.boxes[0].id]],['history','select snapshot from smart_private.physical_box_link_adjustments where document_id=$1 order by created_at,id',[confirmed.id]]])plans[name]=(await db.query('explain (analyze,buffers,format json) '+sql,args)).rows;
 const output={environment:{engine:(await db.query('select version() v')).rows[0].v,node:process.version,platform:os.platform(),cpu:os.cpus()[0].model,memory_gb:os.totalmem()/1024**3,documents:(await db.query('select count(*) n from public.picking_documents')).rows[0].n},results,plans};fs.writeFileSync('tmp/v33-benchmarks.json',JSON.stringify(output,null,2));console.log(results.map(({phase,scenario,median_ms,p95_empirical_ms})=>({phase,scenario,median_ms,p95_empirical_ms})));
}finally{await db.close();}
