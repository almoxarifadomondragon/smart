import {createManifestPdf} from '../public/manifest-pdf.js';
import {supplierSummary,supplierLabel} from '../public/item-metadata.js';
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {stripTypeScriptTypes} from 'node:module';

const source=stripTypeScriptTypes(fs.readFileSync(new URL('../supabase/functions/send-manifest/index.ts',import.meta.url),'utf8').replace(/^import .*;\r?\n/gm,''));
const id='12345678-1234-1234-1234-123456789abc';
async function run(body,options={}) {
 let handler,config,mail,patch,verified=false;
 const env={SUPABASE_URL:'https://test.invalid',SUPABASE_SERVICE_ROLE_KEY:'test',GMAIL_USER:'sender@gmail.com',GMAIL_APP_PASSWORD:'test password',...options.env};
 const doc={id,owner_id:'user',status:'confirmed',email_status:'pending',number:147,project:'<Projeto>',station:'1',responsible:'Teste',confirmed_at:new Date().toISOString(),items:[],boxes:[],email_recipients:['recipient@example.com','recipient@example.com','recipient@example.com'],...options.doc};
 const transport={verify:async()=>{verified=true;if(options.smtpError)throw options.smtpError;},sendMail:async m=>{mail=m;if(options.smtpError)throw options.smtpError;return {messageId:m.messageId,rejected:options.rejected||[]};},close(){}};
 vm.runInNewContext(source,{createManifestPdf:options.pdfError?async()=>{throw Error('pdf test');}:createManifestPdf,supplierSummary,supplierLabel,Buffer,Deno:{env:{get:k=>env[k]},serve:f=>handler=f},nodemailer:{createTransport:c=>{config=c;return transport;}},Response,fetch:async(url,init)=>{
  if(url.includes('/auth/'))return Response.json({id:'user'});
  if(url.includes('app_members'))return Response.json([{role:options.role||'admin'}]);
  if(url.includes('/rpc/claim_manifest_email'))return Response.json(options.blocked?{blocked:true,message:'Envio em andamento'}:{token:'claim-token',document:doc});
  if(url.includes('/rpc/finish_manifest_email')){const payload=JSON.parse(init.body);patch={email_status:payload.p_state,email_provider_id:payload.p_provider};return new Response(null,{status:options.patchFailure?500:204});}
  return Response.json([doc]);
 }});
 const response=await handler(new Request('https://test.invalid',{method:'POST',headers:options.noAuth?{}:{Authorization:'Bearer test'},body:JSON.stringify(body)}));
 return {status:response.status,data:await response.json(),config,mail,patch,verified};
}
test('Gmail: verificação autenticada usa TLS 465 e não envia mensagem',async()=>{
 const r=await run({action:'verify'});assert.equal(r.status,200);assert.equal(r.verified,true);assert.equal(r.mail,undefined);assert.equal(r.config.port,465);assert.equal(r.config.secure,true);assert.equal(r.config.tls.rejectUnauthorized,true);
});
test('Gmail: diagnóstico exige administrador e credenciais',async()=>{
 assert.equal((await run({action:'verify'},{noAuth:true})).status,401);
 assert.equal((await run({action:'verify'},{role:'operator'})).status,403);
 assert.equal((await run({action:'verify'},{env:{GMAIL_APP_PASSWORD:''}})).status,503);
});
test('Gmail: preserva autorização, confirmação e evita reenvio de sent',async()=>{
 assert.equal((await run({id},{doc:{owner_id:'other'}})).status,403);
 assert.equal((await run({id},{doc:{status:'draft'}})).status,409);
 const r=await run({id},{doc:{email_status:'sent'}});assert.equal(r.status,200);assert.equal(r.mail,undefined);
});
test('Gmail: remetente autenticado, destinatários do banco e status após aceite',async()=>{
 const r=await run({id,to:['attacker@example.com']});assert.equal(r.status,200);assert.equal(r.mail.from.address,'sender@gmail.com');assert.deepEqual(Array.from(r.mail.to),['recipient@example.com']);assert.equal(r.patch.email_status,'sent');assert.ok(r.mail.html.includes('&lt;Projeto&gt;'));
});
test('Gmail: falhas não registram sucesso nem expõem resposta secreta',async()=>{
 const r=await run({id},{smtpError:{code:'EAUTH',message:'secret'}});assert.equal(r.status,502);assert.equal(r.patch.email_status,'failed');assert.ok(!r.data.message.includes('secret'));
 const uncertain=await run({id},{patchFailure:true});assert.equal(uncertain.status,502);assert.match(uncertain.data.message,/Confira Enviados/);
});
test('Gmail: gestor e vários adicionais vêm da cópia do servidor, com deduplicação',async()=>{
 const r=await run({id,to:['intruso@example.com']},{doc:{email_recipients:['pcp@example.com','gestor@example.com','adicional@example.com','outro@example.com']}});
 assert.equal(r.status,200);assert.deepEqual(Array.from(r.mail.to),['pcp@example.com','gestor@example.com','adicional@example.com','outro@example.com']);
});

