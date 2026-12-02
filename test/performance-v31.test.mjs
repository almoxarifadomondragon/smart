import test from 'node:test';import assert from 'node:assert/strict';import {randomUUID} from 'node:crypto';
import {fixture,staged,operator} from '../scripts/performance-fixture.mjs';import {boundedQueue,durableWrite} from '../public/operation-state.js';
import {inspectPdfUpload} from '../public/pdf-upload.js';import fs from 'node:fs';import vm from 'node:vm';
test('V3.1 fila limitada a dois, preserva sucessos e não cancela outros arquivos',async()=>{
 let running=0,max=0;const results=await boundedQueue([1,2,3,4],async n=>{running++;max=Math.max(max,running);await new Promise(r=>setTimeout(r,3));running--;if(n===2)throw Error('PDF inválido');return n;},2);assert.equal(max,2);assert.equal(results.filter(r=>r.status==='fulfilled').length,3);
});
test('V3.1 valida assinatura e hash sem extrair PDF no navegador',async()=>{
 const f=new File(['%PDF-1.7\nexemplo'],'pedido.pdf');const r=await inspectPdfUpload(f);assert.match(r.hash,/^[a-f0-9]{64}$/);await assert.rejects(inspectPdfUpload(new File(['inválido'],'pedido.pdf')),/assinatura/);
 assert.ok(!fs.readFileSync(new URL('../public/pdf-import-view.js',import.meta.url),'utf8').includes('readOrderPdf'));
});
test('V3.1 timeout de escrita consulta resultado sem repetir, conflito não reenvia',async()=>{
 let writes=0;const states=[];const error=Object.assign(Error('Rede'),{uncertain:true});
 const done=await durableWrite({send:async()=>{writes++;throw error;},lookup:async()=>({state:'completed',changed:10}),onState:s=>states.push(s)});assert.equal(done.changed,10);assert.equal(writes,1);assert.ok(states.includes('Confirmando resultado'));
 await assert.rejects(durableWrite({send:async()=>{throw error;},lookup:async()=>({state:'unknown'})}),e=>e.uncertain);
 await assert.rejects(durableWrite({send:async()=>{throw Object.assign(Error('Conflito'),{code:'P4093'});},lookup:()=>{throw Error('Não consultar');}}),/Conflito/);
 await assert.rejects(durableWrite({send:async()=>{throw Object.assign(Error('Sessão expirada'),{beforeWrite:true});},lookup:()=>{throw Error('Não consultar');}}),/Sessão expirada/);
});
test('V3.1 API limita também leitura do corpo e marca resultado incerto',async()=>{
 const source=fs.readFileSync(new URL('../public/api.js',import.meta.url),'utf8').replace(/^export /gm,'');
 const ctx={AbortController,setTimeout:(fn)=>setTimeout(fn,5),clearTimeout,Date,encodeURIComponent,Response,fetch:async()=>new Promise(()=>{})};
 vm.runInNewContext(source,ctx);await assert.rejects(vm.runInNewContext("updatePickingSupplierBatch({})",ctx),e=>e.code==='CLIENT_TIMEOUT'&&e.uncertain===true);
 const bodyCtx={...ctx,fetch:async()=>({json:()=>new Promise(()=>{}),ok:true})};vm.runInNewContext(source,bodyCtx);await assert.rejects(vm.runInNewContext("getDocument('x')",bodyCtx),e=>e.code==='CLIENT_TIMEOUT'&&!e.uncertain);
});
test('V3.1 fornecedor mínimo: idempotência, dados protegidos, auditoria, revisão e autorizações',async()=>{
 const {db,rpc}=await fixture();
 try{
  const stagedBatch=await staged(db,rpc,100,1);const result=await rpc('confirm_pdf_import',[stagedBatch.batch,JSON.stringify(stagedBatch.selection)],['uuid','jsonb']);let doc=await rpc('start_pdf_picking',[result[0].id],['uuid']);
  const before=structuredClone(doc),op=randomUUID(),types=['uuid','uuid','bigint','jsonb','boolean','text','text','text','boolean'];
  const args=[doc.id,op,doc.revision,'[]',true,'Novo fornecedor','','replace',true];
  const saved=await rpc('update_picking_supplier_batch',args,types);assert.equal(saved.changed,100);assert.deepEqual(await rpc('update_picking_supplier_batch',args,types),saved);
  doc=(await db.query('select * from public.picking_documents where id=$1',[doc.id])).rows[0];
  const withoutSupplier=i=>{const {supplier_name,supplier_code,...rest}=i;return rest;};assert.deepEqual(doc.items.map(withoutSupplier),before.items.map(withoutSupplier));assert.deepEqual(doc.boxes,before.boxes);assert.equal(doc.revision,before.revision+1);
  assert.equal((await rpc('get_picking_supplier_operation',[doc.id,op],['uuid','uuid'])).changed,100);
  const audit=(await db.query("select details from smart_private.audit_log where action='picking.supplier_batch'")).rows;assert.equal(audit.length,1);assert.equal(audit[0].details.changes.length,100);
  await assert.rejects(rpc('update_picking_supplier_batch',[...args.slice(0,5),'Diferente',...args.slice(6)],types),/outros parâmetros/);
  const newArgs=[doc.id,randomUUID(),doc.revision,'[]',true,'Outro','','replace',false];await assert.rejects(rpc('update_picking_supplier_batch',newArgs,types),/explicitamente/);
  await assert.rejects(rpc('update_picking_supplier_batch',[doc.id,randomUUID(),before.revision,'[]',true,'Outro','','replace',true],types),/outra aba/);
  await assert.rejects(rpc('update_picking_supplier_batch',[doc.id,randomUUID(),doc.revision,JSON.stringify([randomUUID()]),false,'Outro','','replace',true],types),/inexistentes/);
  const empty=await rpc('update_picking_supplier_batch',[doc.id,randomUUID(),doc.revision,'[]',true,'Sem sobrescrever','','empty',false],types);assert.equal(empty.changed,0);
  const selected=[doc.items[0].id];const subset=await rpc('update_picking_supplier_batch',[doc.id,randomUUID(),doc.revision,JSON.stringify(selected),false,'Selecionado','','replace',true],types);assert.equal(subset.changed,1);
  const other=randomUUID();await db.query('insert into auth.users values($1,$2)',[other,'other@example.invalid']);await db.query("insert into public.app_members(user_id,full_name,role) values($1,'Outro','operator')",[other]);
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[other]);await assert.rejects(rpc('update_picking_supplier_batch',args,types),/outro usuário/);
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[operator]);await db.exec("update public.app_members set role='reader'");await assert.rejects(rpc('update_picking_supplier_batch',args,types),/operadores/);
  await db.exec("update public.app_members set role='operator';set role authenticated");await assert.rejects(db.query('select * from smart_private.supplier_operations'),/permission denied/);await db.exec('reset role');
  await db.query("select set_config('smart.supplier_operation',$1,false)",[op]);await assert.rejects(db.query("update public.picking_documents set items=jsonb_set(items,'{0,qty}','999') where id=$1",[doc.id]),/reservados|imutável/);
 }finally{await db.close();}
});
