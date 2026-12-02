// Optional isolated native PostgreSQL harness. See V31_DELIVERY.md for pinned setup.
import child from 'node:child_process';import {syncBuiltinESMExports,createRequire} from 'node:module';
import {randomUUID} from 'node:crypto';import path from 'node:path';import assert from 'node:assert/strict';import {writeFileSync,readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {fixture,staged,operator} from './performance-fixture.mjs';
const require=createRequire(new URL('../tmp/v31-postgres/package.json',import.meta.url));
const spawn=child.spawn;child.spawn=(cmd,args,options)=>spawn(cmd,args,{...options,windowsHide:true});syncBuiltinESMExports();
const {default:EmbeddedPostgres}=await import(pathToFileURL(require.resolve('embedded-postgres')).href);
const cluster=new EmbeddedPostgres({databaseDir:path.resolve('tmp/v32-native-'+randomUUID()),port:54389,user:'postgres',password:randomUUID(),persistent:true,initdbFlags:['--encoding=UTF8','--locale=C'],postgresFlags:['-h','127.0.0.1'],onLog:()=>{},onError:()=>{}});
const clients=[],results=[];
try{
 await cluster.initialise();await cluster.start();
 const connect=async()=>{const c=cluster.getPgClient('postgres','127.0.0.1');await c.connect();await c.query("set statement_timeout='15s'");await c.query("select set_config('request.jwt.claim.sub',$1,false)",[operator]);clients.push(c);return c;};
 const admin=await connect(),a=await connect(),b=await connect();
 const db={exec:s=>admin.query(s),query:(s,p)=>admin.query(s,p)};const {rpc}=await fixture({database:db,through:'20261202180635'});writeFileSync('tmp/v32-native-guard-before.sql',(await db.query("select pg_get_functiondef('smart_private.guard_pdf_document()'::regprocedure) d")).rows[0].d);await db.exec(readFileSync('supabase/migrations/20261202180635_safe_picking_cancellation_v32.sql','utf8'));

 const reason='Abandono autorizado e materiais conferidos';
 const cancelSql='select public.cancel_picking($1,$2,$3,$4,$5) value';
 const args=d=>[d.id,d.revision,reason,randomUUID(),true];
 const fresh=async()=>rpc('create_picking',['26005','31050'],['text','text']);
 const get=async id=>(await admin.query('select * from public.picking_documents where id=$1',[id])).rows[0];
 await admin.query("insert into public.notification_recipients(role,email) values('PCP','p@example.invalid'),('Almoxarifado','a@example.invalid')");
 await admin.query("insert into public.project_managers(project_code,email,active,created_by,updated_by) values('26005','g@example.invalid',true,auth.uid(),auth.uid())");
 // Keep a real item for confirmation and supplier races, outside timed operations.
 let itemSequence=0;const withItem=async()=>{let d=await fresh();const i={id:randomUUID(),code:'BMA'+String(9000000+(++itemSequence)),project:d.project,station:d.station,qty:1,box:d.boxes[0].id,source:'QR'};return rpc('save_picking_versioned',[d.id,d.project,d.station,JSON.stringify(d.boxes),JSON.stringify([i]),d.revision],['uuid','text','text','jsonb','jsonb','bigint']);};
 const pair=async(name,d,left,right,expectOne=true)=>{const r=await Promise.allSettled([left(a,d),right(b,d)]);assert.ok(!r.some(x=>x.status==='rejected'&&x.reason.code==='40P01'),'deadlock '+name);if(expectOne)assert.equal(r.filter(x=>x.status==='fulfilled').length,1,name);const current=await get(d.id);assert.ok(['draft','confirmed','cancelled'].includes(current.status));if(current.status==='cancelled')assert.deepEqual(current.items,d.items);results.push({scenario:name,result:'passed',outcomes:r.map(x=>x.status==='fulfilled'?'success':x.reason.code)});};
 const c=(client,d)=>client.query(cancelSql,args(d));
 {const d=await fresh(),intent=args(d);const r=await Promise.all([a.query(cancelSql,intent),b.query(cancelSql,intent)]);assert.deepEqual(r[0].rows,r[1].rows);results.push({scenario:'same_intent_two_tabs_one_audit',result:'passed'});}
 await pair('different_intents_same_document',await fresh(),c,c);
 const d=await fresh();await a.query('begin');await a.query('select pg_advisory_xact_lock(20261123)');const t=performance.now();await c(b,d);results.push({scenario:'manual_independent_of_documentary_lock',ms:performance.now()-t,result:'passed'});await a.query('rollback');
 await pair('cancel_vs_supplier',await withItem(),c,(client,d)=>client.query('select public.update_picking_supplier_batch($1,$2,$3,$4::jsonb,$5,$6,$7,$8,$9)',[d.id,randomUUID(),d.revision,'[]',true,'Updated','','replace',true]));
 for(const mode of ['QR','NF']){const doc=await withItem();const item=mode==='QR'?{...doc.items[0],id:randomUUID(),code:'BMA9999992'}:null;await pair('cancel_vs_'+mode,doc,c,(client,d)=>client.query('select public.save_picking_versioned($1,$2,$3,$4::jsonb,$5::jsonb,$6)',[d.id,d.project,d.station,JSON.stringify(d.boxes),JSON.stringify(mode==='QR'?[...d.items,item]:d.items.map(i=>({...i,invoice_number:'NF123'}))),d.revision]));}
 {const doc=await withItem(),preview=await rpc('preview_recipients',[doc.id,'[]',null,false],['uuid','jsonb','text','boolean']);await pair('cancel_vs_confirmation',doc,c,(client,d)=>client.query('select public.finalize_picking($1,$2::jsonb,$3,$4,$5)',[d.id,'[]',null,preview.fingerprint,false]));}
 {const doc=await fresh(),box=await rpc('create_physical_box',[doc.id,randomUUID(),'Concurrent'],['uuid','uuid','text']);await pair('cancel_vs_physical_binding',doc,c,(client,d)=>client.query('select public.save_picking_versioned($1,$2,$3,$4::jsonb,$5::jsonb,$6)',[d.id,d.project,d.station,JSON.stringify(d.boxes.map(b=>({...b,physical_box_id:box.id}))),'[]',d.revision]));}
 {const doc=await fresh();const r=await Promise.allSettled([c(a,doc),b.query('select public.create_physical_box($1,$2,$3)',[doc.id,randomUUID(),'Cadastro concorrente'])]);assert.ok(r.some(x=>x.status==='fulfilled'));assert.equal((await get(doc.id)).status,'cancelled');results.push({scenario:'cancel_vs_physical_creation',result:'passed'});}
 {const doc=await fresh(),box=await rpc('create_physical_box',[doc.id,randomUUID(),'Fechamento concorrente'],['uuid','uuid','text']);const linked=await rpc('save_picking_versioned',[doc.id,doc.project,doc.station,JSON.stringify(doc.boxes.map(v=>({...v,physical_box_id:box.id}))),'[]',doc.revision],['uuid','text','text','jsonb','jsonb','bigint']);const r=await Promise.allSettled([c(a,linked),b.query('select public.close_physical_box($1,$2,$3,$4,$5::jsonb)',[box.id,'invalid',null,null,JSON.stringify({send_to_electrical:false,send_to_sat:false,sat_code:'',sat_emails:[]})])]);assert.ok(r.every(x=>x.status==='rejected'&&x.reason.code!=='40P01'));assert.equal((await get(doc.id)).status,'draft');results.push({scenario:'cancel_vs_physical_close_both_safely_blocked',result:'passed'});}
 const batch=await staged(db,rpc,16,2,'VH98001'),pdf=await rpc('confirm_pdf_import',[batch.batch,JSON.stringify(batch.selection)],['uuid','jsonb']);await Promise.all([c(a,await get(pdf[0].id)),c(b,await get(pdf[1].id))]);results.push({scenario:'two_pdf_cancellations',result:'passed'});
 const re=await staged(db,rpc,16,2,'VH98001');const cancelBatch=await staged(db,rpc,4,1,'VH98002'),target=await rpc('confirm_pdf_import',[cancelBatch.batch,JSON.stringify(cancelBatch.selection)],['uuid','jsonb']);await Promise.all([c(a,await get(target[0].id)),b.query('select public.confirm_pdf_import($1,$2::jsonb)',[re.batch,JSON.stringify(re.selection)])]);results.push({scenario:'pdf_cancel_vs_import',result:'passed'});
 writeFileSync('tmp/v32-concurrency.json',JSON.stringify(results,null,2));console.log(JSON.stringify(results,null,2));
}finally{for(const client of clients)await client.end().catch(()=>{});await cluster.stop();}
