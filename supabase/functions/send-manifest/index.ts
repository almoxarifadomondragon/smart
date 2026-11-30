import {Buffer} from 'node:buffer';
import {createManifestPdf} from '../../../public/manifest-pdf.js';
import {supplierSummary,supplierLabel} from '../../../public/item-metadata.js';
import nodemailer from 'npm:nodemailer@10.0.14';
// The handler validates every JWT with Supabase Auth and enforces document RLS.
const url = Deno.env.get('SUPABASE_URL')!;
const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const cors = {'Access-Control-Allow-Origin':Deno.env.get('APP_ORIGIN') || 'https://almoxarifadomondragon.github.io','Access-Control-Allow-Headers':'authorization, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS'};
const escapeHtml = (v: unknown) => String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]!));
const result = (data: unknown,status=200) => Response.json(data,{status,headers:cors});
function gmailTransport() {
 const user=(Deno.env.get('GMAIL_USER')||'').trim();
 const pass=(Deno.env.get('GMAIL_APP_PASSWORD')||'').replace(/\s/g,'');
 if(!/^[A-Z0-9._%+-]+@gmail\.com$/i.test(user)||!pass) return null;
 return {user, transport:nodemailer.createTransport({
  host:'smtp.gmail.com',port:465,secure:true,
  auth:{user,pass},tls:{minVersion:'TLSv1.2',rejectUnauthorized:true},
  connectionTimeout:15000,greetingTimeout:15000,socketTimeout:30000,
  logger:false,debug:false,disableFileAccess:true,disableUrlAccess:true
 })};
}
function gmailError(error: any) {
 if(error?.code==='EAUTH')return 'Gmail recusou a autenticação. Confira GMAIL_USER e a senha de aplicativo em GMAIL_APP_PASSWORD.';
 if(['ETIMEDOUT','ESOCKET','ECONNECTION','EDNS'].includes(error?.code))return 'Não foi possível concluir a conexão segura com smtp.gmail.com:465. Se ocorreu durante o envio, confira Enviados no Gmail antes de tentar novamente.';
 return 'Gmail não confirmou o envio. Confira Enviados no Gmail antes de tentar novamente.';
}
// Routing comes exclusively from the snapshot locked by claim_manifest_email.
function manifestRouting(doc: any) {
 const clean=(values: unknown): string[]=>{
  if(!Array.isArray(values)||values.some(v=>typeof v!=='string'))throw Error('Invalid snapshot');
  const list=[...new Set(values.map(v=>v.trim().toLowerCase()))];
  if(list.some(e=>e.length>254||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e)))throw Error('Invalid address');
  return list;
 };
 const all=clean(doc.email_recipients),snapshot=doc.recipient_snapshot;
 if(!all.length||all.length>121)throw Error('Invalid recipients');
 if(!doc.material_eletrico){if(snapshot?.cc?.length)throw Error('Unexpected CC');return {to:all,cc:[]};}
 if(snapshot?.material_eletrico!==true)throw Error('Missing classification');
 const to=clean(snapshot.to),cc=clean(snapshot.cc).filter(e=>!to.includes(e)),electrical=clean(snapshot.electrical);
 const union=[...new Set([...to,...cc])];
 if(!to.length||!electrical.length||electrical.length>30||cc.some(e=>!electrical.includes(e))||electrical.some(e=>!union.includes(e))||union.length!==all.length||all.some(e=>!union.includes(e)))throw Error('Invalid frozen routing');
 return {to,cc};
}
Deno.serve(async req => {
 if(req.method==='OPTIONS') return new Response('ok',{headers:cors});
 if(req.method!=='POST')return result({message:'Método inválido'},405);
 try {
  const authorization=req.headers.get('Authorization')||'';
  if(!authorization.startsWith('Bearer '))return result({message:'Login necessário'},401);
  const auth=await fetch(url+'/auth/v1/user',{headers:{apikey:key,Authorization:authorization}});
  if(!auth.ok)return result({message:'Sessão inválida ou expirada'},401);
  const user=await auth.json();
  const {id,action}=await req.json();
  const membership=await fetch(url+'/rest/v1/app_members?select=role&active=eq.true&user_id=eq.'+user.id,{headers:{apikey:key,Authorization:authorization}});
  if(!membership.ok)return result({message:'Acesso negado'},403);
  const [member]=await membership.json();
  if(!['admin','operator'].includes(member?.role))return result({message:'Operação permitida apenas a administradores e operadores ativos.'},403);
  if(action==='verify') {
   if(member.role!=='admin')return result({message:'Somente administradores podem testar a conexão.'},403);
   const gmail=gmailTransport();
   if(!gmail)return result({message:'Configure GMAIL_USER e GMAIL_APP_PASSWORD nos segredos do Supabase.'},503);
   try {await gmail.transport.verify();return result({verified:true,message:'Conexão com Gmail autenticada. Nenhum e-mail foi enviado.'});}
   catch(error){return result({message:gmailError(error)},502);}
   finally{gmail.transport.close();}
  }
  if(typeof id!=='string'||!/^[0-9a-f-]{36}$/i.test(id))return result({message:'ID inválido'},400);
  // Use caller's JWT for RLS and membership checks, never trust the client payload.
  const response=await fetch(url+`/rest/v1/picking_documents?id=eq.${id}&select=*`,{headers:{apikey:key,Authorization:authorization}});
  if(!response.ok)return result({message:'Acesso negado'},403);
  const [doc]=await response.json();
  if(!doc||doc.owner_id!==user.id)return result({message:'Romaneio não encontrado ou sem permissão'},403);
  if(doc.status!=='confirmed')return result({message:'Confirme o romaneio primeiro'},409);
  if(doc.email_status==='sent')return result({sent:true});
  const gmail=gmailTransport();
  if(!gmail)return result({message:'Configure GMAIL_USER e GMAIL_APP_PASSWORD nos segredos do Supabase.'},503);
  if(!Array.isArray(doc.email_recipients)||doc.email_recipients.length<1||doc.email_recipients.length>121)return result({message:'Destinatários não cadastrados'},409);
  const claimed=await fetch(url+'/rest/v1/rpc/claim_manifest_email',{method:'POST',headers:{apikey:key,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_id:id})});
  const claim=await claimed.json();
  if(!claimed.ok)return result({message:claim.message||'Não foi possível reservar o envio.'},claim.code==='42501'?403:409);
  if(claim.sent)return result({sent:true});
  if(claim.blocked)return result({message:claim.message},409);
  if(!claim.token||!claim.document)return result({message:'Reserva de envio inválida.'},502);
  // Use only the frozen server document returned by the atomic claim.
  Object.assign(doc,claim.document);
  const finish=async(state:string,provider:string|null=null,code:string|null=null)=>{
   const response=await fetch(url+'/rest/v1/rpc/finish_manifest_email',{method:'POST',headers:{apikey:key,Authorization:`Bearer ${key}`,'Content-Type':'application/json'},body:JSON.stringify({p_id:id,p_token:claim.token,p_state:state,p_provider:provider,p_code:code})});
   return response.ok;
  };
  let routing;
  try{routing=manifestRouting(doc);}catch{await finish('failed',null,'invalid_recipient_snapshot');gmail.transport.close();return result({message:'Destinatários congelados inconsistentes. Solicite conferência administrativa.'},409);}
  const number=String(doc.number).padStart(6,'0');
  const time=(v:string)=>new Date(v).toLocaleString('pt-BR',{timeZone:'America/Sao_Paulo'});
  const html=`<div style="font-family:Arial,sans-serif;color:#282d36;max-width:900px"><h2 style="color:#cc2631">MONDRAGON ASSEMBLY</h2><h1>Romaneio digital #${number}</h1><p>${escapeHtml(supplierSummary(doc.items))}</p><p>Projeto: ${escapeHtml(doc.project)}<br>Estação: ${escapeHtml(doc.station)}<br>Responsável: ${escapeHtml(doc.responsible)}<br>Confirmado em: ${time(doc.confirmed_at)}<br>Itens: ${doc.items.length} · Caixas: ${doc.boxes.length}</p>${doc.boxes.map((box:any,index:number)=>`<h3>${escapeHtml(box.name)} · Caixa ${index+1}/${doc.boxes.length}</h3><table border="1" cellpadding="9" cellspacing="0" style="border-collapse:collapse;border-color:#eee"><thead><tr><th>Código BMA/BPZ</th><th>Fornecedor</th><th>Projeto</th><th>Estação</th><th>Qtd.</th><th>Nota Fiscal</th><th>Pedido</th><th>Item do pedido</th><th>Leitura</th><th>Almoxarife</th></tr></thead><tbody>${doc.items.filter((item:any)=>item.box===box.id).map((item:any)=>`<tr><td>${escapeHtml(item.code)}<br>${escapeHtml(item.description||'')}<br>Ref. fabricação / BP: ${escapeHtml(item.manufacturer_reference||item.drawing_code||'Não informado')}</td><td>${escapeHtml(supplierLabel(item))}</td><td>${escapeHtml(item.project)}</td><td>${escapeHtml(item.station)}</td><td>${Number(item.qty).toLocaleString('pt-BR',{minimumFractionDigits:2,maximumFractionDigits:2})}</td><td>${escapeHtml(item.invoice_number||'—')}</td><td>${escapeHtml(item.purchase_order||'—')}</td><td>${escapeHtml(item.purchase_order_item||'—')}</td><td>${time(item.scanned_at)}</td><td>${escapeHtml(item.operator)}</td></tr>`).join('')}</tbody></table>`).join('')}<p style="color:#888;font-size:12px">Registro gerado pelo Almoxarifado Digital Mondragon.</p></div>`;
  let attachment;
 try{attachment=await createManifestPdf(doc);}catch{await finish('failed',null,'pdf_generation');gmail.transport.close();return result({message:'Falha ao gerar o PDF do romaneio. Nenhum e-mail foi enviado.'},502);}
 let info;
  try {
   info=await gmail.transport.sendMail({from:{name:'Mondragon',address:gmail.user},to:routing.to,...(routing.cc.length?{cc:routing.cc}:{}),subject:`Romaneio #${number} — ${doc.project}`,html,attachments:[{filename:`romaneio-${number}.pdf`,content:Buffer.from(attachment),contentType:'application/pdf'}],messageId:`<romaneio-${id}@gmail.com>`});
  }catch(error){await finish((error as any)?.code==='EAUTH'?'failed':'uncertain',null,(error as any)?.code==='EAUTH'?'auth_rejected':'smtp_uncertain');return result({message:gmailError(error)},502);}
  finally{gmail.transport.close();}
  if(info.rejected?.length){await finish('uncertain',info.messageId,'partial_rejection');return result({message:'Gmail recusou parte dos destinatários. Confira Enviados e solicite reconciliação antes de repetir o envio.'},502);}
  if(!await finish('sent',info.messageId))return result({message:'E-mail aceito pelo Gmail, mas o status não pôde ser atualizado. Confira Enviados antes de tentar novamente.'},502);
  return result({sent:true});
 }catch{return result({message:'Falha ao processar o envio. Tente novamente.'},500);}
});
