import {applySupplier,supplierValue} from './item-metadata.js';
import {durableWrite} from './operation-state.js';
export function bindSupplierBatch(form,{doc,ids,api,demo,userId,onSaved,refresh,confirmOverwrite=message=>window.confirm(message),storage=sessionStorage}){
 const q=s=>form.querySelector(s),key='smart.supplier-operation.'+userId+'.'+doc.id;
 let plan=null,pending=null,working=false;
 try{pending=JSON.parse(storage.getItem(key)||'null');}catch{}
 const status=q('#supplier-preview'),save=q('#supplier-save'),recover=q('#supplier-recover'),fields=[...form.querySelectorAll('input,select')];
 const controls=()=>{save.disabled=working||!!pending||!plan?.changed;recover.hidden=!pending;recover.style.display=pending?'':'none';recover.disabled=working;q('#supplier-check').disabled=working||!!pending;for(const field of fields)field.disabled=working||!!pending;};
 const remember=value=>{pending=value;try{if(value)storage.setItem(key,JSON.stringify(value));else storage.removeItem(key);}catch{}controls();};
 if(pending){q('#supplier-batch-value').value=pending.p_name;q('#supplier-scope').value=pending.p_all?'all':'selected';q('#supplier-empty').checked=pending.p_mode==='empty';status.textContent='Resultado anterior pendente de conferência. Consulte o estado atual.';}
 form.oninput=()=>{plan=null;controls();};
 q('#supplier-check').onclick=()=>{
  if(working||pending)return;
  try{const target=q('#supplier-scope').value==='all'?doc.items.map(i=>i.id):ids;if(!target.length)throw Error('Selecione ao menos um item.');
   plan=applySupplier(doc.items,target,q('#supplier-batch-value').value,{onlyEmpty:q('#supplier-empty').checked,replace:true});
   status.textContent=plan.changed+' item(ns) serão alterados; '+plan.overwrites+' fornecedor(es) serão substituídos.';controls();
  }catch(error){status.textContent=error.message;}
 };
 const complete=async result=>{status.textContent='Confirmando resultado';try{await onSaved(result);}catch(error){error.uncertain=true;throw error;}plan=null;status.textContent='Concluído · Fornecedor atualizado em '+result.changed+' itens com sucesso.';remember(null);};
 recover.onclick=async()=>{
  if(!pending||working)return;working=true;controls();status.textContent='Confirmando resultado';
  try{const result=await api.supplierOperation(doc.id,pending.p_operation);if(result.state==='completed')await complete(result);else status.textContent='Resultado incerto. A operação pode continuar no servidor. Consulte novamente; nenhum novo envio foi realizado.';}
  catch(error){status.textContent=error.message;}finally{working=false;controls();}
 };
 form.onsubmit=async e=>{
  e.preventDefault();if(working||pending||!plan?.changed)return;
  if(plan.overwrites&&!confirmOverwrite('Substituir fornecedor em '+plan.overwrites+' item(ns)?'))return;
  const parameters={p_id:doc.id,p_operation:crypto.randomUUID(),p_revision:doc.revision??0,p_ids:q('#supplier-scope').value==='all'?[]:ids,p_all:q('#supplier-scope').value==='all',p_name:supplierValue(q('#supplier-batch-value').value),p_code:'',p_mode:q('#supplier-empty').checked?'empty':'replace',p_overwrite:plan.overwrites>0};
  working=true;remember(parameters);status.textContent='Atualizando fornecedor de '+plan.changed+' itens.';
  try{
   const result=demo?{state:'completed',changed:plan.changed,items:plan.items}:await durableWrite({send:()=>api.updatePickingSupplierBatch(parameters),lookup:()=>api.supplierOperation(doc.id,parameters.p_operation),onState:value=>{status.textContent=value+' · Atualizando fornecedor de '+plan.changed+' itens.';}});
   await complete(result);
  }catch(error){
   status.textContent=error.message;
   if(!error.uncertain){remember(null);if(error.code==='P4093'){plan=null;try{await refresh();}catch{}status.textContent+=' Confira novamente os dados e a seleção.';}}
  }finally{working=false;controls();}
 };
 controls();
}
