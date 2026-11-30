export const isSat=project=>/^ORDSAT[0-9]{1,20}$/.test(String(project||'').trim().toUpperCase());
export function destination(project,station,{read=false}={}){
 project=String(project??'').trim();station=String(station??'').trim();if(/^ORDSAT/i.test(project))project=project.toUpperCase();
 if(isSat(project)){if(read&&!station)station='0';if(station!=='0')throw Error('Ordem SAT exige estação 0.');}
 else if(/^ORDSAT/i.test(project))throw Error('Identificador de Ordem SAT inválido.');
 return {project,station};
}
export function supplierValue(value){const name=String(value??'').trim().replace(/\s+/g,' ');if(name.length>240||/[\x00-\x1f\x7f]/.test(name))throw Error('Fornecedor: informe até 240 caracteres válidos.');return name;}
export function applySupplier(items,ids,value,{onlyEmpty=false,replace=false}={}){
 const name=supplierValue(value),selected=new Set(ids);let changed=0,overwrites=0;
 const next=items.map(item=>{if(!selected.has(item.id)||onlyEmpty&&item.supplier_name||supplierValue(item.supplier_name)===name)return {...item};if(item.supplier_name)overwrites++;changed++;return {...item,supplier_name:name,supplier_code:'',supplier_change_origin:'batch'};});
 if(overwrites&&!replace){const error=Error('Confirme a substituição de '+overwrites+' fornecedor(es) existente(s).');error.overwrites=overwrites;error.changed=changed;throw error;}
 return {items:next,changed,overwrites};
}
export function supplierSuggestions(documents){const seen=new Map();for(const d of documents)for(const i of d.items||[]){const name=supplierValue(i.supplier_name);if(name&&!seen.has(name.toLocaleUpperCase('pt-BR')))seen.set(name.toLocaleUpperCase('pt-BR'),name);}return [...seen.values()].sort((a,b)=>a.localeCompare(b,'pt-BR'));}
export const supplierLabel=item=>item.supplier_name||'Não informado';
export function supplierSummary(items){const names=[...new Set(items.map(supplierLabel))];return names.length===1?'Fornecedor: '+names[0]:'Fornecedores: Diversos';}
