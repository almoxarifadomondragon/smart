import {canCancelPicking,cancellationNotice,cancellationForm,bindCancellation} from './cancellation.js';
import {bindSupplierBatch} from './supplier-batch.js';
import {emptyBoxChoices,boxRecipientControls,bindBoxRecipientControls,demoBoxRecipients} from './box-delivery-recipients.js';
const boxDeliveryDrafts=new Map();
import {applySupplier,supplierValue,supplierSuggestions,supplierSummary,supplierLabel,isSat} from './item-metadata.js';
import {mountPdfImports} from './pdf-import-view.js?v=3.1.20261202';
import {boxLink,boxRoute,boxDetails,physicalBoxRoute,physicalBoxLink} from './labels.js';
import {assertPhysicalDestination,bindVolume,deliveryEmailLabel,deliveryReceiptView,deliveryStatusView,demoPhysicalContents,invoiceBatchView,physicalContentsView,physicalLabelView,physicalListView,planInvoice,validateInvoice,volumeName} from './warehouse.js?v=3.3.20261207';
import {BoxSearch, bindBoxSearch, boxSearchView, searchDemoBoxes} from './box-search.js';
import * as api from './api.js?v=3.3.20261207';
import {HistorySearch,historyView,bindHistory,dashboardTotals,documentSummary,searchDemo} from './history.js?v=3.3.20261207';
import {ownsPicking,ownDraft,assertEditable,profileLabel,operationMessage,showOperationError} from './picking-access.js';
import {settingsView,bindSettings as bindAdministration,reviewRecipients,recipientApproval,confirmationFailure,confirmReviewedDocument,normalizeProject} from './administration.js?v=3.3.20261207';
import {demoDuplicateReview} from './item-origin.js';
import {pad,parseQR,parseCode,parseQuantity,validatePurchase,formatQty,totalQty,manifestCsv,validateManifest,normalizeDestinationCode,destinationIssues,assertUniformDestination,resolveItemDestination,validateDestinationSave} from './domain.js';
const $ = s=>document.querySelector(s);
const esc = v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const paths = {grid:'M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h7v7h-7z',box:'M3 7l9-5 9 5v10l-9 5-9-5z M3 7l9 5 9-5 M12 12v10 M7 4.8l10 5.5',file:'M6 2h8l4 4v16H6z M14 2v5h4 M9 12h6 M9 16h6',settings:'M12 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8 M12 2v3 M12 19v3 M2 12h3 M19 12h3 M5 5l2 2 M17 17l2 2 M5 19l2-2 M17 7l2-2',plus:'M12 5v14 M5 12h14',arrow:'M5 12h14 M14 7l5 5-5 5',scan:'M8 3H3v5 M16 3h5v5 M3 16v5h5 M21 16v5h-5 M7 7v10 M11 7v10 M15 7v10 M18 7v10',clock:'M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18 M12 7v5l3 2',check:'M5 12l4 4L19 6',mail:'M3 5h18v14H3z M3 5l9 8 9-8',edit:'M14 5l5 5 M4 16L16 4a2 2 0 0 1 4 4L8 20H4z',trash:'M3 6h18 M9 6V3h6v3 M6 6l1 15h10l1-15 M10 10v7 M14 10v7',logout:'M9 4H4v16h5 M10 12h11 M17 8l4 4-4 4',camera:'M3 6h5l2-3h4l2 3h5v14H3z M12 9a4 4 0 1 0 0 8 4 4 0 0 0 0-8',download:'M12 3v12 M7 10l5 5 5-5 M4 16v5h16v-5',shield:'M12 2l8 3v7c0 5-8 10-8 10S4 17 4 12V5z M8 12l3 3 5-6',search:'M10 3a7 7 0 1 0 0 14 7 7 0 0 0 0-14 M15 15l6 6'};
const icon = name=>`<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${paths[name]||paths.box}"/></svg>`;
let selectedBox=null, membership=null, managers=[];
let physicalFromList=false;
let physicalView=null, demoPhysicalBoxes=[], activeBoxPicker=null;
const isReader=()=>!demo&&membership?.role==='reader';
const readerActions=new Set(['logout','open','close','download','pdf-download','print','label','label-close','label-print','box-all',
 'physical-document-links','physical-view','physical-back','physical-label','physical-receipt','physical-print','physical-refresh']);
