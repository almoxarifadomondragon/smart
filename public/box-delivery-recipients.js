const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export const emptyBoxChoices=()=>({send_to_electrical:false,send_to_sat:false,sat_code:'',sat_emails:[]});
export function demoBoxRecipients(project,recipients,managers,raw){
 const choices=boxChoices(raw),roles=recipients.filter(r=>['PCP','Almoxarifado'].includes(r.role)).map(r=>({...r,email:r.email.trim().toLowerCase()}));
 const manager=managers.find(m=>m.active&&m.project_code.trim().toUpperCase()===project.trim().toUpperCase());
 if(manager)roles.push({role:'Gestor',email:manager.email.trim().toLowerCase()});
 if(choices.send_to_electrical){const electrical=recipients.filter(r=>r.role==='Elétrica');if(!electrical.length)throw Error('Nenhum destinatário da Elétrica está cadastrado. Cadastre um e-mail em Configurações ou desmarque esta opção para continuar.');roles.push(...electrical.map(r=>({role:'Elétrica',email:r.email.trim().toLowerCase()})));}
 if(choices.send_to_sat){const code=choices.sat_code||(/^ORDSAT\d+$/i.test(project)?project:'');if(code&&!/^ORDSAT\d{1,20}$/i.test(code))throw Error('Informe uma Ordem SAT válida.');const sat=managers.find(m=>m.active&&m.project_code.trim().toUpperCase()===code.toUpperCase());const emails=[...choices.sat_emails,...(sat?[sat.email.trim().toLowerCase()]:[])];if(!emails.length)throw Error('Informe o e-mail do responsável SAT que deverá receber o comprovante ou desmarque esta opção.');roles.push(...[...new Set(emails)].map(email=>({role:'SAT',email})));}
 if(choices.sat_emails.length>30||roles.some(r=>r.email.length>254||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(r.email)))throw Error('Confira os e-mails dos destinatários.');
 const snapshot={roles,emails:[...new Set(roles.map(r=>r.email))].sort(),choices};return {recipient_snapshot:snapshot,fingerprint:JSON.stringify(snapshot)};
}
export function boxChoices(raw={}){
 const sat=raw.send_to_sat===true;
 return {send_to_electrical:raw.send_to_electrical===true,send_to_sat:sat,
  sat_code:sat?String(raw.sat_code||'').trim().toUpperCase():'',
  sat_emails:sat?[...new Set((Array.isArray(raw.sat_emails)?raw.sat_emails:String(raw.sat_emails||'').split(/[;,\n]/)).map(s=>s.trim().toLowerCase()).filter(Boolean))].sort():[]};
}
export class BoxRecipientApproval {
 constructor(){this.revision=0;this.approved=null;}
 invalidate(){this.revision++;this.approved=null;}
 async review(choices,load){const revision=++this.revision;this.approved=null;const payload=structuredClone(choices),result=await load(payload);
  if(revision!==this.revision)return null;
  if(!result?.fingerprint||JSON.stringify(result.recipient_snapshot?.choices?.send_to_electrical)!==JSON.stringify(payload.send_to_electrical)||result.recipient_snapshot?.choices?.send_to_sat!==payload.send_to_sat)throw Error('Não foi possível validar as escolhas no servidor. Confira novamente.');
  this.approved={choices:payload,result};return result;
 }
}
export function boxRecipientList(snapshot){
 const roles=snapshot?.roles||[];
 return '<h3>Destinatários obrigatórios</h3><ul>'+roles.filter(r=>!['Elétrica','SAT'].includes(r.role)).map(r=>'<li>'+esc(r.role)+' · '+esc(r.email)+'</li>').join('')+'</ul><h3>Destinatários opcionais</h3>'+
  (roles.some(r=>['Elétrica','SAT'].includes(r.role))?'<ul>'+roles.filter(r=>['Elétrica','SAT'].includes(r.role)).map(r=>'<li>'+esc(r.role)+' · '+esc(r.email)+'</li>').join('')+'</ul>':'<p>Nenhuma cópia opcional selecionada.</p>')+
  '<p>Lista efetiva, sem duplicidades: '+(snapshot?.emails||[]).map(esc).join('; ')+'</p>';
}
export function boxRecipientControls(choices){return '<section class="box-recipient-review"><h3>Destinatários do comprovante</h3><h4>Cópias opcionais</h4><p>Selecione os destinatários adicionais que deverão receber uma cópia do comprovante de entrega desta caixa.</p>'+
 '<label class="box-recipient-check"><input type="checkbox" name="send_to_electrical" '+(choices.send_to_electrical?'checked':'')+'> Enviar também para Elétrica</label>'+
 '<label class="box-recipient-check"><input type="checkbox" name="send_to_sat" '+(choices.send_to_sat?'checked':'')+'> Enviar também para responsável SAT</label>'+
 '<div data-sat-fields '+(!choices.send_to_sat?'hidden':'')+'><label class="field">Ordem SAT (opcional)<input name="sat_code" maxlength="26" placeholder="ORDSAT26024" value="'+esc(choices.sat_code)+'"></label><label class="field">E-mails SAT adicionais (opcional)<textarea name="sat_emails" rows="2" placeholder="Separe os e-mails por ponto e vírgula">'+esc(choices.sat_emails.join('; '))+'</textarea></label><p class="muted">Em destino ORDSAT, o gestor ativo correspondente será considerado. Para outro destino, informe a Ordem SAT ou o e-mail. Estes dados não alteram o cadastro de gestores.</p></div>'+
 '<button type="button" data-box-recipient-review>Conferir destinatários</button><p role="status" data-box-recipient-status>Confira e aprove os destinatários antes de confirmar.</p><div data-box-recipient-list></div></section>';}
export function bindBoxRecipientControls(form,{choices,load,onChange}){
 const approval=new BoxRecipientApproval(),confirm=form.querySelector('[data-delivery-confirm]'),status=form.querySelector('[data-box-recipient-status]'),list=form.querySelector('[data-box-recipient-list]');
 const read=()=>boxChoices({send_to_electrical:form.elements.send_to_electrical.checked,send_to_sat:form.elements.send_to_sat.checked,sat_code:form.elements.sat_code.value,sat_emails:form.elements.sat_emails.value});
 const changed=()=>{approval.invalidate();confirm.disabled=true;list.innerHTML='';status.textContent='As escolhas mudaram. Confira novamente os destinatários.';form.querySelector('[data-sat-fields]').hidden=!form.elements.send_to_sat.checked;onChange(read());};
 for(const field of ['send_to_electrical','send_to_sat','sat_code','sat_emails'])form.elements[field].addEventListener('input',changed);
 confirm.disabled=true;
 form.querySelector('[data-box-recipient-review]').onclick=async()=>{
  confirm.disabled=true;status.textContent='Consultando destinatários…';list.innerHTML='';
  try{const result=await approval.review(read(),load);if(!result)return;list.innerHTML=boxRecipientList(result.recipient_snapshot);status.textContent='Destinatários conferidos. Confira a lista antes de confirmar o fechamento.';confirm.disabled=false;}
  catch(error){if(!approval.approved){status.textContent=error.message;confirm.disabled=true;}}
 };
 return ()=>approval.approved;
}
