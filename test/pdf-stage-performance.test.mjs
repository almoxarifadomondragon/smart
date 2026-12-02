import test from 'node:test';import assert from 'node:assert/strict';import vm from 'node:vm';import fs from 'node:fs';import {stripTypeScriptTypes} from 'node:module';
const source=stripTypeScriptTypes(fs.readFileSync(new URL('../supabase/functions/import-pdf-order/index.ts',import.meta.url),'utf8').replace(/^import .*\r?\n/gm,'').replace(/^Object.assign\(globalThis,\{pdfjsWorker:.*\r?\n/gm,''));
async function invoke({cached=false,role='operator'}={}){
 let handler,parsed=0,uploaded=0,staged=0;const events=[];
 const file=new File(['%PDF-1.7\nfixture'],'test.pdf'),hash=[...new Uint8Array(await crypto.subtle.digest('SHA-256',await file.arrayBuffer()))].map(x=>x.toString(16).padStart(2,'0')).join('');
 const client={auth:{getUser:async()=>({data:{user:{id:'fa000000-0000-4000-8000-000000000001'}}})},from:()=>({select:()=>({eq:()=>({single:async()=>({data:{role,active:true}})})})}),rpc:async()=>({data:null})};
 const service={rpc:async name=>{if(name==='lookup_staged_pdf_order')return {data:cached?{id:'stored',hash,rows:1,pages:1,cached:true}:null};staged++;return {data:'stored'};},storage:{from:()=>({upload:async()=>{uploaded++;return {};}})}};
 vm.runInNewContext(source,{Deno:{env:{get:k=>k==='SUPABASE_SERVICE_ROLE_KEY'?'service':'public'},serve:fn=>handler=fn},createClient:(_,key)=>key==='service'?service:client,readOrderPdf:async()=>{parsed++;return {hash,rows:[{}],pages:1};},PDF_LIMITS:{bytes:20*1024*1024},performance,crypto,Response,File,Blob,Uint8Array,console:{info:x=>events.push(JSON.parse(x))}});
 const form=new FormData();form.set('file',file);form.set('batch','fa000000-0000-4000-8000-000000000002');const response=await handler(new Request('https://test.invalid',{method:'POST',headers:{Authorization:'Bearer synthetic'},body:form}));return {response,parsed,uploaded,staged,events};
}
test('V3.1 Edge: extrai uma vez e registra tempos sem dados sensíveis',async()=>{const r=await invoke();assert.equal(r.response.status,200);assert.equal(r.parsed,1);assert.equal(r.uploaded,1);assert.equal(r.staged,1);assert.equal(r.events[0].operation,'pdf.stage');assert.ok(!JSON.stringify(r.events).includes('Bearer'));});
test('V3.1 Edge: hash já validado recupera staging sem nova extração ou upload',async()=>{const r=await invoke({cached:true});assert.equal(r.response.status,200);assert.equal(r.parsed,0);assert.equal(r.uploaded,0);assert.equal(r.staged,0);});
test('V3.1 Edge: Leitor continua bloqueado antes da extração',async()=>{const r=await invoke({role:'reader'});assert.equal(r.response.status,403);assert.equal(r.parsed,0);});
