import {ManagerList,managerListView,bindManagerList} from './manager-list.js';
const managerListState=new ManagerList();
import {profileLabel} from './picking-access.js';
import * as api from './api.js?v=3.3.20261207';
export const normalizeProject=value=>String(value||'').trim().toUpperCase();
export function normalizeEmails(values,limit=30){
 const result=[...new Set(values.map(v=>String(v).trim().toLowerCase()))];
 if(result.length>limit||result.some(v=>v.length>254||!/^\S+@[^\s@]+\.[^\s@]+$/.test(v)||v.split('@').length!==2))throw new Error('Confira os e-mails adicionais (máximo de 30).');
 return result;
}
export const FIXED_RECIPIENT_LIMIT=30;
export const EFFECTIVE_RECIPIENT_LIMIT=121; // Three areas, manager and up to 30 additional.
export const FIXED_AREAS=['PCP','Almoxarifado','Elétrica'];
export function normalizeFixedRecipients(rows){
 if(!Array.isArray(rows)||rows.some(r=>!r||!FIXED_AREAS.includes(r.role)||typeof r.email!=='string'))throw new Error('Informe somente e-mails de PCP, Almoxarifado e Elétrica.');
 return FIXED_AREAS.flatMap(role=>{
  const values=rows.filter(r=>r.role===role).map(r=>r.email.trim().toLowerCase());
  if((!values.length&&role!=='Elétrica')||values.length>FIXED_RECIPIENT_LIMIT)throw new Error(`${role}: cadastre de 1 a 30 e-mails.`);
  if(values.some(v=>v.length>254||!/^\S+@[^\s@]+\.[^\s@]+$/.test(v)||v.split('@').length!==2))throw new Error(`${role}: confira o formato de todos os e-mails.`);
  if(new Set(values).size!==values.length)throw new Error(`${role}: há e-mails repetidos na mesma área.`);
  return values.sort().map(email=>({role,email}));
 });
}
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const q=s=>document.querySelector(s);
const field=(label,name,value='',extra='')=>`<label class="field">${label}<input name="${name}" value="${esc(value)}" ${extra}></label>`;
const select=(label,name,options)=>`<label class="field">${label}<select name="${name}">${options}</select></label>`;
const fixedRows=(role,emails,admin)=>emails.map((email,i)=>`<div class="scan-row" style="margin:10px 0;align-items:center"><label class="field" style="flex:1;margin:0">${role} · E-mail ${i+1}<input data-fixed-email="${role}" name="${role}" value="${esc(email)}" type="email" maxlength="254" required ${admin?'':'readonly'}></label>${admin?`<button type="button" data-fixed-remove="${role}" data-index="${i}" aria-label="Remover e-mail ${i+1} do ${role}">Remover</button>`:''}</div>`).join('');
const fixedSections=(recipients,admin)=>FIXED_AREAS.map(role=>{const emails=recipients.filter(r=>r.role===role).map(r=>r.email);return `<fieldset style="border:0;padding:0;margin:20px 0"><legend><strong>${role}</strong></legend><div data-fixed-list="${role}">${fixedRows(role,emails.length?emails:role==='Elétrica'?[]:[''],admin)}</div>${admin?`<button type="button" data-fixed-add="${role}" aria-label="Adicionar e-mail ao ${role}">+ Adicionar e-mail</button>`:''}</fieldset>`;}).join('');
export function settingsView({admin,demo,recipients,managers}){
 return `<section class="card" style="max-width:900px"><div class="card-head"><h2>Destinatários fixos</h2></div><form id="fixed-recipients" class="card-body">${demo?'<div class="notice">Demonstração: dados locais, nenhum convite ou e-mail real.</div>':''}<p>PCP e Almoxarifado: de 1 a 30 e-mails por área. Elétrica: opcional, até 30 e-mails.</p>${fixedSections(recipients,admin)}<p data-fixed-error class="error" role="alert" tabindex="-1"></p>${admin?'<button class="primary">Salvar destinatários</button>':''}${admin&&!demo?'<button type="button" data-action="verify-gmail">Testar conexão com Gmail</button><p id="gmail-result" role="status"></p>':''}</form></section>
 <section class="card manager-card"><div class="card-head"><h2>Gestores por Projeto / Ordem SAT</h2></div><div class="card-body"><div id="manager-list">${managerListView(managers,managerListState,admin)}</div>${admin?`<h3 style="margin:24px 0 16px">Cadastrar ou editar gestor</h3><form id="manager-form"><input type="hidden" name="id">${field('Projeto','project_code','','required maxlength="120"')}${field('Nome do responsável','responsible_name','','maxlength="160"')}${field('E-mail do gestor','email','','type="email" required maxlength="254"')}${select('Status','active','<option value="true">Ativo</option><option value="false">Inativo</option>')}<button class="primary">Salvar gestor</button> <button type="reset">Novo registro</button></form>`:''}</div></section>
 ${admin?`<section class="card" style="max-width:900px"><div class="card-head"><h2>Usuários do Sistema</h2></div><div class="card-body">${demo?'<p>Administração de identidades indisponível na demonstração.</p>':'<div id="users-list" role="status">Carregando usuários…</div><h3 style="margin:24px 0 16px">Cadastrar ou editar usuário</h3><form id="user-form"><input type="hidden" name="id">'+field('Nome completo','full_name','','required maxlength="160"')+field('E-mail','email','','type="email" required maxlength="254"')+select('Perfil','role','<option value="operator">Operador</option><option value="admin">Administrador</option><option value="reader">Leitor</option>')+select('Status','active','<option value="true">Ativo</option><option value="false">Inativo</option>')+'<p>O novo usuário recebe um convite do Supabase Auth para definir a própria senha.</p><button class="primary">Salvar / enviar convite</button> <button type="reset">Novo usuário</button></form>'}</div></section>`:''}`;
}
export function bindSettings(ctx){
 const {admin,demo,recipients,managers,transaction,toast,reload,store}=ctx;
 const managerForm=q('#manager-form');
 bindManagerList(q('#manager-list'),managers,managerListState,{admin,onEdit:m=>{if(!managerForm)return;for(const key of ['id','project_code','email','active','responsible_name'])managerForm.elements.namedItem(key).value=String(m[key]??'');managerForm.scrollIntoView({block:'center',behavior:'smooth'});}});
 if(!admin)return;
 const fixed=q('#fixed-recipients'),fixedError=fixed.querySelector('[data-fixed-error]');
 const failFixed=message=>{fixedError.textContent=message;fixedError.focus();};
 const readArea=role=>Array.from(fixed.querySelectorAll(`[data-fixed-email="${role}"]`)).map(e=>e.value);
 const drawArea=(role,values)=>{fixed.querySelector(`[data-fixed-list="${role}"]`).innerHTML=fixedRows(role,values,true);};
 fixed.onclick=e=>{const button=e.target.closest('[data-fixed-add],[data-fixed-remove]');if(!button)return;fixedError.textContent='';const role=button.dataset.fixedAdd||button.dataset.fixedRemove,values=readArea(role);if(button.dataset.fixedAdd){if(values.length>=FIXED_RECIPIENT_LIMIT){failFixed(`${role}: limite de 30 e-mails por área.`);return;}values.push('');}else{if(values.length<=1&&role!=='Elétrica'){failFixed(`${role}: mantenha pelo menos um e-mail válido.`);return;}values.splice(Number(button.dataset.index),1);}drawArea(role,values);if(button.dataset.fixedAdd)fixed.querySelectorAll(`[data-fixed-email="${role}"]`)[values.length-1].focus();};
 fixed.onsubmit=e=>{e.preventDefault();transaction(async()=>{fixedError.textContent='';try{const next=normalizeFixedRecipients(FIXED_AREAS.flatMap(role=>readArea(role).map(email=>({role,email}))));if(!demo)await api.saveRecipients(next);recipients.splice(0,recipients.length,...next);store();for(const role of FIXED_AREAS)drawArea(role,next.filter(r=>r.role===role).map(r=>r.email));toast('Destinatários fixos salvos.');}catch(error){failFixed(error.message);throw error;}});};
 const form=q('#manager-form');
 form.onreset=()=>{form.elements.namedItem('id').value='';};
 form.onsubmit=e=>{e.preventDefault();transaction(async()=>{const f=new FormData(form),m={id:f.get('id')||null,project_code:normalizeProject(f.get('project_code')),email:String(f.get('email')).trim().toLowerCase(),responsible_name:String(f.get('responsible_name')||'').trim(),active:f.get('active')==='true'};if(managers.some(x=>x.id!==m.id&&x.active&&m.active&&normalizeProject(x.project_code)===m.project_code))throw new Error('Já existe gestor ativo para este projeto.');if(demo){const index=managers.findIndex(x=>x.id===m.id);m.id ||= crypto.randomUUID();if(index<0)managers.push({...m,created_at:new Date().toISOString()});else managers[index]={...managers[index],...m};store();}else await api.saveManager(m);await reload();toast('Gestor salvo.');});};

 if(demo)return;
 let users=[];
 const loadUsers=async()=>{const result=await api.manageUsers({action:'list'});users=result.users;q('#users-list').innerHTML=`<div class="table-wrap"><table><thead><tr><th>Nome</th><th>E-mail</th><th>Perfil</th><th>Status</th><th></th></tr></thead><tbody>${users.map(u=>`<tr><td>${esc(u.full_name)}</td><td>${esc(u.email)}</td><td>${esc(profileLabel(u.role))}</td><td>${u.active?'Ativo':'Inativo'}</td><td><button type="button" data-user-edit="${u.user_id}">Editar</button></td></tr>`).join('')}</tbody></table></div>`;q('#users-list').querySelectorAll('[data-user-edit]').forEach(b=>b.onclick=()=>{const u=users.find(x=>x.user_id===b.dataset.userEdit);for(const key of ['full_name','email','role','active'])userForm.elements.namedItem(key).value=String(u[key]);userForm.elements.namedItem('id').value=u.user_id;userForm.elements.namedItem('email').readOnly=true;});};
 const userForm=q('#user-form');
 userForm.onreset=()=>{userForm.elements.namedItem('email').readOnly=false;userForm.elements.namedItem('id').value='';};
 userForm.onsubmit=e=>{e.preventDefault();transaction(async()=>{const f=new FormData(userForm),id=String(f.get('id')||''),active=f.get('active')==='true';if(!id&&!active)throw new Error('Crie o convite como ativo; depois poderá desativar o acesso.');const result=await api.manageUsers({action:id?'update':'invite',id,email:f.get('email'),full_name:f.get('full_name'),role:f.get('role'),active});toast(result.message||'Usuário atualizado.');userForm.reset();await loadUsers();await ctx.refreshMembership();});};
 loadUsers().catch(error=>{if(q('#users-list'))q('#users-list').textContent=error.message;});
}

