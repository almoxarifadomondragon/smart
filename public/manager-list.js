const esc=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fold=value=>String(value??'').trim().replace(/\s+/g,' ').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase();
const natural=new Intl.Collator('pt-BR',{numeric:true,sensitivity:'base'});
export const isManagerSat=row=>/^ORDSAT[0-9]+$/i.test(String(row.project_code??'').trim());
export class ManagerList {
 constructor(){this.query='';this.type='all';this.status='all';this.sort='project-asc';this.page=1;this.pageSize=20;}
 change(key,value){if(key==='pageSize'){if(![10,20,50,100].includes(Number(value)))return;value=Number(value);}this[key]=value;this.page=1;}
 clear(){const size=this.pageSize;Object.assign(this,new ManagerList());this.pageSize=size;}
 select(rows){
  const query=fold(this.query);
  const filtered=rows.filter(row=>(!query||[row.project_code,row.responsible_name,row.email].some(v=>fold(v).includes(query)))&&
   (this.type==='all'||(this.type==='sat'?isManagerSat(row):/^[0-9]+$/.test(String(row.project_code??'').trim())))&&
   (this.status==='all'||row.active===(this.status==='active')));
  const compare=(a,b)=>{
   let order=0;
   if(this.sort==='name')order=natural.compare(a.responsible_name||'',b.responsible_name||'');
   else if(this.sort==='email')order=natural.compare(a.email||'',b.email||'');
   else if(this.sort==='newest')order=(Date.parse(b.created_at)||0)-(Date.parse(a.created_at)||0);
   else order=natural.compare(a.project_code,b.project_code)*(this.sort==='project-desc'?-1:1);
   return order||String(a.id).localeCompare(String(b.id));
  };
  filtered.sort(compare);
  const pages=Math.max(1,Math.ceil(filtered.length/this.pageSize));this.page=Math.min(Math.max(1,this.page),pages);
  const start=(this.page-1)*this.pageSize;
  return {rows:filtered.slice(start,start+this.pageSize),total:filtered.length,pages,page:this.page,start:filtered.length?start+1:0,end:Math.min(start+this.pageSize,filtered.length),
   totals:{all:rows.length,active:rows.filter(r=>r.active).length,sat:rows.filter(isManagerSat).length}};
 }
}
function resultsView(rows,state,admin){
 const result=state.select(rows);
 return `${result.rows.length?`<div class="manager-table-wrap"><table class="manager-table"><thead><tr><th>Projeto / Ordem SAT</th><th>Responsável</th><th>E-mail</th><th>Situação</th>${admin?'<th>Ações</th>':''}</tr></thead><tbody>${result.rows.map(row=>`<tr><td data-label="Projeto / Ordem SAT"><strong>${esc(row.project_code)}</strong>${isManagerSat(row)?'<small class="manager-kind">Tipo: SAT</small>':''}</td><td data-label="Responsável">${esc(row.responsible_name||'Não informado')}</td><td data-label="E-mail">${esc(row.email)}</td><td data-label="Situação"><span class="badge ${row.active?'':'gray'}">${row.active?'Ativo':'Inativo'}</span></td>${admin?`<td data-label="Ações"><button type="button" data-manager-edit="${esc(row.id)}" aria-label="Editar gestor ${esc(row.project_code)}">Editar</button></td>`:''}</tr>`).join('')}</tbody></table></div>`:'<div class="empty"><p>Nenhum gestor encontrado para os filtros selecionados.</p><button type="button" data-manager-clear>Limpar filtros</button></div>'}
 <div class="manager-pagination"><div role="status" aria-live="polite">Página ${result.page} de ${result.pages}<br><small>Exibindo ${result.start}–${result.end} de ${result.total} registros · ${result.totals.all} cadastrados</small></div><div class="manager-page-buttons">${[['first','Primeira página'],['previous','Página anterior'],['next','Próxima página'],['last','Última página']].map(([key,label])=>`<button type="button" data-manager-page="${key}" ${(['first','previous'].includes(key)?result.page===1:result.page===result.pages)?'disabled':''}>${label}</button>`).join('')}</div><label class="field">Registros por página<select data-manager-filter="pageSize">${[10,20,50,100].map(size=>`<option value="${size}" ${state.pageSize===size?'selected':''}>${size}</option>`).join('')}</select></label></div>`;
}
export function managerListView(rows,state,admin){
 const {totals}=state.select(rows);
 const options=(values,current)=>values.map(([value,label])=>`<option value="${value}" ${value===current?'selected':''}>${label}</option>`).join('');
 return `<div class="manager-indicators" aria-label="Indicadores de todos os cadastros">${[[totals.all,'Total de projetos cadastrados'],[totals.active,'Gestores ativos'],[totals.sat,'Ordens SAT']].map(([n,label])=>`<div><strong>${n}</strong><span>${label}</span></div>`).join('')}</div><p class="muted">Indicadores de todos os cadastros. A pesquisa e os filtros afetam somente os resultados abaixo.</p>
 <div class="manager-filters"><label class="field manager-query">Pesquisar projeto, Ordem SAT ou gestor<input type="search" data-manager-query placeholder="Digite o projeto, ORDSAT, nome ou e-mail..." value="${esc(state.query)}"></label><label class="field">Tipo de cadastro<select data-manager-filter="type">${options([['all','Todos'],['projects','Projetos'],['sat','Ordens SAT']],state.type)}</select></label><label class="field">Situação<select data-manager-filter="status">${options([['all','Todos'],['active','Ativos'],['inactive','Inativos']],state.status)}</select></label><label class="field">Ordenar por<select data-manager-filter="sort">${options([['project-asc','Projeto / Ordem SAT — crescente'],['project-desc','Projeto / Ordem SAT — decrescente'],['name','Nome do gestor — A a Z'],['email','E-mail do gestor — A a Z'],['newest','Data de cadastro — mais recente primeiro']],state.sort)}</select></label><button type="button" data-manager-clear>Limpar filtros</button></div><div data-manager-results>${resultsView(rows,state,admin)}</div>`;
}
export function bindManagerList(root,rows,state,{admin,onEdit}){
 if(!root)return;
 const redraw=()=>{root.querySelector('[data-manager-results]').innerHTML=resultsView(rows,state,admin);};
 root.oninput=e=>{if(e.target.matches('[data-manager-query]')){state.change('query',e.target.value);redraw();}};
 root.onchange=e=>{if(e.target.dataset.managerFilter){state.change(e.target.dataset.managerFilter,e.target.value);redraw();}};
 root.onclick=e=>{
  const button=e.target.closest('button');if(!button||!root.contains(button))return;
  if(button.hasAttribute('data-manager-clear')){state.clear();root.querySelector('[data-manager-query]').value='';for(const el of root.querySelectorAll('[data-manager-filter]'))el.value=String(state[el.dataset.managerFilter]);redraw();}
  if(button.dataset.managerPage){const result=state.select(rows);state.page=({first:1,previous:result.page-1,next:result.page+1,last:result.pages})[button.dataset.managerPage];redraw();}
  if(admin&&button.dataset.managerEdit){const row=rows.find(r=>r.id===button.dataset.managerEdit);if(row)onEdit(row);}
 };
}
