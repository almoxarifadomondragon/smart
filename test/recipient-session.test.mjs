import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const root=new URL('../public/',import.meta.url);
const source=name=>fs.readFileSync(new URL(name,root),'utf8');
const spec=(file,name)=>{const match=source(file).match(new RegExp("from ['\"](\\./"+name+"\\.js[^'\"]*)['\"]"));assert.ok(match,`${file}: ${name}`);return new URL(match[1],new URL(file,root));};
test('destinatários compartilham a sessão do login e enviam o JWT na conferência',async()=>{
 const loginApi=spec('app.js','api');const administration=spec('app.js','administration');
 const recipientApi=spec('administration.js','api');assert.equal(recipientApi.href,loginApi.href,'URLs distintas criam sessões independentes');
 const api=await import(loginApi.href);const admin=await import(administration.href);
 const oldFetch=globalThis.fetch,oldDocument=globalThis.document,calls=[];
 const controls=new Map();const control=s=>{if(!controls.has(s))controls.set(s,{checked:false});return controls.get(s);};
 const panel={isConnected:true,querySelector:control,querySelectorAll:()=>[]};const confirm={disabled:false,closest:()=>({before(){}})};
 globalThis.document={createElement:()=>panel,querySelector:s=>s==='[data-action="confirm"]'?confirm:null};
 globalThis.fetch=async(url,options)=>{calls.push({url,options});return Response.json({fingerprint:'approved',emails:['pcp@example.invalid'],material_eletrico:false});};
 try{
  api.setSession({access_token:'test-session-only',expires_at:Math.floor(Date.now()/1000)+3600});
  await admin.reviewRecipients({id:'session-test',project:'25022'},{demo:false,admin:false,recipients:[],managers:[]});
  assert.equal(calls.length,1);assert.ok(calls[0].url.endsWith('/rpc/preview_recipients'));
  assert.equal(calls[0].options.headers.Authorization,'Bearer test-session-only');assert.equal(confirm.disabled,false);
  assert.equal(admin.recipientApproval({id:'session-test'}).fingerprint,'approved');
 }finally{api.setSession(null);globalThis.fetch=oldFetch;globalThis.document=oldDocument;}
});
test('todos os consumidores de API usam a mesma identidade de módulo',()=>{
 const urls=[];for(const file of fs.readdirSync(root).filter(f=>f.endsWith('.js'))){for(const m of source(file).matchAll(/from ['"](\.\/api\.js[^'"]*)['"]/g))urls.push(new URL(m[1],new URL(file,root)).href);}
 assert.ok(urls.length>=2);assert.equal(new Set(urls).size,1);
 const entry=source('index.html').match(/src="\.\/app\.js\?v=([^"]+)"/);assert.ok(entry);assert.equal(entry[1],'3.1.20261202.1');
});