const isAdmin=()=>demo||membership?.role==='admin';
const settingsContext=()=>({admin:isAdmin(),demo,recipients,managers,transaction,toast,store,reload:async()=>{if(!demo){managers=await api.getManagers();recipients=await api.getRecipients();}render();},refreshMembership:async()=>{membership=await api.getMembership(user.id);render();}});
const managerText=doc=>{const found=managers.find(m=>m.active&&normalizeProject(m.project_code)===normalizeProject(doc.project));return found?'Gestor do projeto: '+found.email:'Projeto sem gestor ativo. O rascunho pode ser salvo; cadastre o gestor antes de confirmar.';};
let user=null, demo=false, docs=[], current=null, view='picking', recipients=[], busy=false, stream, cameraTimer;
let globalTotals=null;
let pdfStartNotice=null;
const canEditPicking=doc=>Boolean(doc&&doc.status==='draft'&&!['pending','cancelled'].includes(doc.import_state)&&!isReader()&&mine(doc));
const historySearch=new HistorySearch(),overviewSearch=new HistorySearch('all');
const boxSearch=new BoxSearch();
const searchState=()=>view==='overview'?overviewSearch:historySearch;
async function loadDashboard(){if(demo)return;const data=await api.getDashboard();globalTotals=data.totals;const opened=docs.find(d=>d.id===current&&d.items);docs=data.drafts;if(opened){const index=docs.findIndex(d=>d.id===opened.id);if(index>=0)docs[index]=opened;else docs.push(opened);}}
function paintHistory(){if(!['history','overview'].includes(view)||!user)return;const root=$('#page');root.innerHTML=historyView(searchState(),{userId:user?.id,demo,readOnly:isReader()});bindHistory(root,searchState(),loadHistory);}
async function loadHistory(){const state=searchState();await state.load(p=>demo?Promise.resolve(searchDemo(docs,p)):api.searchDocuments(p),()=>{if(searchState()===state)paintHistory();});}
function paintBoxSearch(){
 if(view!=='boxes'||!user)return;
 const root=$('#page');root.innerHTML=boxSearchView(boxSearch);bindBoxSearch(root,boxSearch,loadBoxSearch);
}
function loadBoxSearch(){
 return boxSearch.load(parameters=>demo?searchDemoBoxes(demoPhysicalBoxes,docs,parameters):api.searchPhysicalBoxes(parameters),paintBoxSearch);
}
function showBoxSearch(){
 if(view==='physical'){historyReplace();physicalView=null;}
 physicalFromList=false;selectedBox=null;view='boxes';render();
}
function paintTotals(){const totals=demo?dashboardTotals(docs):globalTotals;for(const el of document.querySelectorAll?.('[data-stat]')||[])el.textContent=totals?Number(totals[el.dataset.stat]).toLocaleString('pt-BR'):'—';}
const fmt = date=>new Date(date).toLocaleString('pt-BR',{dateStyle:'short',timeStyle:'short'});
const name = ()=>demo?'Gabriela':membership?.full_name || 'Usuário';
const getDoc = ()=>docs.find(d=>d.id===current);
const mine=doc=>ownsPicking(doc,user?.id,demo);
async function refreshDocument(id){const latest=demo?docs.find(d=>d.id===id):await api.getDocument(id);if(!latest)throw new Error('Separação não encontrada.');const cached=docs.find(d=>d.id===id);if(cached)Object.assign(cached,latest);else docs.unshift(latest);return cached||latest;}
async function editableDocument(id=current){const latest=demo?docs.find(d=>d.id===id):await api.getDocument(id);try{assertEditable(latest,user?.id,demo,membership?.role??null);}catch(error){if(!$('#modal').open){if(latest){const index=docs.findIndex(d=>d.id===id);if(index>=0)docs.splice(index,1,latest);}render();}throw error;}return latest;}
async function openDocument(id){await refreshDocument(id);if(view==='physical'){historyReplace();physicalView=null;}current=id;selectedBox=null;pdfStartNotice=null;view='picking';render();}
async function pdfStartBlocker(targetId){
 const dashboard=await api.getDashboard();
 const candidate=ownDraft(dashboard.drafts.filter(d=>d.id!==targetId),user.id);
 if(!candidate)return null;
 // Resolve through the authorized document endpoint, never expose another owner's draft.
 const latest=await api.getDocument(candidate.id);
 return latest.id!==targetId&&ownDraft([latest],user.id)?latest:null;
}
function showPdfStartBlocker(target,blocker){
 pdfStartNotice={targetId:target.id,blockerId:blocker.id,message:`Você já possui a separação #${pad(blocker.number)} em andamento. Conclua essa separação antes de iniciar a #${pad(target.number)}.`};
 render();
}
async function startPendingPdf(){
 const targetId=current;
 pdfStartNotice=null;
 const target=await refreshDocument(targetId);
 render();
 if(target.status!=='draft'||target.import_state!=='pending')throw new Error('Esta separação não está mais pendente. Confira o estado atualizado.');
 if(!mine(target)&&!isAdmin())throw new Error('Esta separação pertence a outro usuário.');
 const blocker=await pdfStartBlocker(targetId);
 if(blocker){showPdfStartBlocker(target,blocker);return;}
 let started;
 try{started=await api.startPdfPicking(targetId);}catch(error){
  // Another tab may have started a draft after the preflight. The RPC remains authoritative.
  const latest=await refreshDocument(targetId);
  if(latest.status==='draft'&&latest.import_state==='pending'){
   try{const active=await pdfStartBlocker(targetId);if(active){showPdfStartBlocker(latest,active);return;}}catch{}
  }
  render();throw error;
 }
 await loadDashboard();await openDocument(started.id);
}
const toast = text=>{text=operationMessage(text);if(showOperationError(document,text))return; $('#toast').textContent=text; $('#toast').classList.add('show'); clearTimeout(toast.timer);toast.timer=setTimeout(()=>$('#toast').classList.remove('show'),5000); };
function store(){if(demo)localStorage.setItem('mondragon-demo-v1',JSON.stringify({docs,recipients,managers,physicalBoxes:demoPhysicalBoxes}));}
async function persist(doc){const previous=await editableDocument(doc.id);validateDestinationSave(previous,doc);if(demo){checkDemoPhysical(doc);store();return;}Object.assign(doc,await api.saveDocument(doc));}
async function transaction(fn){if(busy){toast('Aguarde o salvamento terminar e tente novamente.');return;}busy=true;document.body.setAttribute('aria-busy','true');try{await fn();}catch(error){toast(error.message);}finally{if(user&&!demo){try{globalTotals=(await api.getDashboard()).totals;}catch{globalTotals=null;}}paintTotals();busy=false;document.body.removeAttribute('aria-busy');}}
function showModal(html){stopCamera();$('#modal').innerHTML=html;$('#modal').showModal();}
function closeModal(){stopCamera();$('#modal').close();}
$('#modal').addEventListener('close',stopCamera);
function field(label,id,value='',extra=''){return `<label class="field">${label}<input id="${id}" value="${esc(value)}" ${extra}></label>`;}
function loginView(){
 $('#app').innerHTML=`<div class="login-page"><section class="login-art"><div class="eyebrow">MONDRAGON ASSEMBLY / OPERAÇÕES</div><h1>Cada peça.<br>Cada caixa.<br>Tudo conectado.</h1><p>Da leitura do QR code ao romaneio digital. Mais controle para quem faz acontecer.</p><div class="actions" style="margin-top:35px;color:#bbc3cf;font-size:12px">${icon('scan')} Separação inteligente <span style="margin:0 10px">/</span>${icon('shield')} Rastreabilidade</div></section><section class="login-form"><div class="login-inner"><img src="./logo.png" alt="Mondragon Assembly"><h2>Bem-vindo ao almoxarifado</h2><p>Entre para iniciar sua próxima separação.</p><form id="login-form">${field('E-mail','email','','type="email" autocomplete="username" required placeholder="seu.nome@empresa.com.br"')}${field('Senha','password','','type="password" autocomplete="current-password" required')}<p id="login-error" class="error"></p><button class="primary full" type="submit">Entrar no sistema ${icon('arrow')}</button></form><div class="divider">ou explore o fluxo de teste</div><button class="full" data-action="demo">Abrir demonstração ${icon('arrow')}</button><small>A demonstração usa dados fictícios salvos neste navegador.<br>Nenhum e-mail é enviado neste modo.</small></div></section></div>`;
 $('#login-form').onsubmit=async e=>{e.preventDefault();const button=e.target.querySelector('button');button.disabled=true;$('#login-error').textContent='';try{const session=await api.login($('#email').value,$('#password').value);api.setSession(session);user=session.user;demo=false;historySearch.reset();overviewSearch.reset();boxSearch.reset();physicalFromList=false;membership=await api.getMembership(user.id);managers=isReader()?[]:await api.getManagers();recipients=isReader()?[]:await api.getRecipients();selectedBox=null;await loadDashboard();current=isReader()?null:ownDraft(docs,user.id,demo)?.id;view=isReader()?'overview':'picking';if(current)await refreshDocument(current);await applyBoxRoute();render();}catch(error){user=null;api.setSession(null);$('#login-error').textContent=error.message;}finally{button.disabled=false;}};
}
function render(){
 if(!user){loginView();return;}
 const doc=getDoc(),totals=demo?dashboardTotals(docs):globalTotals;
 const titles={picking:'Separação de peças',history:'Romaneios digitais',settings:'Configurações',overview:'Visão geral',boxes:'Caixas Físicas',physical:'Caixa física',pdf:'Pedidos PDF'};
 const stat=(key)=>totals?Number(totals[key]).toLocaleString('pt-BR'):'—';
 $('#app').innerHTML=`<div class="layout"><aside class="sidebar"><div class="brand"><img class="logo" src="./logo.png" alt="Mondragon Assembly"><small>ALMOXARIFADO DIGITAL</small></div><div class="nav-label">ÁREA DE TRABALHO</div><nav class="nav"><button data-view="overview" class="${view==='overview'?'active':''}">${icon('grid')}Visão geral</button>${isReader()?'':`<button data-view="picking" class="${view==='picking'?'active':''}">${icon('scan')}Separação <span class="count" data-stat="drafts">${stat('drafts')}</span></button>`}<button data-view="boxes" class="${view==='boxes'||view==='physical'&&physicalFromList?'active':''}">${icon('box')}Caixas Físicas</button><button data-view="pdf" class="${view==='pdf'?'active':''}">${icon('file')}Pedidos PDF</button><button data-view="history" class="${view==='history'?'active':''}">${icon('file')}Romaneios</button>${isReader()?'':`<button data-view="settings" class="${view==='settings'?'active':''}">${icon('settings')}Configurações</button>`}</nav><div class="sidebar-bottom"><div class="help">${icon('shield')}<h3 style="margin-top:9px">Do físico ao digital.</h3><p>Mais rastreabilidade.<br>Menos papel. Mais agilidade.</p></div><div class="profile"><span class="avatar">${esc(name().slice(0,2).toUpperCase())}</span><div><strong>${esc(name())}</strong><small>${isReader()?'Perfil: '+profileLabel('reader'):'Almoxarifado'+(demo?' · Demo':'')}</small></div><button title="Sair" aria-label="Sair" class="ghost" data-action="logout">${icon('logout')}</button></div></div></aside><main class="main"><header class="topbar"><div class="crumb">Operações <span>/</span><strong>${titles[view]}</strong></div><div class="top-right"><span class="online"><i class="dot"></i>${demo?'Ambiente de demonstração':'Sessão Supabase'}</span><span class="date">${new Date().toLocaleDateString('pt-BR',{day:'2-digit',month:'long',year:'numeric'})}</span><button class="ghost mobile-brand" data-action="logout">Sair</button></div></header><div class="workspace"><div class="heading"><div><div class="eyebrow">CONTROLE E RASTREABILIDADE</div><h1>${titles[view]}</h1><p>${view==='picking'?'Organize peças, monte caixas e simplifique a entrega.':view==='history'?'Cada entrega registrada, do início ao destino.':view==='settings'?'Defina quem recebe os romaneios da operação.':view==='boxes'?'Consulte caixas em preparação, materiais vinculados e entregas realizadas à Produção.':view==='physical'?'Consulte os materiais associados a esta caixa.':'Uma visão conectada da sua operação.'}</p></div>${view!=='settings'&&!isReader()?`<button class="primary" data-action="new">${icon('plus')} Nova separação</button>`:''}</div>${view!=='settings'&&view!=='boxes'?`<section class="stats"><div class="stat">${icon('scan')}<label>Separações em andamento</label><strong data-stat="drafts">${stat('drafts')}</strong><small>Aguardando conclusão</small></div><div class="stat">${icon('check')}<label>Romaneios confirmados</label><strong data-stat="confirmed">${stat('confirmed')}</strong><small class="positive">Prontos para consulta</small></div><div class="stat">${icon('box')}<label>Peças registradas</label><strong data-stat="units">${stat('units')}</strong><small>Quantidade total de unidades</small></div><div class="stat">${icon('file')}<label>Caixas organizadas</label><strong data-stat="boxes">${stat('boxes')}</strong><small>Em todas as separações</small></div></section>`:''}<div id="page">${view==='pdf'?'':view==='picking'?picking(doc):view==='settings'?settings():view==='boxes'?boxSearchView(boxSearch):view==='physical'&&physicalView?((physicalFromList?'<div class="actions box-search-back"><button data-action="physical-back">← Voltar para Caixas Físicas</button></div>':'')+(physicalView.box.status==='closed'?deliveryStatusView(physicalView.delivery,{admin:isAdmin(),operate:!isReader()}):'')+physicalContentsView(isReader()?{...physicalView,box:{...physicalView.box,can_close:false,can_cancel:false}}:physicalView)):historyView(searchState(),{userId:user?.id,demo,readOnly:isReader()})}</div><footer class="footnote"><span>MONDRAGON ASSEMBLY <span style="margin:0 7px">•</span> Almoxarifado digital</span><span>${demo?'Protótipo · dados locais':'Operação integrada'} / V3.3</span></footer></div></main></div>`;
 if(view==='pdf'&&demo)$('#page').innerHTML='<section class="notice">Entre com uma conta autorizada para importar pedidos PDF e consultar o histórico.</section>';
 if(view==='pdf'&&!demo)mountPdfImports($('#page'),{api,userId:user.id,readOnly:isReader(),admin:isAdmin(),openDocument,toast});
 if(view==='settings')bindSettings();
 if(view==='boxes'){
  bindBoxSearch($('#page'),boxSearch,loadBoxSearch);
  if(!boxSearch.result&&!boxSearch.loading&&!boxSearch.error)void loadBoxSearch();
 }
 if(['history','overview'].includes(view)){bindHistory($('#page'),searchState(),loadHistory);if(!searchState().result&&!searchState().loading&&!searchState().error)void loadHistory();}
 paintTotals();
 if(view==='picking'&&!selectedBox&&canEditPicking(doc)){
 bindInvoiceBatch(doc);
  const scanForm=$('#scan-form'),scanCode=$('#scan-code'),project=$('#project'),station=$('#station');
  if(scanForm&&scanCode)scanForm.onsubmit=e=>{e.preventDefault();const code=scanCode.value;transaction(async()=>{await editableDocument();await refreshDocument(current);itemModal({...parseQR(code),source:'QR'});});};
  if(project)project.onchange=()=>updateMetadata();
  if(station)station.onchange=()=>updateMetadata();
 }
}
function picking(doc){
 if(doc?.status==='cancelled')return cancellationNotice(doc)+documentView(doc,false,true);
 const cancelBar=canCancelPicking(doc,user?.id,membership?.role,demo)?'<div class="actions no-print"><button class="danger" data-action="cancel-picking">Cancelar separação</button></div>':'';
 return cancelBar+pickingContent(doc);
}
function pickingContent(doc){
 if(doc?.import_state==='pending'||doc?.import_state==='cancelled')return '<section class="notice"><strong>'+ (doc.import_state==='cancelled'?'Importação cancelada':'Origem PDF — Pendente de início')+'</strong><p>Projeto '+esc(doc.project)+' · Estação '+esc(doc.station)+'</p>'+(!isReader()&&doc.status==='draft'&&doc.import_state==='pending'&&(mine(doc)||isAdmin())?'<button class="primary" data-action="pdf-start">'+(mine(doc)?'Iniciar separação':'Assumir e iniciar separação')+'</button>':'')+'</section>'+(pdfStartNotice?.targetId===doc.id?'<section class="notice" role="alert"><p>'+esc(pdfStartNotice.message)+'</p><button data-action="pdf-open-active">Abrir separação em andamento</button><p>O pedido PDF permanece pendente. Após concluir a separação ativa, retorne a esta consulta e tente iniciar novamente.</p></section>':'')+documentView(doc,false,true);
 if(doc&&selectedBox)return boxContents(doc,selectedBox);
 if(isReader())return doc?(doc.status==='draft'?'<div class="notice"><strong>Separação em andamento — Somente consulta</strong><p>Os materiais registrados ainda podem ser alterados pelo almoxarife responsável. Esta separação não representa um romaneio confirmado.</p></div>':'')+documentView(doc,false,true):historyView(overviewSearch,{userId:user?.id,readOnly:true});
 if(doc&&!mine(doc))return '<div class="notice"><strong>Separação de outro usuário · Somente leitura</strong><p>Responsável: '+esc(doc.responsible)+'</p><p>'+esc(operationMessage('Esta separação pertence a outro usuário.'))+'</p></div>'+documentView(doc,false,true);
 if(!doc)return `<section class="card"><div class="empty">${icon('scan')}<h2>Uma nova separação começa aqui</h2><p>Inicie uma separação e leia o QR code da primeira peça.</p><button class="primary" data-action="new" style="margin-top:20px">${icon('plus')} Iniciar separação</button></div></section>${history(true,true)}`;
 if(doc.status==='confirmed')return documentView(doc);
 if(!canEditPicking(doc))return documentView(doc,false,true);
 const inconsistent=destinationIssues(doc).length;const locked=(doc.items.length||doc.boxes.some(b=>b.physical_box_id))?' readonly aria-readonly="true"':'';
 return (inconsistent?'<div class="notice" role="alert"><strong>Rascunho com destinos inconsistentes: '+inconsistent+' item(ns).</strong><p>Novas inclusões e confirmação estão bloqueadas. Solicite a regularização controlada dos itens; nenhum dado foi corrigido automaticamente.</p></div>':'')+`<div class="content-grid"><div><section class="card"><div class="card-head"><div><h2>Separação <span style="color:#8e94a0;font-weight:500">#${pad(doc.number)}</span></h2><p>Iniciada em ${fmt(doc.created_at)} · ${esc(doc.responsible)} · Minha separação</p></div><span class="badge"><i class="dot" style="background:#d6a849"></i>Em andamento</span></div><div class="steps"><span class="step active"><b>1</b> Separar peças</span><span class="step-line"></span><span class="step ${doc.items.length?'active':''}"><b>2</b> Organizar caixas</span><span class="step-line"></span><span class="step"><b>3</b> Confirmar romaneio</span></div><div class="card-body"><div class="fields">${field('Projeto de referência','project',doc.project,'placeholder="Definido na primeira peça" maxlength="120"'+locked)}${field('Estação de referência','station',doc.station,'placeholder="Definida na primeira peça" maxlength="120"'+locked)}</div><p id="project-manager-hint" class="muted" style="font-size:12px">${esc(managerText(doc))}</p><form class="scanner" id="scan-form"><div class="scan-title">${icon('scan')} Leitura de peça</div><p>Bipe o QR code com o leitor ou use a câmera do dispositivo.</p><div class="scan-row"><input id="scan-code" ${inconsistent?'disabled':''} aria-label="Conteúdo do QR code" placeholder="Aguardando leitura do QR code..." autocomplete="off" required><button type="button" data-action="camera" ${inconsistent?'disabled':''} aria-label="Ler com a câmera" title="Ler com a câmera">${icon('camera')}</button><button class="primary" ${inconsistent?'disabled':''}>${icon('plus')} Adicionar</button></div><button type="button" data-action="manual-item" ${inconsistent?'disabled':''}>Digitar código</button><small>${demo?'Teste o formato da etiqueta em “QR de exemplo”.':'Aceita BMA/BPZ simples ou QR estruturado. Confirme os dados antes de adicionar.'} ${demo?'<button type="button" class="ghost" style="font-size:10px;padding:0 3px;color:#b64750" data-action="sample">QR de exemplo ↗</button>':''}</small></form>${invoiceBatchView(doc.items.length)}${doc.items.length?'<div class="supplier-batch no-print"><button type="button" data-action="supplier-batch">Preencher fornecedor em lote</button><small>Utiliza a seleção da tabela</small></div>':''}<div class="table-title"><h3>Itens separados <span>${doc.items.length}</span></h3><small style="font-size:10px">${icon('check').replace('<svg','<svg style="width:12px;height:12px;vertical-align:middle"')} ${demo?'Salvos neste navegador':'Salvos no Supabase'}</small></div><div class="table-wrap"><table><thead><tr>${doc.items.length?'<th><input type="checkbox" id="invoice-select-all" aria-label="Selecionar todos os itens"></th>':''}<th>Código da peça</th><th>Projeto / estação</th><th>Qtd.</th><th>Nota Fiscal</th><th>Pedido / item</th><th>Caixa</th><th>Leitura</th><th></th></tr></thead><tbody>${doc.items.map(i=>`<tr><td><input type="checkbox" data-invoice-item value="${esc(i.id)}" aria-label="Selecionar ${esc(i.code)}"></td><td class="code">${esc(i.code)}<small class="item-metadata">Fornecedor: ${esc(supplierLabel(i))}${i.description?'<br>'+esc(i.description):''}${i.manufacturer_reference?'<br>Ref. fabricação / BP: '+esc(i.manufacturer_reference):''}</small>${i.source?'<small class="item-source">'+esc(i.source)+'</small>':''}</td><td>${esc(i.project)}<br><small>${esc(i.station)}</small></td><td><strong>${formatQty(i.qty)}</strong> <small>un.</small></td><td>${esc(i.invoice_number||'—')}</td><td>${esc(i.source_order||i.purchase_order||'—')}<br><small>${i.purchase_order_item?'Item '+esc(i.purchase_order_item):'—'}</small></td><td><span class="badge gray">${esc(volumeName(doc.boxes.find(b=>b.id===i.box)))}</span></td><td style="color:#989da7">${new Date(i.scanned_at).toLocaleTimeString('pt-BR',{hour:'2-digit',minute:'2-digit'})}</td><td><button class="icon-btn" aria-label="Editar ${esc(i.code)}" title="Editar ou mover item" data-action="edit-item" data-id="${i.id}">${icon('edit')}</button><button class="icon-btn" aria-label="Remover ${esc(i.code)}" data-action="delete-item" data-id="${i.id}" ${i.source==='PDF'?'disabled title="Item PDF protegido. Use o fluxo documental autorizado."':''}>${icon('trash')}</button></td></tr>`).join('')}</tbody></table>${!doc.items.length?'<div class="empty">Nenhuma peça adicionada.<p>Os itens lidos aparecerão aqui.</p></div>':''}</div><div class="table-bottom"><span>${doc.items.length} registros nesta separação</span><span><strong>${formatQty(totalQty(doc.items))}</strong> unidades no total</span></div></div><div class="card-footer"><span>${icon('shield').replace('<svg','<svg style="width:13px;height:13px;vertical-align:middle"')} Cada leitura registra data, hora e responsável.</span><button class="primary" data-action="review" ${inconsistent?'disabled':''}>Revisar romaneio ${icon('arrow')}</button></div></section></div><aside class="right-column"><section class="card"><div class="card-head"><h2>Caixas da separação</h2><span class="badge gray">${doc.boxes.length}</span></div><div class="card-body">${doc.boxes.map((b,index)=>`<div class="box-card ${index===0?'active':''}"><span class="box-icon">${icon('box')}</span><div><strong>${esc(volumeName(b))}</strong><small>${doc.items.filter(i=>i.box===b.id).length} itens · ${formatQty(totalQty(doc.items.filter(i=>i.box===b.id)))} unidades</small></div>${b.physical_box_id?'<button type="button" class="ghost" data-action="physical-view" data-id="'+esc(b.physical_box_id)+'">Consultar física</button>':''}${doc.project&&doc.station?'<button type="button" class="ghost" data-action="physical-picker" data-id="'+esc(b.id)+'">'+(b.physical_box_id?'Trocar caixa física':'Vincular caixa física')+'</button>':''}<button title="Gerar etiqueta" aria-label="Etiqueta ${esc(b.name)}" data-action="label" data-id="${b.id}">${icon('file')}</button><button title="Editar caixa" aria-label="Editar ${esc(b.name)}" data-action="edit-box" data-id="${b.id}">${icon('edit')}</button></div>`).join('')}<button class="add-box" data-action="add-box">${icon('plus')} Adicionar caixa</button></div></section><section class="card"><div class="card-head"><h2>Resumo da operação</h2></div><div class="card-body"><div class="summary-row"><span>Responsável</span><strong>${esc(doc.responsible)}</strong></div><div class="summary-row"><span>Projeto</span><strong>${esc(doc.project||'A definir')}</strong></div><div class="summary-row"><span>Estação</span><strong>${esc(doc.station||'A definir')}</strong></div><div class="summary-row"><span>Total de volumes</span><strong>${doc.boxes.length.toString().padStart(2,'0')}</strong></div><div class="callout"><strong>${icon('mail')} Todos na mesma página</strong>Após a confirmação, o romaneio é destinado ao PCP, gestor e almoxarifado.${demo?'<br><b>Envio simulado nesta demonstração.</b>':''}</div></div></section></aside></div>`;
}
function history(all=false,ownOnly=false){const rows=docs.filter(d=>(all||d.status==='confirmed')&&(!ownOnly||(d.status==='draft'&&mine(d)))).map(d=>({...d,...documentSummary(d)}));return `<section class="card"><div class="card-head"><h2>${ownOnly?'Minhas separações em andamento':all?'Todas as separações':'Histórico de romaneios'}</h2><span class="badge gray">${rows.length} registros</span></div>${rows.map(d=>`<div class="list-item"><div><strong>Separação #${pad(d.number)} · ${esc(d.project||'Projeto a definir')}</strong><p>${esc(d.station||'Estação a definir')} · ${d.item_count} itens · ${d.box_count} caixas · Responsável: ${esc(d.responsible)}</p><small>Abertura: ${fmt(d.created_at)}</small>${d.status==='draft'?'<p><span class="badge '+(mine(d)?'green':'gray')+'">'+(mine(d)?'Minha separação':'Separação de outro usuário · Somente consulta')+'</span></p>':''}</div><div class="actions"><span class="badge ${d.status==='confirmed'?'green':''}">${d.status==='confirmed'?'Confirmado':'Em andamento'}</span><button data-action="open" data-id="${d.id}">${d.status==='draft'&&mine(d)?'Continuar':'Consultar'} ${icon('arrow')}</button></div></div>`).join('')||'<div class="empty">Nenhum registro encontrado.</div>'}</section>`;}
function documentView(doc,preview=false,readOnly=false){return (doc.status==='confirmed'?'<div class="actions no-print"><button data-action="physical-document-links">Vínculos físicos e regularizações</button></div>':'')+`<section class="card"><div class="document"><div class="document-header"><img src="./logo.png" alt="Mondragon Assembly"><div><div class="eyebrow">${readOnly?'CONSULTA · SOMENTE LEITURA':preview?'REVISÃO':'ROMANEIO DIGITAL'}</div><h2>Separação #${pad(doc.number)}</h2></div></div><div class="document-meta"><div><small>Projeto de referência</small><strong>${esc(doc.project)}</strong></div><div><small>Estação de referência</small><strong>${esc(doc.station)}</strong></div><div><small>Responsável</small><strong>${esc(doc.responsible)}</strong></div><div><small>${doc.status==='cancelled'?'Cancelamento':preview||(readOnly&&doc.status==='draft')?'Início':'Confirmação'}</small><strong>${fmt(doc.cancelled_at||doc.confirmed_at||doc.created_at)}</strong></div><div><small>Itens / unidades</small><strong>${doc.items.length} / ${formatQty(totalQty(doc.items))}</strong></div><div><small>Volumes</small><strong>${doc.boxes.length} caixas</strong></div></div><p>${esc(supplierSummary(doc.items))}</p>${doc.boxes.map((box,index)=>`<section class="box-section"><h3>${esc(volumeName(box))} <span class="muted">· Caixa ${String(index+1).padStart(2,'0')}/${String(doc.boxes.length).padStart(2,'0')}</span> ${!preview&&doc.status!=='cancelled'?'<button class="no-print" data-action="label" data-id="'+box.id+'">Gerar etiqueta</button>':''}</h3><div class="table-wrap"><table><thead><tr><th>Código BMA/BPZ</th><th>Projeto</th><th>Estação</th><th>Qtd.</th><th>Nota Fiscal</th><th>Pedido</th><th>Item do pedido</th><th>Data/hora</th><th>Almoxarife</th></tr></thead><tbody>${doc.items.filter(i=>i.box===box.id).map(i=>`<tr><td class="code">${esc(i.code)}<small class="item-metadata">Fornecedor: ${esc(supplierLabel(i))}${i.description?'<br>'+esc(i.description):''}${i.manufacturer_reference?'<br>Ref. fabricação / BP: '+esc(i.manufacturer_reference):''}</small></td><td>${esc(i.project)}</td><td>${esc(i.station)}</td><td>${formatQty(i.qty)}</td><td>${esc(i.invoice_number||'—')}</td><td>${esc(i.source_order||i.purchase_order||'—')}</td><td>${esc(i.purchase_order_item||'—')}</td><td>${fmt(i.scanned_at)}</td><td>${esc(i.operator)}</td></tr>`).join('')}</tbody></table></div></section>`).join('')}</div>${!preview&&doc.email_recipients?`<div class="card-body"><p class="no-print">Material Elétrico: <strong>${doc.material_eletrico?'Sim':'Não'}</strong></p><h3>Destinatários confirmados</h3><p>${doc.email_recipients.map(esc).join('; ')}</p>${doc.recipient_snapshot?.cc?.length?`<p class="no-print">Elétrica — CC: ${doc.recipient_snapshot.cc.map(esc).join('; ')}</p>`:''}<p>${doc.email_delivery_state==='uncertain'?'Resultado do envio incerto: conferir Enviados antes de nova tentativa.':''}</p></div>`:''}<div class="card-footer no-print"><span>${readOnly?(doc.status==='confirmed'?'E-mail: '+esc(deliveryEmailLabel(doc.email_delivery_state||doc.email_status)||'Aguardando envio'):'Separação de '+esc(doc.responsible)+' · Somente leitura'):preview?'Confira todas as caixas. Após confirmar, o romaneio fica bloqueado para edição.':demo?'Demonstração: nenhum e-mail real foi enviado.':`E-mail: ${doc.email_status==='sent'?'enviado':doc.email_status==='failed'?'falhou; tente novamente':'aguardando envio'}`}</span><div class="actions">${readOnly?'<button data-action="download">Baixar CSV</button><button data-action="pdf-download">Baixar PDF</button><button data-action="print">Imprimir / PDF</button>'+(isReader()?'<button data-view="overview">Voltar à Visão geral</button>':'<button data-action="my-pickings">Voltar às minhas separações</button>'):preview?'<button data-action="back">Voltar e editar</button><button class="primary" data-action="confirm">Confirmar romaneio</button>':`<button data-action="download">${icon('download')} Baixar CSV</button><button data-action="pdf-download">Baixar PDF</button><button data-action="print">Imprimir / PDF</button>${!demo&&doc.email_status!=='sent'&&!['sending','uncertain'].includes(doc.email_delivery_state)?'<button class="primary" data-action="send">Enviar e-mail</button>':''}${!demo&&isAdmin()&&['sending','uncertain'].includes(doc.email_delivery_state)?'<button data-action="reconcile">Conferir envio incerto</button>':''}`}</div></div></section>`;}
async function cancelPickingModal(){
 if(!demo)await refreshDocument(current);const doc=getDoc();
 if(!canCancelPicking(doc,user?.id,membership?.role,demo)){toast('Esta separação não pode ser cancelada por este usuário.');return;}
 showModal(cancellationForm(doc));bindCancellation($('#cancellation-form'),{doc,api,userId:user?.id||'demo',demo,onComplete:async result=>{closeModal();store();if(!demo){await loadDashboard();await refreshDocument(doc.id);}historySearch.reset();overviewSearch.reset();current=doc.id;view='picking';selectedBox=null;render();toast('Separação #'+pad(doc.number)+' cancelada com sucesso. O histórico foi preservado.'+(doc.import_state?' As alocações documentais desta separação foram liberadas.':''));}});
}
async function startPicking(){
 if(busy||isReader())return;
 if(!demo)await loadDashboard();
 const previous=ownDraft(docs,user?.id,demo);
 if(previous){showModal('<h2>Você já possui uma separação em andamento.</h2><p>Separação #'+pad(previous.number)+'</p><div class="dialog-actions"><button data-action="close">Voltar</button><button id="continue-previous">Continuar separação</button><button class="danger" id="cancel-previous">Cancelar separação anterior</button></div>');$('#continue-previous').onclick=async()=>{closeModal();await openDocument(previous.id);};$('#cancel-previous').onclick=async()=>{closeModal();await openDocument(previous.id);await cancelPickingModal();};return;}
 const buttons=[...(document.querySelectorAll?.('[data-action="new"]')||[])];
 for(const button of buttons){button.disabled=true;button.setAttribute('aria-busy','true');}
 try{
  await transaction(async()=>{
   let doc;
   if(demo){
    doc={id:crypto.randomUUID(),number:Math.max(146,...docs.map(d=>d.number))+1,project:'',station:'',
     status:'draft',created_at:new Date().toISOString(),items:[],boxes:[{id:crypto.randomUUID(),name:'Caixa 01'}],
     responsible:name(),email_status:'demo'};
   }else doc=await api.createDocument('','');
   docs.unshift(doc);current=doc.id;selectedBox=null;physicalView=null;view='picking';historyReplace();store();render();
   $('#scan-code')?.focus();
  });
 }finally{
  for(const button of buttons){button.disabled=false;button.removeAttribute('aria-busy');}
 }
}
async function saveDraftChange(doc,changes){
 const next={...doc,...changes};
 await persist(next);
 Object.assign(doc,next);
 store();
}
function bindInvoiceBatch(doc){
 const root=$('#invoice-batch');
 if(!root)return;
 const selected=()=>[...document.querySelectorAll('[data-invoice-item]:checked')].map(el=>el.value);
 const sync=()=>{
  const count=selected().length;
  $('#invoice-count').textContent=count+' item(ns) selecionado(s)';
  $('#invoice-selected').textContent='Aplicar aos selecionados ('+count+')';
  $('#invoice-clear').textContent='Limpar NF dos selecionados ('+count+')';
  $('#invoice-select-all').checked=count===doc.items.length;
  $('#invoice-select-all').indeterminate=count>0&&count<doc.items.length;
 };
 $('#invoice-select-all').onchange=e=>{
  for(const el of document.querySelectorAll('[data-invoice-item]'))el.checked=e.target.checked;
  sync();
 };
 for(const el of document.querySelectorAll('[data-invoice-item]'))el.onchange=sync;
 const apply=(all,clear)=>transaction(async()=>{
  assertEditable(doc,user?.id,demo,membership?.role??null);
  if(doc.id!==current||view!=='picking')throw new Error('Reabra o romaneio antes de alterar a Nota Fiscal.');
  const change=planInvoice(doc.items,selected(),$('#batch-invoice').value,{all,clear});
  if(!change.count){toast('Nenhuma Nota Fiscal precisa ser alterada.');return;}
  if((clear||change.overwrites)&&!window.confirm(clear?
    'Limpar a Nota Fiscal de '+change.count+' item(ns) deste romaneio?':
    'Atualizar '+change.count+' item(ns)? '+change.overwrites+' Nota(s) Fiscal(is) já preenchida(s) serão substituídas.'))return;
  await saveDraftChange(doc,{items:change.items});render();toast('Nota Fiscal atualizada em '+change.count+' item(ns).');
 });
 $('#invoice-all').onclick=()=>apply(true,false);
 $('#invoice-selected').onclick=()=>apply(false,false);
 $('#invoice-clear').onclick=()=>apply(false,true);
}
function checkDemoPhysical(doc){
 const linked=doc.boxes.filter(b=>b.physical_box_id).map(volume=>{
  const box=demoPhysicalBoxes.find(b=>b.id===volume.physical_box_id);
  if(!box)throw new Error('Caixa física não encontrada.');
  assertPhysicalDestination(box,doc);
  return {box,volume};
 });
 for(const {box,volume} of linked){
  if(box.status==='available'&&doc.items.some(i=>i.box===volume.id)){box.status='in_use';box.updated_at=new Date().toISOString();}
 }
}
async function getPhysicalContents(id){
 if(!demo){
  const result=await api.getPhysicalBox(id);
  if(result.box.status==='closed')result.delivery=await api.getBoxDelivery(id);
  return result;
 }
 const box=demoPhysicalBoxes.find(b=>b.id===id);
 if(!box)throw new Error('Caixa física não encontrada nesta demonstração.');
 return {...demoPhysicalContents(box,docs),delivery:box.delivery};
}
async function openPhysical(id){
 const result=await getPhysicalContents(id);
 physicalView=result;selectedBox=null;view='physical';
 window.history.replaceState(null,'',physicalBoxLink(location.href,id,demo));
 render();
}
async function physicalPicker(volumeId){
 await editableDocument(current);
 const doc=getDoc(),volume=doc.boxes.find(b=>b.id===volumeId);
 if(!volume)throw new Error('Volume não encontrado.');
 if(!doc.project||!doc.station)throw new Error('Defina projeto e estação antes de vincular uma caixa física.');
 const state={docId:doc.id,volumeId,boxes:[]};
 activeBoxPicker=state;
 showModal('<h2>Caixa física · '+esc(volume.name)+'</h2><p>Projeto '+esc(doc.project)+' · Estação '+esc(doc.station)+'</p>'+
  '<form id="physical-search">'+field('Pesquisar pelo código ou nome','physical-query','','maxlength="60"')+'<button>Pesquisar</button></form>'+
  '<div id="physical-options" aria-live="polite">Carregando caixas compatíveis…</div>'+
  '<form id="physical-create">'+field('Identificação da nova caixa física','physical-name','','required maxlength="60"')+'<button>Cadastrar caixa física</button></form>'+
  '<p id="physical-picker-status" aria-live="polite"></p><div id="physical-preview"></div><div class="dialog-actions">'+
  (volume.physical_box_id?'<button type="button" data-action="physical-unlink">Desvincular caixa física</button>':'')+
  '<button type="button" data-action="close">Voltar</button></div>');
 const load=async(search='')=>{
  const term=search.trim().toLowerCase();
  const boxes=demo?demoPhysicalBoxes.filter(b=>b.project===doc.project&&b.station===doc.station&&['available','in_use'].includes(b.status)&&
   (!term||b.code.toLowerCase().includes(term)||b.name.toLowerCase().includes(term))):await api.listPhysicalBoxes(doc.project,doc.station,search);
  state.boxes=boxes.filter(b=>!doc.boxes.some(v=>v.id!==volumeId&&v.physical_box_id===b.id));
  $('#physical-options').innerHTML=physicalListView(state.boxes);
 };
 $('#physical-search').onsubmit=e=>{e.preventDefault();transaction(()=>load($('#physical-query').value));};
 if(!demo){
  const form=$('#physical-create');form.insertAdjacentHTML('beforeend','<label><input type="checkbox" name="bind" checked style="width:auto"> Cadastrar e vincular caixa física ao volume (operação única)</label><p>Desmarque para cadastrar antecipadamente uma caixa vazia.</p><div data-similar></div><label><input type="checkbox" name="duplicate" style="width:auto"> Cadastrar deliberadamente outra caixa semelhante</label><label class="field">Justificativa para novo cadastro semelhante<textarea name="reason" minlength="10" maxlength="500"></textarea></label><p role="status" data-intent-status></p><button type="button" data-intent-recover hidden>Consultar resultado</button>');
  form.querySelector('button').type='submit';form.querySelector('button').textContent='Conferir cadastro e vínculo';
  const module=await import('./physical-management.js?v=3.3.20261207');
  module.bindPhysicalCreation(form,{doc,volumeId,api,userId:user.id,onSimilar:boxes=>{for(const b of boxes)if(!state.boxes.some(x=>x.id===b.id))state.boxes.push(b);},onComplete:async result=>{await refreshDocument(doc.id);closeModal();render();toast(result.bound?'Caixa cadastrada e vinculada com sucesso.':'Caixa vazia cadastrada para utilização futura.');}});
  await load();return;
 }
 let creation;
 $('#physical-create').onsubmit=e=>{
  e.preventDefault();
  transaction(async()=>{
   const boxName=$('#physical-name').value.trim();
   if(!boxName||boxName.length>60)throw new Error('Informe uma identificação de caixa de até 60 caracteres.');
   if(creation?.name!==boxName)creation={id:crypto.randomUUID(),name:boxName};
   let created;
   if(demo){
    created=demoPhysicalBoxes.find(b=>b.id===creation.id);
    if(!created){
     const time=new Date().toISOString();
     created={id:creation.id,code:'CX-'+pad(demoPhysicalBoxes.length+1),project:doc.project,station:doc.station,
      name:boxName,status:'available',created_at:time,updated_at:time,created_by:user?.email};
     demoPhysicalBoxes.push(created);store();
    }
   }else created=await api.createPhysicalBox(doc.id,creation.id,boxName);
   $('#physical-query').value=created.code;await load(created.code);
   $('#physical-picker-status').textContent='Caixa '+created.code+' cadastrada. Vincule-a para associar os itens deste volume.';
   $('#physical-name').value='';creation=null;
  });
 };
 await load();
}
async function physicalAction(action,id){
 if(action==='physical-document-links'){
  if(demo){toast('Regularizações disponíveis no ambiente autenticado.');return;}
  const doc=getDoc();if(!doc||doc.status!=='confirmed')return;
  const module=await import('./physical-management.js?v=3.3.20261207');
  return module.openDocumentPhysicalLinks(doc,{api,showModal,admin:isAdmin(),userId:user.id,toast,onComplete:async()=>{closeModal();await refreshDocument(doc.id);boxSearch.result=null;render();toast('Regularização registrada. Romaneio original preservado.');}});
 }
 if(action==='physical-cancel'&&physicalView){
  if(demo)throw new Error('Cancelamento de caixa física disponível no ambiente autenticado.');
  const module=await import('./physical-management.js?v=3.3.20261207');
  return module.bindBoxCancellation(physicalView,{api,showModal,userId:user.id,onComplete:async()=>{const id=physicalView.box.id;closeModal();await openPhysical(id);boxSearch.result=null;toast('Caixa física cancelada com sucesso. Seu histórico foi preservado. Retire ou inutilize a etiqueta física.');}});
 }
 if(action==='physical-picker')return physicalPicker(id);
 if(action==='physical-view'){physicalFromList=view==='boxes';await openPhysical(id);if($('#modal').open)closeModal();return;}
 if(action==='physical-label'&&physicalView)return showPermanentLabel(physicalView.box);
 if(action==='physical-close'&&physicalView)return reviewBoxDelivery(physicalView.box.id);
 if(action==='physical-receipt'&&physicalView?.delivery){
  showModal(deliveryReceiptView(physicalView.delivery)+'<div class="dialog-actions">'+
   '<button data-action="close">Fechar</button><button class="primary" data-action="physical-print">Imprimir / Salvar PDF</button></div>');
  return;
 }
 if(action==='physical-print'){window.print();return;}
 if(action==='physical-refresh'&&physicalView)return openPhysical(physicalView.box.id);
 if(action==='physical-send'&&physicalView)return notifyBoxDelivery(physicalView.box.id);
 if(action==='physical-resend'&&physicalView?.delivery)return confirmBoxResend(physicalView.delivery);
 if(action==='physical-reconcile'&&physicalView?.delivery)return reconcileBoxDelivery(physicalView.box.id);
 const picker=activeBoxPicker,doc=getDoc();
 if(!picker||!$('#modal').open||picker.docId!==current||!doc)return;
 if(action==='physical-consult'){
  const result=await getPhysicalContents(id);
  $('#physical-preview').innerHTML=physicalContentsView(result,{compact:true})+
   '<button type="button" data-action="physical-view" data-id="'+esc(id)+'">Abrir consulta completa</button>';
  return;
 }
 if(action==='physical-select'||action==='physical-unlink'){
  const box=action==='physical-select'?picker.boxes.find(b=>b.id===id):null;
  if(action==='physical-select'&&!box)throw new Error('Pesquise novamente as caixas disponíveis.');
  const volume=doc.boxes.find(b=>b.id===picker.volumeId);
  if(!volume)throw new Error('Volume não encontrado.');
  if((volume.physical_box_id||null)===(box?.id||null)){closeModal();return;}
  const occupied=doc.items.filter(i=>i.box===volume.id).length;
  if(occupied&&!window.confirm('Atualizar o vínculo físico de '+occupied+' item(ns) deste volume?'))return;
  await saveDraftChange(doc,{boxes:bindVolume(doc,volume.id,box)});
  closeModal();render();toast(box?'Vínculo com '+box.code+' salvo.':'Caixa física desvinculada.');
 }
}
async function reviewBoxDelivery(id,reason=null,notes){
 const draftKey=(user?.id||'demo')+'|'+id;
 const draft=boxDeliveryDrafts.get(draftKey)||{choices:emptyBoxChoices(),notes:''};
 notes=notes??draft.notes;boxDeliveryDrafts.set(draftKey,draft);
 let review;
 if(demo){
  const snapshot=await getPhysicalContents(id);
  if(snapshot.documents.some(doc=>doc.status!=='confirmed'))throw new Error('Conclua ou desvincule os rascunhos antes de fechar a caixa.');
  if(!snapshot.items.length)throw new Error('A caixa precisa ter materiais registrados.');
  snapshot.box={...snapshot.box,status:'closed',can_close:false};
  for(const manifest of snapshot.documents){
   const doc=docs.find(entry=>entry.id===manifest.id);
   const items=snapshot.items.filter(item=>item.document_id===manifest.id);
   Object.assign(manifest,{responsible:doc.responsible,confirmed_at:doc.confirmed_at,item_count:items.length,total_units:totalQty(items)});
  }
  review={snapshot,closed_by_name:name()};
 }else{
  try{review=await api.previewBoxDelivery(id,reason,emptyBoxChoices());}
  catch(error){
   if(error.code!=='P4221'||!isAdmin())throw error;
   showModal('<h2>Projeto sem gestor ativo</h2><p>Registre uma justificativa para conferir a entrega sem o gestor.</p>'+
    '<form id="delivery-exception"><label class="field">Justificativa<textarea required minlength="10" maxlength="500"></textarea></label>'+
    '<div class="dialog-actions"><button type="button" data-action="close">Cancelar</button><button class="primary">Conferir entrega</button></div></form>');
   $('#delivery-exception').onsubmit=e=>{
    e.preventDefault();
    const note=e.target.querySelector('textarea').value.trim();
    transaction(async()=>{closeModal();await reviewBoxDelivery(id,note,notes);});
   };
   return;
  }
 }
 const {snapshot,closed_by_name,recipient_snapshot}=review;
 showModal('<h2>Confirmar entrega da caixa à Produção</h2>'+
  '<p>Confirme que os materiais relacionados estão na caixa física e que ela será entregue à Produção. Após o fechamento, a caixa não poderá receber novas separações.</p>'+
  '<p>Responsável: <strong>'+esc(closed_by_name)+'</strong>. O servidor registra a data e a hora na confirmação.</p>'+
  physicalContentsView({...snapshot,box:{...snapshot.box,status:physicalView.box.status}},{compact:true,receipt:true})+
  (recipient_snapshot?'<h3>Destinatários obrigatórios</h3><ul>'+recipient_snapshot.roles.map(r=>'<li>'+esc(r.role)+' · '+esc(r.email)+'</li>').join('')+'</ul>'+
   (reason?'<p>Exceção administrativa: '+esc(reason)+'</p>':''):'<p>Demonstração local.</p>')+
  '<form id="delivery-confirm">'+boxRecipientControls(draft.choices)+'<label class="field">Observações da entrega (opcional)<textarea rows="4" maxlength="2000" placeholder="Informe orientações, pendências ou informações relevantes sobre a entrega desta caixa."></textarea></label><div class="dialog-actions"><button type="button" data-action="close">Cancelar</button>'+
  '<button class="primary" data-delivery-confirm disabled>Confirmar fechamento e entrega</button></div></form>');
 $('#delivery-confirm textarea[maxlength="2000"]').value=notes;
 $('#delivery-confirm textarea[maxlength="2000"]').oninput=e=>{draft.notes=e.target.value;};
 const approvedRecipients=bindBoxRecipientControls($('#delivery-confirm'),{choices:draft.choices,
  load:async choices=>{
   const next=demo?{...review,...demoBoxRecipients(snapshot.box.project,recipients,managers,choices)}:await api.previewBoxDelivery(id,reason,choices);
   if(JSON.stringify(next.snapshot)!==JSON.stringify(snapshot))throw new Error('Os materiais da caixa mudaram. Feche esta revisão e confira a caixa novamente.');
   return next;
  },
  onChange:choices=>{draft.choices=choices;}});
 $('#delivery-confirm').onsubmit=e=>{
  e.preventDefault();
  const observations=e.target.querySelector('textarea[maxlength="2000"]').value;
  const approval=approvedRecipients();if(!approval){toast('Confira os destinatários antes de confirmar.');return;}
  transaction(async()=>{
   let created=false;
   try{
    if(demo){
     const target=demoPhysicalBoxes.find(box=>box.id===id);
     target.status='closed';target.updated_at=new Date().toISOString();
     target.delivery={snapshot,closed_by_name,closed_at:target.updated_at,observations,recipient_snapshot:approval.result.recipient_snapshot};
     store();
    }else ({created}=await api.closePhysicalBox(id,approval.result,reason,observations,approval.choices));
   }catch(error){
    if(error.code==='P4091'){closeModal();await reviewBoxDelivery(id,reason,observations);}
    throw error;
   }
   closeModal();
   boxDeliveryDrafts.delete(draftKey);
   if(created)await notifyBoxDelivery(id);
   else await openPhysical(id);
  });
 };
}
async function notifyBoxDelivery(id,resend){
 try{
  const result=await api.sendBoxDelivery(id,resend);
  toast(result.state==='sent'?'E-mail aceito pelo Gmail.':'Consulte o estado do e-mail na caixa.');
 }catch(error){toast(error.message);}
 await openPhysical(id);
}
function confirmBoxResend(delivery){
 const {box}=delivery.snapshot;
 const date=value=>new Date(value).toLocaleString('pt-BR',{timeZone:'America/Sao_Paulo'});
 const resend={requestId:crypto.randomUUID(),expectedAttempt:delivery.last_attempt_id};
 showModal('<h2>Reenviar comprovante de entrega</h2><p>'+esc(box.code)+' · Projeto '+esc(box.project)+' · Estação '+esc(box.station)+'</p>'+
  '<p>Entrega original em '+esc(date(delivery.closed_at))+' · '+esc(delivery.closed_by_name)+'</p>'+
  '<p>Destinatários originais: '+delivery.recipient_snapshot.emails.map(esc).join(', ')+'</p>'+
  '<p>Último envio: aceito pelo Gmail'+(delivery.last_sent_at?' em '+esc(date(delivery.last_sent_at)):'')+'.</p>'+
  '<p>Será enviada uma nova cópia do comprovante original. A data e a hora de entrega permanecerão inalteradas.</p>'+
  '<form id="delivery-resend"><div class="dialog-actions"><button type="button" data-action="close">Cancelar</button>'+
  '<button class="primary">Confirmar reenvio</button></div></form>');
 $('#delivery-resend').onsubmit=e=>{e.preventDefault();transaction(async()=>{closeModal();await notifyBoxDelivery(box.id,resend);});};
}
function reconcileBoxDelivery(id){
 showModal('<h2>Conferir resultado no Gmail</h2><p>Consulte a pasta Enviados e confirme o resultado antes de liberar nova tentativa.</p>'+
  '<form id="delivery-reconcile"><label class="field">Resultado<select required><option value="">Selecione</option>'+
  '<option value="sent">Envio confirmado</option><option value="failed">Confirmado que o e-mail não foi enviado</option></select></label>'+
  '<label class="field">Justificativa<textarea required minlength="10" maxlength="500"></textarea></label>'+
  '<div class="dialog-actions"><button type="button" data-action="close">Cancelar</button><button class="primary">Registrar conferência</button></div></form>');
 $('#delivery-reconcile').onsubmit=e=>{
  e.preventDefault();
  const sent=e.target.querySelector('select').value==='sent';
  const note=e.target.querySelector('textarea').value;
  transaction(async()=>{await api.reconcileBoxDelivery(id,sent,note);closeModal();await openPhysical(id);});
 };
}
function showPermanentLabel(box){
 if(box.status==='cancelled')throw new Error('Esta identificação foi cancelada. Não emita uma nova etiqueta operacional.');
 const data=physicalLabelView(box,location.href,url=>{
  const qr=window.qrcode(0,'M');qr.addData(url);qr.make();
  return qr.createSvgTag({cellSize:4,margin:16,scalable:true});
 },demo);
 closeLabel();
 const sheet=document.createElement('section');sheet.id='label-preview';sheet.className='label-preview';sheet.innerHTML=data.html;
 const style=document.createElement('style');style.id='label-page-style';style.textContent='@page { size: A4 landscape; margin: 10mm; }';document.head.append(style);
 document.body.append(sheet);document.body.classList.add('print-label');$('#app').hidden=true;
 $('#label-open').onclick=e=>{e.preventDefault();closeLabel();transaction(()=>openPhysical(box.id));};
}
function settings(){return settingsView(settingsContext());}
function bindSettings(){bindAdministration(settingsContext());}
function updateMetadata(){transaction(async()=>{const doc=getDoc();if(doc.items.length)throw new Error('Projeto e estação estão bloqueados enquanto houver peças registradas.');const old=structuredClone(doc);doc.project=normalizeDestinationCode($('#project').value);doc.station=normalizeDestinationCode($('#station').value);if(isSat(doc.project)&&!doc.station){doc.station='0';$('#station').value='0';}try{await persist(doc);const hint=$('#project-manager-hint');if(hint)hint.textContent=managerText(doc);}catch(e){Object.assign(doc,old);throw e;}});}
function itemModal(data,id){const candidateId=id||crypto.randomUUID();let duplicateReview=null;const doc=getDoc();assertEditable(doc,user?.id,demo,membership?.role??null);const editing=Boolean(id);let destination;
 try{if(!editing&&destinationIssues(doc).length)throw new Error('Rascunho com destinos inconsistentes. Novas inclusões estão bloqueadas até a regularização controlada.');destination=resolveItemDestination(doc,data,{allowMissing:true});}
 catch(error){showModal('<h2>Leitura incompatível</h2><p class="error" role="alert" style="white-space:pre-line">'+esc(error.message)+'</p><div class="dialog-actions"><button data-action="close">Voltar para nova leitura</button></div>');return;}
 const projectReadOnly=editing||normalizeDestinationCode(doc.project)||normalizeDestinationCode(data.project)?' readonly aria-readonly="true"':'';
 const stationReadOnly=editing||normalizeDestinationCode(doc.station)||normalizeDestinationCode(data.station)?' readonly aria-readonly="true"':'';
 showModal(`<h2>${editing?'Editar peça':'Conferir leitura'}</h2><p>${editing?'Ajuste os dados ou remaneje a peça para outra caixa.':'Confira os dados do QR code antes de registrar a peça.'}</p><form id="item-form">${field('Código BMA/BPZ','item-code',data.code,'required pattern="([Bb][Mm][Aa]|[Bb][Pp][Zz])[0-9]{7}" maxlength="10"'+(data.source==='PDF'?' readonly':''))}<p>Origem: <strong>${esc(data.source||'Legado')}</strong></p><div class="fields">${field('Projeto','item-project',destination.project,'required maxlength="120"'+projectReadOnly)}${field('Estação','item-station',destination.station,'aria-required="true" maxlength="120"'+stationReadOnly)}</div><div class="fields">${field('Quantidade','item-qty',formatQty(data.qty??1),'inputmode="decimal" required'+(data.qty===0?' aria-describedby="zero-quantity" class="zero-quantity"':''))}<label class="field">Caixa<select id="item-box" required>${doc.boxes.map(b=>`<option value="${b.id}" ${data.box===b.id?'selected':''}>${esc(b.name)}</option>`).join('')}</select></label></div>${data.qty===0?'<p class="notice" id="zero-quantity">Quantidade zerada na etiqueta. Informe a quantidade real antes de confirmar a peça.</p>':''}${field('Fornecedor (opcional)','item-supplier',data.supplier_name||'','maxlength="240" list="supplier-options"')}<datalist id="supplier-options">${supplierSuggestions(docs).map(v=>'<option value="'+esc(v)+'"></option>').join('')}</datalist><details><summary>Referência de fabricação e pedido</summary>${field('Ref. fabricação','item-reffab',data.manufacturer_reference||'','maxlength="500"'+(data.source==='PDF'?' readonly':''))}<p>BP: ${esc(data.drawing_code||'Não informado')} · Pedido completo: ${esc(data.source_order||data.purchase_order_full||'Não informado')}</p></details>${field('Nota Fiscal (opcional)','item-invoice',data.invoice_number||'','maxlength="60" autocomplete="off"')}<div class="fields">${field('Pedido de compras','item-order',data.purchase_order||'','inputmode="numeric" maxlength="40"')}${field('Item do pedido de compras','item-order-line',data.purchase_order_item||'','inputmode="numeric" maxlength="20"')}</div>${!demo&&data.source!=='PDF'?'<button type="button" id="item-lookup">Consultar metadados do pedido</button><p id="item-lookup-result" role="status"></p>':''}${data.qr_prefix?'<p>Prefixo do QR: <strong>'+esc(data.qr_prefix)+'</strong></p>':''}<section id="item-duplicate-review" hidden></section><div class="dialog-actions"><button type="button" data-action="close">Cancelar</button><button class="primary">${editing?'Salvar alterações':'Confirmar peça'}</button></div></form>`);if($('#item-lookup'))$('#item-lookup').onclick=async()=>{const button=$('#item-lookup');button.disabled=true;try{const values=[$('#item-code').value.trim().toUpperCase(),$('#item-order').value.trim().toUpperCase(),$('#item-order-line').value.trim(),$('#item-project').value.trim().toUpperCase(),$('#item-station').value.trim()];const result=await api.lookupItemMetadata(...values);if(!$('#item-lookup-result'))return;if(values.join('|')!==[$('#item-code').value.trim().toUpperCase(),$('#item-order').value.trim().toUpperCase(),$('#item-order-line').value.trim(),$('#item-project').value.trim().toUpperCase(),$('#item-station').value.trim()].join('|'))throw Error('Os dados mudaram. Consulte novamente.');if(result.matches===1){const m=result.metadata;if(!$('#item-supplier').value&&m.supplier_name){$('#item-supplier').value=m.supplier_name;data.supplier_name=m.supplier_name;data.supplier_code=m.supplier_code||'';}if(!$('#item-reffab').value&&m.manufacturer_reference)$('#item-reffab').value=m.manufacturer_reference;data.purchase_order_full=m.purchase_order_full;$('#item-lookup-result').textContent='Metadados encontrados em '+m.purchase_order_full+'. Confira antes de salvar.';}else $('#item-lookup-result').textContent=result.matches>1?'Há mais de um pedido compatível. Informe o pedido completo.':'Nenhum vínculo inequívoco encontrado.';}catch(e){toast(e.message);}finally{button.disabled=false;}};for(const event of ['input','change'])$('#item-project').addEventListener(event,()=>{if(isSat($('#item-project').value))$('#item-station').value='0';});if(!demo)api.supplierSuggestions().then(rows=>{const list=$('#supplier-options');if(list)list.innerHTML=rows.map(r=>'<option value="'+esc(r.supplier_name)+'"></option>').join('');}).catch(()=>{});if(data.qty===0){$('#item-qty').focus();$('#item-qty').select();}$('#item-form').onsubmit=e=>{e.preventDefault();transaction(async()=>{const old=structuredClone(doc);const item={...data,id:candidateId,...(data.source?{source:data.source}:{}),...(data.pdf_allocation_id?{pdf_allocation_id:data.pdf_allocation_id}:{}),code:parseCode($('#item-code').value),project:normalizeDestinationCode($('#item-project').value),station:normalizeDestinationCode($('#item-station').value),qty:parseQuantity($('#item-qty').value),supplier_change_origin:'individual',supplier_name:supplierValue($('#item-supplier').value),supplier_code:$('#item-supplier').value.trim()===data.supplier_name?(data.supplier_code||''):'',manufacturer_reference:$('#item-reffab').value.trim(),invoice_number:validateInvoice($('#item-invoice')?.value),purchase_order:$('#item-order').value.trim().toUpperCase(),purchase_order_item:$('#item-order-line').value.trim(),qr_prefix:data.qr_prefix||'',box:$('#item-box').value,scanned_at:data.scanned_at||new Date().toISOString(),operator:data.operator||name()};validatePurchase(item.purchase_order,item.purchase_order_item);if(/^[A-Z]{2}[0-9]+$/.test(item.purchase_order))item.purchase_order_full=item.purchase_order;if(isSat(item.project)&&!item.station)item.station='0';if(item.source!=='PDF')item.drawing_code=/^BP[0-9]+-[0-9]+-[0-9]+\S*$/.test(item.manufacturer_reference)?item.manufacturer_reference:'';if(id&&old.items.find(i=>i.id===id)?.invoice_number&&!item.invoice_number&&!window.confirm('Limpar a Nota Fiscal desta peça?'))return;if(!item.project||!item.station||!doc.boxes.some(b=>b.id===item.box))throw new Error('Confira os dados da peça e a caixa.');const target=resolveItemDestination(doc,item);Object.assign(item,target);
 if(data.source!=='PDF'&&(!editing||['code','project','station','qty','purchase_order','purchase_order_item'].some(k=>item[k]!==data[k]))){
  const review=demo?demoDuplicateReview(doc,item,docs):await api.previewItemDuplicates(doc.id,item);
  if(review.total>0){
   if(duplicateReview?.fingerprint!==review.fingerprint){
    duplicateReview=review;const area=$('#item-duplicate-review');area.hidden=false;
    area.innerHTML='<p class="notice">Este código já possui registro para o mesmo projeto e estação. Verifique se o material já foi separado. Se for complemento de pedido importado, utilize o saldo documental quando aplicável.</p><ul>'+review.matches.map(m=>'<li>Romaneio #'+pad(m.document_number)+' · '+esc(m.source)+' · Pedido '+esc(m.purchase_order||'—')+' / linha '+esc(m.purchase_order_item||'—')+' · '+formatQty(m.qty)+' unidades</li>').join('')+'</ul><p>'+review.total+' possível(is) duplicidade(s). Mostrando até 20.</p><label class="field">Justificativa do registro adicional<textarea id="duplicate-reason" required minlength="10" maxlength="1000"></textarea></label><label><input id="duplicate-confirm" type="checkbox" required style="width:auto"> Conferi os registros e confirmo uma operação adicional legítima.</label>';
    $('#duplicate-reason').focus();return;
   }
   const reason=$('#duplicate-reason').value.trim();if(!$('#duplicate-confirm').checked||reason.length<10)throw new Error('Confira os possíveis duplicados e informe a justificativa.');
   item.duplicate_ack={fingerprint:review.fingerprint,reason};
  }
 }
 if(editing)doc.items[doc.items.findIndex(i=>i.id===id)]=item;else doc.items.push(item);Object.assign(doc,target);try{await persist(doc);}catch(e){Object.assign(doc,old);throw e;}closeModal();render();toast(editing?'Peça atualizada.':'Peça registrada com sucesso.');$('#scan-code')?.focus();});};}
function supplierBatchModal(doc){
 const ids=[...document.querySelectorAll('[data-invoice-item]:checked')].map(e=>e.value);
 showModal('<h2>Fornecedor em lote</h2><p>'+ids.length+' item(ns) selecionado(s). A Nota Fiscal será preservada.</p><form id="supplier-form">'+field('Fornecedor','supplier-batch-value','','maxlength="240" required')+'<label class="field">Abrangência<select id="supplier-scope"><option value="selected">Somente selecionados ('+ids.length+')</option><option value="all">Todos ('+doc.items.length+')</option></select></label><label><input type="checkbox" id="supplier-empty" checked> Aplicar somente aos itens sem fornecedor</label><p id="supplier-preview" role="status"></p><div class="dialog-actions"><button type="button" data-action="close">Cancelar</button><button type="button" id="supplier-check">Conferir alterações</button><button type="button" id="supplier-recover" hidden>Consultar estado atual</button><button class="primary" id="supplier-save" disabled>Aplicar</button></div></form>');
 const form=$('#supplier-form');
 bindSupplierBatch(form,{doc,ids,api,demo,userId:user?.id||'demo',
  refresh:async()=>{Object.assign(doc,await api.getDocument(doc.id));render();},
  onSaved:async result=>{if(demo){Object.assign(doc,{items:result.items});store();}else await refreshDocument(doc.id);closeModal();render();toast('Fornecedor atualizado em '+result.changed+' itens com sucesso.');}});
}
function boxModal(id){const doc=getDoc();assertEditable(doc,user?.id,demo,membership?.role??null);const box=doc.boxes.find(b=>b.id===id);showModal(`<h2>${box?'Editar caixa':'Adicionar caixa'}</h2><p>Use um nome que facilite a identificação física do volume.</p><form id="box-form">${field('Nome da caixa','box-name',box?.name||`Caixa ${String(doc.boxes.length+1).padStart(2,'0')}`,'required maxlength="60"')}<div class="dialog-actions">${box?'<button type="button" class="danger" data-action="delete-box" data-id="'+id+'">Remover</button>':''}<button type="button" data-action="close">Cancelar</button><button class="primary">Salvar caixa</button></div></form>`);$('#box-form').onsubmit=e=>{e.preventDefault();transaction(async()=>{const value=$('#box-name').value.trim();if(!value)throw new Error('Informe o nome da caixa.');if(doc.boxes.some(b=>b.name===value&&b.id!==id))throw new Error('Já existe uma caixa com esse nome.');const old=structuredClone(doc);if(box)box.name=value;else doc.boxes.push({id:crypto.randomUUID(),name:value});try{await persist(doc);}catch(e){Object.assign(doc,old);throw e;}closeModal();render();});};}
async function sendEmail(doc){try{await api.sendManifest(doc.id);doc.email_status='sent';doc.email_delivery_state='sent';toast('Romaneio aceito pelo Gmail para os destinatários cadastrados.');}catch(e){try{const latest=await api.getDocument(doc.id);if(latest)Object.assign(doc,latest);}catch{}toast('Romaneio confirmado; e-mail pendente: '+e.message);}render();}
function stopCamera(){clearTimeout(cameraTimer);stream?.getTracks().forEach(t=>t.stop());stream=null;}
async function camera(){if(!('BarcodeDetector' in window)){toast('A câmera não lê QR neste navegador. Use Chrome/Edge compatível ou um leitor USB no campo de leitura.');return;}showModal('<h2>Ler QR code</h2><p>Enquadre o código da peça na câmera.</p><video id="camera-video" autoplay playsinline muted></video><p id="camera-error" class="error"></p><div class="dialog-actions"><button data-action="close">Fechar câmera</button></div>');try{stream=await navigator.mediaDevices.getUserMedia({video:{facingMode:'environment'}});if(!$('#modal').open){stopCamera();return;}const video=$('#camera-video');video.srcObject=stream;await video.play();const detector=new BarcodeDetector({formats:['qr_code']});const scan=async()=>{if(!stream||!$('#modal').open)return;try{const codes=await detector.detect(video);if(codes.length){const data=parseQR(codes[0].rawValue);stopCamera();closeModal();itemModal({...data,source:'QR'});return;}}catch(e){$('#camera-error').textContent=e.message;}cameraTimer=setTimeout(scan,400);};scan();}catch{stopCamera();$('#camera-error').textContent='Não foi possível acessar a câmera. Verifique a permissão ou use o leitor USB.';}}
async function downloadManifestPdf(doc){try{const {createManifestPdf}=await import('./manifest-pdf.js?v=3.3.20261207');const bytes=await createManifestPdf(doc);const url=URL.createObjectURL(new Blob([bytes],{type:'application/pdf'}));const a=document.createElement('a');a.href=url;a.download='romaneio-'+pad(doc.number)+'.pdf';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);}catch(e){toast('Não foi possível gerar o PDF: '+e.message);}}
function download(){const doc=getDoc(),csv=manifestCsv(doc);const url=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'}));const a=document.createElement('a');a.href=url;a.download=`romaneio-${pad(doc.number)}.csv`;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);}
document.addEventListener('click',async e=>{const button=e.target.closest('button');if(!button)return;if(button.dataset.view==='boxes'){if(!busy){showBoxSearch();if(boxSearch.result)void loadBoxSearch();}return;}if(button.dataset.view){if(isReader()&&!['overview','history','pdf'].includes(button.dataset.view))return;selectedBox=null;transaction(async()=>{if(view==='physical'){historyReplace();physicalView=null;}view=button.dataset.view;if(!demo&&view!=='settings'){await loadDashboard();if(view==='picking'&&current)await refreshDocument(current);}if(['history','overview'].includes(view)){const state=searchState();state.result=null;state.error='';}if(view==='settings'&&!demo){membership=await api.getMembership(user.id);recipients=await api.getRecipients();managers=await api.getManagers();}render();});return;}const action=button.dataset.action,id=button.dataset.id;if(!action||isReader()&&!readerActions.has(action))return;
 if(action==='physical-back'){if(!busy){showBoxSearch();if(boxSearch.result)void loadBoxSearch();}return;}
 if(action.startsWith('physical-')){await transaction(()=>physicalAction(action,id));return;}
 if(action==='label'){try{await showLabel(getDoc(),id);}catch(error){toast(error.message);}return;}
 if(action==='label-close'){closeLabel();return;}
 if(action==='label-print'){window.print();return;}
 if(action==='box-all'){transaction(async()=>{historyReplace();await openDocument(current);});return;}
 if(action==='close'){closeModal();if(current&&view==='picking')transaction(()=>openDocument(current));return;}
 if(action==='demo'){historySearch.reset();overviewSearch.reset();boxSearch.reset();physicalFromList=false;globalTotals=null;demo=true;user={email:'gabriela@demo.local',user_metadata:{full_name:'Gabriela'}};try{const saved=JSON.parse(localStorage.getItem('mondragon-demo-v1')||'{}');docs=saved.docs||[];recipients=saved.recipients||[];managers=saved.managers||[];demoPhysicalBoxes=saved.physicalBoxes||[];}catch{docs=[];recipients=[];demoPhysicalBoxes=[];}current=ownDraft(docs,user?.id,demo)?.id;view='picking';await applyBoxRoute();render();return;}
 if(action==='pdf-start'){await transaction(startPendingPdf);return;}
 if(action==='pdf-open-active'){await transaction(async()=>{if(!pdfStartNotice||pdfStartNotice.targetId!==current)return;const active=await pdfStartBlocker(current);if(!active){pdfStartNotice=null;render();toast('A separação anterior já foi concluída. Tente iniciar esta separação novamente.');return;}await openDocument(active.id);});return;}
 if(action==='cancel-picking'){await transaction(cancelPickingModal);return;}
 if(action==='supplier-batch'){await editableDocument();supplierBatchModal(getDoc());return;}if(action==='new'){await startPicking();return;}if(action==='camera'){transaction(async()=>{await editableDocument();await refreshDocument(current);camera();});return;}if(action==='manual-item'){await editableDocument();await refreshDocument(current);itemModal({source:'Manual'});return;}
 if(action==='sample'){transaction(async()=>{await editableDocument();await refreshDocument(current);itemModal({...parseQR('180$BMA0013539$25024$31133$1,00$21117$1'),source:'QR'});});return;}
 if(action==='edit-item'){transaction(async()=>{await editableDocument();await refreshDocument(current);const item=getDoc().items.find(i=>i.id===id);if(!item)throw new Error('Esta peça não está mais na separação atualizada. Reabra a consulta antes de continuar.');itemModal(item,id);});return;}if(action==='add-box'||action==='edit-box'){transaction(async()=>{await editableDocument();await refreshDocument(current);boxModal(id);});return;}if(action==='back'){render();return;}if(action==='pdf-download'){await downloadManifestPdf(getDoc());return;}if(action==='download'){download();return;}if(action==='print'){window.print();return;}
 transaction(async()=>{const doc=getDoc();if(action==='logout'){try{if(!demo)await api.logout();}finally{user=null;membership=null;selectedBox=null;globalTotals=null;historySearch.reset();overviewSearch.reset();boxSearch.reset();physicalFromList=false;api.setSession(null);docs=[];recipients=[];current=null;render();}}
 if(action==='open'){await openDocument(id);}
 if(action==='my-pickings'){if(!demo)await loadDashboard();selectedBox=null;current=null;view='picking';historyReplace();render();}
 if(['delete-item','delete-box','review','confirm'].includes(action)){await editableDocument();if(action!=='confirm')await refreshDocument(current);}
 if(action==='delete-item'){if(doc.items.find(i=>i.id===id)?.source==='PDF')throw new Error('Item PDF protegido. Use o fluxo documental autorizado.');const old=structuredClone(doc);doc.items=doc.items.filter(i=>i.id!==id);try{await persist(doc);}catch(e){Object.assign(doc,old);throw e;}render();toast('Item removido.');}
 if(action==='delete-box'){if(doc.items.some(i=>i.box===id))throw new Error('Remaneje os itens desta caixa antes de removê-la.');if(doc.boxes.length===1)throw new Error('Mantenha ao menos uma caixa.');const old=structuredClone(doc);doc.boxes=doc.boxes.filter(b=>b.id!==id);try{await persist(doc);}catch(e){Object.assign(doc,old);throw e;}closeModal();render();}
 if(action==='review'){validateManifest(doc);if(!demo){recipients=await api.getRecipients();managers=await api.getManagers();}$('#page').innerHTML=documentView(doc,true);await reviewRecipients(doc,settingsContext());}
 if(action==='confirm'){validateManifest(doc);const approval=recipientApproval(doc);if(demo){doc.email_recipients=approval.emails;doc.material_eletrico=approval.material_eletrico;doc.recipient_snapshot={emails:approval.emails,to:approval.to,cc:approval.cc,material_eletrico:approval.material_eletrico};doc.status='confirmed';doc.confirmed_at=new Date().toISOString();doc.email_status='demo';store();render();toast('Romaneio confirmado. Envio de e-mail simulado.');}else{try{await confirmReviewedDocument(doc,approval,{confirmed:()=>render(),send:sendEmail});}catch(error){
 const failure=confirmationFailure(error);
 try{const latest=await api.getDocument(doc.id);if(latest)Object.assign(doc,latest);}catch{}
 if(doc.status==='confirmed'){render();toast('A confirmação foi registrada no servidor. Confira o status do e-mail no romaneio.');return;}
 try{[recipients,managers]=await Promise.all([api.getRecipients(),api.getManagers()]);}catch{failure.message+=' Não foi possível atualizar o cadastro; tente novamente.';}
 $('#page').innerHTML=documentView(doc,true);await reviewRecipients(doc,settingsContext(),{requireApproval:true,message:failure.message});toast(failure.message);
 }}}
 if(action==='send'){await sendEmail(doc);}
 if(action==='reconcile'){showModal('<h2>Conferir envio no Gmail</h2><p>Consulte Enviados e os destinatários antes de decidir. Uma nova tentativa pode duplicar uma mensagem já aceita.</p><form id="reconcile-form"><label class="field">Resultado<select name="sent"><option value="true">Envio comprovado no Gmail</option><option value="false">Não enviado: liberar nova tentativa</option></select></label>'+field('Registro da conferência','reconcile-note','','required minlength="10" maxlength="500"')+'<button class="primary">Registrar conferência</button><button type="button" data-action="close">Cancelar</button></form>');$('#reconcile-form').onsubmit=e=>{e.preventDefault();transaction(async()=>{await api.resolveEmail(doc.id,new FormData(e.target).get('sent')==='true',$('#reconcile-note').value);Object.assign(doc,await api.getDocument(doc.id));closeModal();render();});};}
 if(action==='verify-gmail'){const output=$('#gmail-result');output.textContent='Verificando conexão segura com Gmail…';try{const checked=await api.verifyGmail();output.textContent=checked.message;}catch(error){output.textContent=error.message;}}
 });
});

function historyReplace(){window.history.replaceState(null,'',location.pathname+location.search);}
async function applyBoxRoute(){
 physicalFromList=false;
 const physical=physicalBoxRoute(location.hash);
 if(physical){if(physical.demo!==demo){toast(physical.demo?'Esta caixa pertence à demonstração deste navegador.':'Entre com seu usuário para consultar a caixa física.');return;}try{await openPhysical(physical.id);}catch(error){toast(error.message);}return;}
 const target=boxRoute(location.hash);
 if(!target){
  const direct=location.hash.match(/^#romaneio=([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$/i);
  if(direct)try{await openDocument(direct[1]);}catch(error){toast(error.message);}
  return;
 }
 if(target.demo!==demo){toast(target.demo?'Este QR pertence à demonstração deste navegador.':'Entre com seu usuário para consultar esta caixa.');return;}
 let doc;try{doc=await refreshDocument(target.documentId);}catch(error){toast(error.message);return;}
 if(!doc||!doc.boxes.some(b=>b.id===target.boxId)){toast('Caixa não encontrada ou sem permissão de acesso.');return;}
 current=doc.id;selectedBox=target.boxId;view='picking';
}
window.addEventListener('hashchange',()=>{if(user)transaction(async()=>{selectedBox=null;await applyBoxRoute();render();});});
function boxContents(doc,id){
 const data=boxDetails(doc,id);
 return '<section class="card box-target"><div class="card-head"><div><h2>Caixa '+data.number+' · '+esc(data.box.name)+'</h2><p>Romaneio #'+pad(doc.number)+' · '+(doc.status==='confirmed'?'Confirmado':'Em andamento')+'</p></div><button data-action="label" data-id="'+id+'">Gerar etiqueta</button></div><div class="card-body"><div class="document-meta"><div><small>NÚMERO DO PROJETO</small><strong>'+esc(data.project)+'</strong></div><div><small>ESTAÇÃO</small><strong>'+esc(data.station)+'</strong></div><div><small>Responsável</small><strong>'+esc(doc.responsible)+'</strong></div><div><small>Itens / unidades</small><strong>'+data.items.length+' / '+formatQty(totalQty(data.items))+'</strong></div></div><div class="table-wrap"><table><thead><tr><th>Código BMA/BPZ</th><th>Projeto</th><th>Estação</th><th>Quantidade</th><th>Nota Fiscal</th><th>Pedido</th><th>Item do pedido</th><th>Leitura</th><th>Almoxarife</th></tr></thead><tbody>'+data.items.map(i=>'<tr><td class="code">'+esc(i.code)+'</td><td>'+esc(i.project)+'</td><td>'+esc(i.station)+'</td><td>'+formatQty(i.qty)+'</td><td>'+esc(i.invoice_number||'—')+'</td><td>'+esc(i.source_order||i.purchase_order||'—')+'</td><td>'+esc(i.purchase_order_item||'—')+'</td><td>'+fmt(i.scanned_at)+'</td><td>'+esc(i.operator)+'</td></tr>').join('')+'</tbody></table></div>'+(!data.items.length?'<p>Caixa sem itens.</p>':'')+'</div><div class="card-footer"><span>Conteúdo desta caixa</span><button data-action="box-all">Ver separação completa</button>'+(!mine(doc)?'<button data-action="my-pickings">Voltar às minhas separações</button>':'')+'</div></section>';
}
function closeLabel(){document.querySelector('#label-preview')?.remove();document.querySelector('#label-page-style')?.remove();document.body.classList.remove('print-label');$('#app').hidden=false;}
async function showLabel(doc,id){
 const data=boxDetails(doc,id);
 if(!demo&&doc.status==='confirmed'){
  const link=(await api.getPhysicalLinks(doc.id)).find(v=>v.volume_id===id);
  if(link?.current_box_id){const result=await getPhysicalContents(link.current_box_id);return showPermanentLabel(result.box);}
 }
 if(data.box.physical_box_id){const result=await getPhysicalContents(data.box.physical_box_id);return showPermanentLabel(result.box);}
 const url=boxLink(location.href,doc.id,id,demo);
 const qr=window.qrcode(0,'M');qr.addData(url);qr.make();
 closeLabel();
 const local=['localhost','127.0.0.1','[::1]'].includes(location.hostname);
 const sheet=document.createElement('section');sheet.id='label-preview';sheet.className='label-preview';
 sheet.innerHTML='<div class="label-toolbar"><button data-action="label-close">Voltar ao romaneio</button><p>A4 · Paisagem · Uma etiqueta por folha. Desative cabeçalhos e rodapés na impressão.'+(local?' <strong>Teste local: o QR não abre neste endereço em outro dispositivo.</strong>':'')+(demo?' Dados da demonstração disponíveis somente neste navegador.':' O romaneio exige login autorizado.')+'</p><button class="primary" data-action="label-print">Imprimir / Salvar PDF</button></div><article class="label-sheet"><header class="label-brand"><img src="./logo.png" alt="Mondragon Assembly"><span>IDENTIFICAÇÃO DE CAIXA</span></header><div class="label-main"><div><div class="label-field"><small>NÚMERO DO PROJETO:</small><strong>'+esc(data.project)+'</strong></div><div class="label-field"><small>ESTAÇÃO:</small><strong>'+esc(data.station)+'</strong></div><div class="label-field"><small>NÚMERO DA CAIXA:</small><strong class="box-number">'+data.number+'</strong><span>'+esc(data.box.name)+'</span></div></div><div class="label-qr">'+qr.createSvgTag({cellSize:4,margin:16,scalable:true})+'<p>Leia para abrir o romaneio<br>com o conteúdo desta caixa</p><a class="no-print" href="'+esc(url)+'" id="label-open">Abrir conteúdo da caixa</a></div></div><footer class="label-bottom"><span>ROMANEIO #'+pad(doc.number)+' · '+data.items.length+' itens · '+formatQty(totalQty(data.items))+' unidades</span><span class="label-state">'+(local?'TESTE LOCAL · ':'')+(demo?'DEMONSTRAÇÃO · ':'')+(doc.status==='confirmed'?'CONFIRMADO':'RASCUNHO — SUJEITO A ALTERAÇÕES')+'</span></footer></article>';
 const style=document.createElement('style');style.id='label-page-style';style.textContent='@page { size: A4 landscape; margin: 10mm; }';document.head.append(style);
 document.body.append(sheet);document.body.classList.add('print-label');$('#app').hidden=true;
 $('#label-open').onclick=e=>{e.preventDefault();transaction(async()=>{closeLabel();window.history.replaceState(null,'',url);await applyBoxRoute();render();});};
}

async function passwordLink(){
 const hash=new URLSearchParams(location.hash.slice(1)),query=new URLSearchParams(location.search||'');
 const type=hash.get('type')||query.get('type');
 const errorCode=hash.get('error_code')||query.get('error_code');
 const linkError='Link de acesso inválido, expirado ou já utilizado. Solicite um novo link ao administrador.';
 const clearLink=()=>window.history.replaceState(null,'',location.pathname);
 if(errorCode==='otp_expired'||(['invite','recovery'].includes(type)&&(hash.has('error')||query.has('error')))){
  clearLink();loginView();$('#login-error').textContent=linkError;return;
 }
 if(!['invite','recovery'].includes(type)){loginView();return;}
 const fragmentToken=type==='recovery'?hash.get('token_hash'):null;
 const tokenHash=fragmentToken||query.get('token_hash');
 // Remove recovery credentials from the address before any user interaction.
 clearLink();
 const openSetup=async()=>{
 try{
  const session=tokenHash?await api.verifyPasswordLink(tokenHash,type):{access_token:hash.get('access_token'),refresh_token:hash.get('refresh_token'),expires_at:Math.floor(Date.now()/1000)+Number(hash.get('expires_in')||3600)};
  if(!session?.access_token)throw new Error(linkError);
  api.setSession(session);await api.authUser();
  $('#app').innerHTML='<div class="login-form"><div class="login-inner"><h2>Definir sua senha</h2><form id="password-setup">'+field('Nova senha','new-password','','type="password" autocomplete="new-password" required minlength="12"')+field('Repita a senha','repeat-password','','type="password" autocomplete="new-password" required minlength="12"')+'<p id="setup-error" class="error"></p><button class="primary">Salvar senha</button></form></div></div>';
  $('#password-setup').onsubmit=async e=>{e.preventDefault();const button=e.target.querySelector('button');button.disabled=true;try{if($('#new-password').value!==$('#repeat-password').value)throw new Error('As senhas devem ser iguais.');await api.setPassword($('#new-password').value);await api.logout();api.setSession(null);loginView();toast('Senha definida. Entre com seu e-mail e senha.');}catch(error){$('#setup-error').textContent=error.message;}finally{button.disabled=false;}};
 }catch(error){api.setSession(null);loginView();$('#login-error').textContent=linkError;}
 };
 if(fragmentToken){
  // A mail scanner can load the page without consuming the one-time token.
  $('#app').innerHTML='<div class="login-form"><div class="login-inner"><h2>Recuperar senha</h2><p>Continue para validar o link e definir sua nova senha.</p><button class="primary" id="continue-password" type="button">Continuar para definir senha</button></div></div>';
  $('#continue-password').onclick=async e=>{e.currentTarget.disabled=true;await openSetup();};
 }else await openSetup();
}
if(/[?&#](?:type=(?:invite|recovery)|error_code=otp_expired)(?:&|$)/.test(location.hash+(location.search||'')))passwordLink();else loginView();