const drafts=new Map();
export async function reviewRecipients(doc,ctx,options={}){
 const {demo,admin,recipients,managers}=ctx;
 const unbound=(doc.boxes||[]).filter(v=>!v.physical_box_id&&(doc.items||[]).some(i=>i.box===v.id));
 const state=drafts.get(doc.id)||{additional:[],reason:'',material_eletrico:doc.material_eletrico===true,approved:null,error:''};drafts.set(doc.id,state);
 if(state.documentRevision!==doc.revision)state.unboundAcknowledged=false;state.documentRevision=doc.revision;
 state.revision=(state.revision||0)+1;state.approved=null;state.error=options.message||'';
 const panel=document.createElement('section');panel.className='card no-print';panel.id='recipient-review';const footer=q('[data-action="confirm"]')?.closest?.('.card-footer');if(footer)footer.before(panel);else q('#page').append(panel);
 const read=()=>{state.unboundAcknowledged=panel.querySelector('[name="unbound_ack"]')?.checked===true;state.material_eletrico=panel.querySelector('[name="material_eletrico"]')?.checked===true;state.additional=Array.from(panel.querySelectorAll('[data-additional]')).map(x=>x.value);state.reason=panel.querySelector('[name="exception"]')?.checked?panel.querySelector('[name="reason"]').value.trim():'';};
 const dirty=()=>{state.revision++;state.approved=null;const confirm=q('[data-action="confirm"]');if(confirm)confirm.disabled=true;};
 const draw=()=>{
  const manager=managers.find(m=>m.active&&normalizeProject(m.project_code)===normalizeProject(doc.project));
  panel.innerHTML=`<div class="card-head"><h2>Conferir destinatários</h2></div><div class="card-body">${unbound.length?`<section class="notice" role="alert"><strong>Atenção: existem materiais nesta separação que não estão vinculados a uma caixa física permanente.</strong><p>${unbound.length} volumes · ${unbound.reduce((n,v)=>n+doc.items.filter(i=>i.box===v.id).length,0)} registros · ${unbound.reduce((n,v)=>n+doc.items.filter(i=>i.box===v.id).reduce((q,i)=>q+Number(i.qty),0),0)} unidades</p>${unbound.map(v=>`<p>${esc(v.name)} <button type="button" data-action="physical-picker" data-id="${esc(v.id)}">Vincular a uma caixa física</button></p>`).join('')}<label><input type="checkbox" name="unbound_ack" style="width:auto" ${state.unboundAcknowledged?'checked':''}> Confirmo que conferi os volumes e que esta separação será realizada sem vínculo com caixa física permanente.</label></section>`:''}<p>PCP e Almoxarifado são fixos. O gestor é selecionado pelo código exato do projeto.</p><ul>${['PCP','Almoxarifado'].map(role=>`<li>${role}: ${recipients.filter(r=>r.role===role).map(r=>esc(r.email)).join('; ')||'Não cadastrado'}</li>`).join('')}<li>Gestor / Responsável SAT: ${esc(manager?.email||'Sem cadastro')} · ${esc(doc.project)}</li></ul>${!manager&&admin?`<label><input name="exception" type="checkbox" style="width:auto" ${state.reason?'checked':''}> Autorizar explicitamente uma exceção sem gestor</label>${field('Justificativa da exceção (10 a 500 caracteres)','reason',state.reason,'minlength="10" maxlength="500"')}`:''}<div>${state.additional.map((email,i)=>`<div class="scan-row" style="margin:10px 0"><input data-additional="${i}" type="email" aria-label="${/^ORDSAT[0-9]+$/.test(doc.project)&&!manager&&i===0?'Responsável pela Ordem SAT':'Destinatário adicional '+(i+1)}" value="${esc(email)}" maxlength="254" required><button type="button" data-remove-additional="${i}">Remover</button></div>`).join('')}</div><label class="electrical-choice"><input name="material_eletrico" type="checkbox" aria-describedby="electrical-help" ${state.material_eletrico?'checked':''}> <strong>Material Elétrico</strong></label><p id="electrical-help">Quando marcado, uma cópia do romaneio também será enviada aos destinatários cadastrados na área Elétrica.</p><button type="button" data-add-recipient>${/^ORDSAT[0-9]+$/.test(doc.project)&&!manager?'+ Informar responsável SAT':'+ Incluir destinatário'}</button> <button type="button" data-check-recipients>Conferir destinatários</button><p role="status" class="error">${esc(state.error)}</p>${state.approved?`<h3>Destinatários do e-mail</h3><p>Para: ${(state.approved.to||state.approved.emails).map(esc).join('; ')}</p>${state.approved.material_eletrico?`<p><strong>Elétrica — cópia adicional</strong><br>${(state.approved.cc||[]).map(esc).join('; ')||'Os endereços da Elétrica já estão entre os destinatários principais.'}</p>`:''}<p>Esta relação será congelada na confirmação.</p>`:''}</div>`;
  panel.oninput=()=>{read();dirty();};panel.onchange=e=>{if(e?.target?.name==='material_eletrico')return;read();dirty();};
  panel.querySelector('[name="material_eletrico"]').onchange=()=>check();
  panel.querySelector('[data-add-recipient]').onclick=()=>{read();if(state.additional.length>=30)return;state.additional.push('');dirty();draw();};
  panel.querySelectorAll('[data-remove-additional]').forEach(b=>b.onclick=()=>{read();state.additional.splice(Number(b.dataset.removeAdditional),1);dirty();draw();});
  panel.querySelector('[data-check-recipients]').onclick=()=>check();
 };
 const check=async()=>{
  read();dirty();state.error='';
  const revision=state.revision;
  try{
   if(unbound.length&&!state.unboundAcknowledged)throw new Error('Vincule os volumes ou confirme explicitamente a separação sem caixa física permanente.');
   state.additional=normalizeEmails(state.additional);
   const additional=[...state.additional],reason=state.reason||null,material_eletrico=state.material_eletrico;
   let snapshot;
   if(demo){const manager=managers.find(m=>m.active&&normalizeProject(m.project_code)===normalizeProject(doc.project));if(!manager&&!state.reason&&!(/^ORDSAT[0-9]+$/.test(doc.project)&&additional.length))throw new Error('Cadastre um gestor ativo ou autorize explicitamente uma exceção.');if(state.reason.length>0&&state.reason.length<10)throw new Error('Descreva a justificativa com ao menos 10 caracteres.');const fixed=normalizeFixedRecipients(recipients.filter(r=>['PCP','Almoxarifado'].includes(r.role))).map(r=>r.email);const to=normalizeEmails([...fixed,...(manager?[manager.email]:[]),...additional],EFFECTIVE_RECIPIENT_LIMIT),electrical=material_eletrico?normalizeEmails(recipients.filter(r=>r.role==='Elétrica').map(r=>r.email)):[];if(material_eletrico&&!electrical.length)throw new Error('Nenhum destinatário da Elétrica está cadastrado. Cadastre um e-mail em Configurações ou desmarque Material Elétrico para continuar.');const cc=electrical.filter(e=>!to.includes(e));snapshot={emails:normalizeEmails([...to,...cc],EFFECTIVE_RECIPIENT_LIMIT),to,cc,electrical,material_eletrico,fingerprint:'demo'};}
   else snapshot=await api.previewRecipients(doc.id,additional,reason,material_eletrico);
   if(revision!==state.revision||!panel.isConnected)return;
   if(!snapshot?.fingerprint||!Array.isArray(snapshot.emails))throw new Error('Falha técnica ao conferir destinatários. Tente conferir novamente.');
   if(material_eletrico&&(snapshot.material_eletrico!==true||!Array.isArray(snapshot.to)||!Array.isArray(snapshot.cc)))throw new Error('Não foi possível validar Material Elétrico no servidor. Atualize a página e confira novamente.');
   state.approved={...snapshot,additional,reason,material_eletrico};
  }catch(error){if(revision!==state.revision||!panel.isConnected)return;state.error=error.code==='P4221'?'Cadastro de destinatários incompleto: '+error.message:error.message;}
  draw();const confirm=q('[data-action="confirm"]');if(confirm)confirm.disabled=!state.approved;
 };
 dirty();draw();if(!options.requireApproval)await check();
}
export function recipientApproval(doc){const state=drafts.get(doc.id);if(!state?.approved)throw new Error('Confira a lista completa dos destinatários antes de confirmar.');if(state.documentRevision!==doc.revision)throw new Error('A separação mudou. Confira os volumes e destinatários novamente.');const a=state.approved;return {additional:[...a.additional],reason:a.reason,fingerprint:a.fingerprint,emails:[...a.emails],to:[...(a.to||a.emails)],cc:[...(a.cc||[])],material_eletrico:a.material_eletrico===true,unboundAcknowledged:state.unboundAcknowledged===true,documentRevision:state.documentRevision};}
export function confirmationFailure(error){
 if(error.code==='P4223')return {kind:'destination',message:error.message+' O romaneio continua em rascunho. Regularize os destinos antes de confirmar.'};
 if(error.code==='P4091'||error.message==='Confira novamente os destinatários: o cadastro pode ter mudado.')return {kind:'changed',message:'Os destinatários mudaram desde a conferência. Revise o cadastro atualizado e clique em Conferir destinatários para aprovar novamente. Nada foi confirmado ou enviado.'};
 if(error.code==='P4221')return {kind:'registry',message:'Pendência no cadastro de destinatários: '+error.message+' O romaneio continua em rascunho.'};
 return {kind:'technical',message:'Falha ao confirmar o romaneio: '+error.message+' Confira o estado do documento antes de tentar novamente.'};
}
export async function confirmReviewedDocument(doc,approval,{finalize=api.finalizeDocument,confirmed,send}){
 const result=await finalize(doc.id,approval);
 if(result?.id!==doc.id||result.status!=='confirmed')throw new Error('O servidor não comprovou a confirmação do documento.');
 Object.assign(doc,result);await confirmed();await send(doc);
}