test('Gmail: múltiplos fixos e até 91 destinatários congelados; rejeita excesso e ignora lista do cliente',async()=>{
 const emails=Array.from({length:91},(_,i)=>`r${i}@example.com`);
 const r=await run({id,to:['intruso@example.com']},{doc:{email_recipients:emails}});assert.equal(r.status,200);assert.deepEqual(Array.from(r.mail.to),emails);assert.equal(r.patch.email_status,'sent');
 const tooMany=await run({id},{doc:{email_recipients:Array.from({length:122},(_,i)=>'overflow'+i+'@example.com')}});assert.equal(tooMany.status,409);assert.equal(tooMany.mail,undefined);
 const six=['p1@example.com','p2@example.com','a1@example.com','a2@example.com','gestor@example.com','extra@example.com'];assert.deepEqual(Array.from((await run({id},{doc:{email_recipients:six}})).mail.to),six);
});
test('Gmail: trava impede segunda chamada e falha parcial ou timeout exige reconciliação',async()=>{
 const blocked=await run({id},{blocked:true});assert.equal(blocked.status,409);assert.equal(blocked.mail,undefined);
 const partial=await run({id},{rejected:['a@example.com']});assert.equal(partial.status,502);assert.equal(partial.patch.email_status,'uncertain');
 const uncertain=await run({id},{smtpError:{code:'ETIMEDOUT'}});assert.equal(uncertain.status,502);assert.equal(uncertain.patch.email_status,'uncertain');
});

test('Gmail: Nota Fiscal por item preserva zeros, escapa texto e aceita documentos antigos',async()=>{
 const boxes=[{id:'volume',name:'Caixa 01'}];
 const item={code:'BMA0013539',project:'P',station:'E',qty:1,box:'volume',scanned_at:'2026-11-09T12:00:00Z',operator:'Operador'};
 const r=await run({id},{doc:{boxes,items:[{...item,invoice_number:'00019/A'},{...item,invoice_number:'<NF>'},item]}});
 assert.equal(r.status,200);
 assert.match(r.mail.html,/<th>Nota Fiscal<\/th>/);
 assert.match(r.mail.html,/<td>00019\/A<\/td>/);
 assert.match(r.mail.html,/<td>&lt;NF&gt;<\/td>/);
 assert.match(r.mail.html,/<td>—<\/td>/);
});

test('Gmail: Leitor não envia nem recebe aceite de um envio anterior',async()=>{
 for(const email_status of ['pending','sent']){
  const attempt=await run({id},{role:'reader',doc:{email_status}});
  assert.equal(attempt.status,403);
  assert.equal(attempt.mail,undefined);
 }
});

test('Gmail: Elétrica usa CC congelado, remove duplicação em To e ignora destinatários do cliente',async()=>{
 const to=['pcp@example.com','alm@example.com','gestor@example.com','extra@example.com'],cc=['electric@example.com','pcp@example.com'];
 const snapshot={material_eletrico:true,to,cc,electrical:['electric@example.com','pcp@example.com']};
 const r=await run({id,material_eletrico:false,cc:['intruso@example.com']},{doc:{material_eletrico:true,email_recipients:[...to,'electric@example.com'],recipient_snapshot:snapshot}});
 assert.equal(r.status,200);assert.deepEqual(Array.from(r.mail.to),to);assert.deepEqual(Array.from(r.mail.cc),['electric@example.com']);
 const no=await run({id,material_eletrico:true,cc:['intruso@example.com']},{doc:{material_eletrico:false,email_recipients:to}});assert.equal(no.status,200);assert.equal(no.mail.cc,undefined);
 const maxTo=Array.from({length:91},(_,i)=>'normal'+i+'@example.com'),maxCC=Array.from({length:30},(_,i)=>'electric'+i+'@example.com');
 const max=await run({id},{doc:{material_eletrico:true,email_recipients:[...maxTo,...maxCC],recipient_snapshot:{material_eletrico:true,to:maxTo,cc:maxCC,electrical:maxCC}}});assert.equal(max.status,200);assert.equal(max.mail.cc.length,30);
});
test('Gmail: snapshot elétrico inconsistente bloqueia SMTP e registra falha recuperável',async()=>{
 for(const snapshot of [null,{material_eletrico:true,to:['recipient@example.com'],cc:['intruso@example.com'],electrical:['other@example.com']}]){
 const r=await run({id},{doc:{material_eletrico:true,recipient_snapshot:snapshot}});assert.equal(r.status,409);assert.equal(r.mail,undefined);assert.equal(r.patch.email_status,'failed');
 }
});

test('Gmail V3: fornecedores e PDF anexado usam o documento congelado; falha PDF impede SMTP',async()=>{
 const item={code:'BPZ0043229',qty:2,box:'b',supplier_name:'Empresa <A>',manufacturer_reference:'BP26005-31100-007',source_order:'VH21353',source_line:'1',operator:'Operador',scanned_at:'2026-11-30T12:00:00Z'};
 const r=await run({id},{doc:{items:[item,{...item,code:'BMA0000705',supplier_name:'Empresa B',manufacturer_reference:'MGN12-CZ-FC'}],boxes:[{id:'b',name:'Caixa 01'}]}});
 assert.equal(r.status,200);assert.match(r.mail.html,/Fornecedores: Diversos/);assert.match(r.mail.html,/Empresa &lt;A&gt;/);assert.match(r.mail.html,/BP26005-31100-007/);assert.equal(r.mail.attachments.length,1);assert.equal(r.mail.attachments[0].content.subarray(0,5).toString(),'%PDF-');
 const failure=await run({id},{pdfError:true});assert.equal(failure.status,502);assert.equal(failure.mail,undefined);assert.equal(failure.patch.email_status,'failed');
});
