// Optional isolated native PostgreSQL harness. See V31_DELIVERY.md for pinned setup.
import child from 'node:child_process';import {syncBuiltinESMExports,createRequire} from 'node:module';
import {randomUUID} from 'node:crypto';import path from 'node:path';import assert from 'node:assert/strict';import {writeFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {fixture,staged,operator} from './performance-fixture.mjs';
const require=createRequire(new URL('../tmp/v31-postgres/package.json',import.meta.url));
const spawn=child.spawn;child.spawn=(cmd,args,options)=>spawn(cmd,args,{...options,windowsHide:true});syncBuiltinESMExports();
const {default:EmbeddedPostgres}=await import(pathToFileURL(require.resolve('embedded-postgres')).href);
const cluster=new EmbeddedPostgres({databaseDir:path.resolve('tmp/v31-native-'+randomUUID()),port:54389,user:'postgres',password:randomUUID(),persistent:true,postgresFlags:['-h','127.0.0.1'],onLog:()=>{},onError:()=>{}});
const clients=[],results=[];
try{
 await cluster.initialise();await cluster.start();
 const connect=async()=>{const c=cluster.getPgClient('postgres','127.0.0.1');await c.connect();await c.query("set statement_timeout='15s'");await c.query("select set_config('request.jwt.claim.sub',$1,false)",[operator]);clients.push(c);return c;};
 const admin=await connect(),a=await connect(),b=await connect();
 const db={exec:s=>admin.query(s),query:(s,p)=>admin.query(s,p)};const {rpc}=await fixture({database:db});
 const initial=await staged(db,rpc,20,2);const docs=await rpc('confirm_pdf_import',[initial.batch,JSON.stringify(initial.selection)],['uuid','jsonb']);
 await rpc('start_pdf_picking',[docs[0].id],['uuid']);
 const second=randomUUID();await admin.query('insert into auth.users values($1,$2)',[second,'second@example.invalid']);await admin.query("insert into public.app_members(user_id,full_name,role) values($1,'Segundo operador','operator')",[second]);
 await admin.query('update public.picking_documents set owner_id=$2 where id=$1',[docs[1].id,second]);await b.query("select set_config('request.jwt.claim.sub',$1,false)",[second]);await b.query('select public.start_pdf_picking($1)',[docs[1].id]);
 const batchSql='select public.update_picking_supplier_batch($1,$2,$3,$4::jsonb,$5,$6,$7,$8,$9) value';
 const args=(id,revision=0)=>[id,randomUUID(),revision,'[]',true,'Fornecedor novo','','replace',true];
 await a.query('begin');await a.query('select pg_advisory_xact_lock(20261123)');await a.query('select id from public.picking_documents where id=$1 for update',[docs[0].id]);
 const start=performance.now();const independent=await b.query(batchSql,args(docs[1].id));assert.equal(independent.rows[0].value.changed,10);results.push({scenario:'supplier_independent_while_global_and_other_document_locked',ms:performance.now()-start,result:'passed'});
 const pending=await staged(db,rpc,5,1,'VH90002');
 await b.query("select set_config('request.jwt.claim.sub',$1,false)",[operator]);
 const importing=b.query('select public.confirm_pdf_import($1,$2::jsonb)',[pending.batch,JSON.stringify(pending.selection)]).then(()=>({ok:true}),error=>({error}));
 // b belongs to second operator, so authenticate this independent import explicitly.
 await new Promise(r=>setTimeout(r,80));const waits=await admin.query("select count(*)::int n from pg_stat_activity where wait_event='advisory'");assert.ok(waits.rows[0].n>=1);await a.query('rollback');const imported=await importing;
 // Ownership may reject after the serialized lock; no balance mutation can escape authorization.
 assert.equal(imported.ok,true);results.push({scenario:'documentary_import_serialized_while_supplier_independent',result:'passed'});
 await b.query("select set_config('request.jwt.claim.sub',$1,false)",[operator]);
 const common=[docs[0].id,randomUUID(),0,'[]',true,'Um','','replace',true];
 const concurrent=await Promise.allSettled([a.query(batchSql,common),b.query(batchSql,[...common.slice(0,1),randomUUID(),...common.slice(2)])]);
 assert.equal(concurrent.filter(r=>r.status==='fulfilled').length,1);assert.equal(concurrent.find(r=>r.status==='rejected').reason.code,'P4093');results.push({scenario:'two_tabs_same_revision',result:'passed'});
 const one=await staged(db,rpc,10,1,'VH90003'),two=await staged(db,rpc,10,1,'VH90003');
 const overlapping=await Promise.allSettled([a.query('select public.confirm_pdf_import($1,$2::jsonb)',[one.batch,JSON.stringify(one.selection)]),b.query('select public.confirm_pdf_import($1,$2::jsonb)',[two.batch,JSON.stringify(two.selection)])]);
 assert.equal(overlapping.filter(r=>r.status==='fulfilled').length,1);assert.match(overlapping.find(r=>r.status==='rejected').reason.message,/saldo importável/);results.push({scenario:'two_imports_same_documentary_lines',result:'passed'});
 const distinctOne=await staged(db,rpc,10,1,'VH90005'),distinctTwo=await staged(db,rpc,10,1,'VH90006');
 const distinct=await Promise.all([a.query('select public.confirm_pdf_import($1,$2::jsonb)',[distinctOne.batch,JSON.stringify(distinctOne.selection)]),b.query('select public.confirm_pdf_import($1,$2::jsonb)',[distinctTwo.batch,JSON.stringify(distinctTwo.selection)])]);assert.equal(distinct.length,2);results.push({scenario:'two_independent_imports',result:'passed'});
 const current=(await admin.query('select * from public.picking_documents where id=$1',[docs[0].id])).rows[0];
 const currentSecond=(await admin.query('select * from public.picking_documents where id=$1',[docs[1].id])).rows[0];
 const scanned={id:randomUUID(),code:'BMA9999998',project:current.project,station:current.station,qty:1,box:current.boxes[0].id,source:'Manual'};
 await b.query("select set_config('request.jwt.claim.sub',$1,false)",[second]);
 const simultaneous=await Promise.all([a.query('select public.save_picking_versioned($1,$2,$3,$4::jsonb,$5::jsonb,$6)',[current.id,current.project,current.station,JSON.stringify(current.boxes),JSON.stringify([...current.items,scanned]),current.revision]),b.query(batchSql,args(currentSecond.id,currentSecond.revision))]);assert.equal(simultaneous.length,2);results.push({scenario:'scanning_and_supplier_independent_documents',result:'passed'});
 writeFileSync('tmp/v31-concurrency.json',JSON.stringify(results,null,2));console.log(JSON.stringify(results));
 // Match the authenticated role's current production limit without increasing it.
 await admin.query("set statement_timeout='8s'");
 const large=await staged(db,rpc,5000,8,'VH90004'),largeStart=performance.now();const largeResult=await rpc('confirm_pdf_import',[large.batch,JSON.stringify(large.selection)],['uuid','jsonb']);assert.equal(largeResult.length,8);assert.equal(largeResult.reduce((n,d)=>n+d.items,0),5000);results.push({scenario:'functional_limit_5000_lines',n:1,ms:performance.now()-largeStart,groups:8,result:'passed'});
 console.log(JSON.stringify(results,null,2));writeFileSync('tmp/v31-concurrency.json',JSON.stringify(results,null,2));
}finally{for(const c of clients)await c.end().catch(()=>{});await cluster.stop();}
