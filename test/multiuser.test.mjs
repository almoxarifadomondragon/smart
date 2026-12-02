import * as cancellation from '../public/cancellation.js';
import * as metadata from '../public/item-metadata.js';
import * as boxes from '../public/box-search.js';
import * as history from '../public/history.js';
// The history test also exercises the real application navigation and cache.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import * as access from '../public/picking-access.js';
import * as domain from '../public/domain.js';
import * as warehouse from '../public/warehouse.js';
import {boxDetails,boxRoute,physicalBoxRoute,physicalBoxLink} from '../public/labels.js';
const doc=(id,owner,number)=>({id,owner_id:owner,number,status:'draft',project:'25024',station:'31133',responsible:'Operador '+owner,created_at:'2026-10-26T12:00:00Z',boxes:[{id:'box-'+id,name:'Caixa 01'}],items:[]});
function app(actor,server,role='operator'){
 const listeners={},calls=[],elements={'#app':{innerHTML:''},'#page':{innerHTML:'',querySelector:selector=>selector==='#box-search-filters'?{}:null,querySelectorAll:()=>[]},'#modal':{open:false,addEventListener(){},querySelector(){return null;}},'#toast':{classList:{add(){},remove(){}}},'#login-form':{},'#email':{value:actor},'#password':{value:'test-only'},'#scan-form':{},'#project':{},'#station':{},'#login-error':{}};
 elements['#login-form'].querySelector=()=>({});elements['#modal'].showModal=function(){this.open=true;};elements['#modal'].close=function(){this.open=false;};
 Object.assign(elements,{'#new-form':{},'#new-project':{value:'25024'},'#new-station':{value:'31133'},'#scan-code':{focus(){}}});
 const api={setSession(){},login:async()=>({user:{id:actor}}),getMembership:async()=>({full_name:'Usuário '+actor,role}),getManagers:async()=>[],getRecipients:async()=>[],listDocuments:async()=>{throw new Error('Bulk history load forbidden');},searchDocuments:async p=>history.searchDemo([...server.values()],p),getDocument:async id=>{calls.push(id);return structuredClone(server.get(id));},saveDocument:async d=>{access.assertEditable(server.get(d.id),actor);server.set(d.id,structuredClone(d));return structuredClone(d);}};
 api.getDashboard=async()=>({drafts:[...server.values()].filter(d=>d.status==='draft').map(history.documentSummary),totals:history.dashboardTotals([...server.values()])});
 api.createDocument=async(project,station)=>{const next=doc('new-'+actor,actor,Math.max(...[...server.values()].map(d=>d.number))+1);Object.assign(next,{project,station});server.set(next.id,structuredClone(next));return next;};
 const context={...cancellation,...metadata,...boxes,...history,...access,...domain,...warehouse,boxDetails,boxRoute,physicalBoxRoute,physicalBoxLink,api,document:{body:{setAttribute(){},removeAttribute(){}},querySelector:s=>['#scan-form','#scan-code','#project','#station'].includes(s)&&!elements['#app'].innerHTML.includes('id="'+s.slice(1)+'"')?null:elements[s]||null,addEventListener:(event,fn)=>{listeners[event]=fn;}},window:{history:{replaceState(){}},addEventListener(){}},location:{hash:'',pathname:'/smart/',search:''},clearTimeout(){},setTimeout(){},console,structuredClone};
 vm.runInNewContext(fs.readFileSync(new URL('../public/app.js',import.meta.url),'utf8').replace(/^import .*;\r?\n/gm,''),context);
 return {elements,calls,context,click:async dataset=>{await listeners.click({target:{closest:()=>({dataset})}});await new Promise(resolve=>setImmediate(resolve));},run:code=>vm.runInNewContext(code,context),login:()=>elements['#login-form'].onsubmit({preventDefault(){},target:elements['#login-form']})};
}

test('B autentica sem selecionar rascunho de A; seleciona somente rascunho próprio',async()=>{
 const a=doc('a','A',170),b=doc('b','B',171),server=new Map([['a',a]]),client=app('B',server);
 await client.login();assert.equal(client.run('current'),undefined);assert.match(client.elements['#app'].innerHTML,/Iniciar separação/);
 server.set('b',b);await client.login();assert.equal(client.run('current'),'b');assert.ok(client.calls.includes('b'));
 assert.equal(access.ownDraft([a,{...b,status:'confirmed'}],'B'),undefined);
});

test('B consulta A somente para leitura: caixas/peças presentes e nenhuma mutação disponível',async()=>{
 const a=doc('a','A',170);a.items=[{id:'i',code:'BMA0000001',project:a.project,station:a.station,qty:1,box:a.boxes[0].id,scanned_at:a.created_at,operator:'Operador A'}];
 const client=app('B',new Map([['a',a]]));await client.login();await client.run("openDocument('a')");
 const html=client.elements['#app'].innerHTML;
 for(const text of ['Somente leitura','Operador A','BMA0000001','Caixa 01','Voltar às minhas separações'])assert.ok(html.includes(text),text);
 for(const text of ['id="scan-form"','data-action="edit-item"','data-action="delete-item"','data-action="add-box"','data-action="edit-box"','data-action="confirm"','data-action="review"'])assert.ok(!html.includes(text),text);
 await assert.rejects(()=>client.run("editableDocument('a')"),/outro almoxarife/);
});

test('B inicia nova separação independente mesmo com A em andamento',async()=>{
 const a=doc('a','A',170),server=new Map([['a',a]]),client=app('B',server);await client.login();
 await Promise.all([client.click({action:'new'}),client.click({action:'new'})]);
 assert.equal(client.run('getDoc().owner_id'),'B');assert.equal(client.run('getDoc().number'),171);assert.notEqual(client.run('current'),'a');assert.deepEqual(server.get('a'),a);
 assert.equal(client.run('getDoc().project'),'');assert.equal(client.run('getDoc().station'),'');assert.equal(client.run('docs.length'),2);
 assert.equal(server.size,2);assert.equal(client.elements['#modal'].open,false);
});

test('abrir novamente busca o servidor e confirmação remota bloqueia novas operações',async()=>{
 const b=doc('b','B',171),server=new Map([['b',b]]),client=app('B',server);await client.login();
 server.set('b',{...b,station:'ATUALIZADA'});await client.run("openDocument('b')");assert.equal(client.run('getDoc().station'),'ATUALIZADA');
 const stale=client.run('getDoc()');
 server.set('b',{...b,status:'confirmed',confirmed_at:b.created_at});
 await assert.rejects(()=>client.run("editableDocument('b')"),/já foi confirmado/);
 stale.status='draft'; // rollback local de uma edição rejeitada não deve restaurar cache antigo.
 assert.equal(client.run('getDoc().status'),'confirmed');assert.ok(!client.elements['#app'].innerHTML.includes('id="scan-form"'));
});

test('modal recebe erro acessível e mantém campos preenchidos; erro de propriedade é específico',()=>{
 const entered={code:'BMA0013539',qty:'2,00'},alerts=[];
 const modal={open:true,querySelector:()=>alerts[0]||null,prepend:e=>alerts.unshift(e),entered};
 const document={querySelector:()=>modal,createElement:()=>({dataset:{},setAttribute(k,v){this[k]=v;},focus(){this.focused=true;},scrollIntoView(){}})};
 assert.equal(access.showOperationError(document,'Esta separação pertence a outro usuário.'),true);
 assert.equal(alerts[0].role,'alert');assert.equal(alerts[0].textContent,access.ownershipMessage);assert.equal(alerts[0].focused,true);
 assert.deepEqual(modal.entered,{code:'BMA0013539',qty:'2,00'});
 access.showOperationError(document,'Quantidade inválida.');assert.equal(alerts.length,1);assert.equal(alerts[0].textContent,'Quantidade inválida.');
 modal.open=false;assert.equal(access.showOperationError(document,'Falha'),false);
});

test('A e B trabalham em documentos separados; persistência de B não altera A',async()=>{
 const a=doc('a','A',170),b=doc('b','B',171),server=new Map([['a',a],['b',b]]),A=app('A',server),B=app('B',server);
 await A.login();await B.login();assert.equal(A.run('current'),'a');assert.equal(B.run('current'),'b');
 await B.run("getDoc().items.push({id:'b-item',code:'BMA0000002',project:getDoc().project,station:getDoc().station,qty:1,box:'box-b'});persist(getDoc())");
 assert.equal(server.get('a').items.length,0);assert.equal(server.get('b').items.length,1);
 await A.run("getDoc().items.push({id:'a-item',code:'BMA0000001',project:getDoc().project,station:getDoc().station,qty:1,box:'box-a'});persist(getDoc())");
 assert.equal(server.get('a').items.length,1);assert.equal(server.get('b').items.length,1);
});

test('histórico integrado: login sem arrays históricos, páginas de 20, retorno preservado e indicadores globais',async()=>{
 const server=new Map(Array.from({length:45},(_,i)=>{const d={...doc('c'+i,'A',200+i),status:'confirmed',confirmed_at:'2026-10-26T12:00:00Z',items:[{code:'BMA0013617',qty:2}]};return [d.id,d];}));
 const client=app('B',server);await client.login();assert.equal(client.run('docs.length'),0);assert.equal(client.calls.length,0);assert.equal(client.run('globalTotals.confirmed'),45);
 await client.click({view:'history'});assert.equal(client.run('historySearch.result.rows.length'),20);assert.equal(client.run('historySearch.result.total'),45);assert.equal(client.run('docs.length'),0);assert.equal(client.calls.length,0);
 assert.match(client.elements['#app'].innerHTML,/data-stat="units">90/);assert.match(client.elements['#app'].innerHTML,/data-stat="confirmed">45/);
 client.run("historySearch.filters.bma='bma0013617';historySearch.page=2");await client.run('loadHistory()');
 await client.run("openDocument('c24')");assert.equal(client.calls.at(-1),'c24');assert.equal(client.run('docs.length'),1);
 await client.click({view:'history'});assert.equal(client.run('historySearch.filters.bma'),'bma0013617');assert.equal(client.run('historySearch.page'),2);assert.equal(client.run('historySearch.result.rows.length'),20);assert.equal(client.run('globalTotals.units'),90);
 await client.click({view:'overview'});assert.equal(client.run('overviewSearch.result.total'),45);assert.equal(client.run('overviewSearch.result.rows.length'),20);assert.equal(client.run('globalTotals.confirmed'),45);
});

test('Menu Caixas Físicas volta da consulta com os filtros e a página aplicada',async()=>{
 const client=app('A',new Map());
 const id='abc00000-0000-4000-8000-000000000001';
 const box={id,code:'CX-000008',name:'Estoque',status:'available',project:'0004567',station:'0001',created_at:'2026-11-16T02:30:00Z'};
 const calls=[];
 client.context.location.href='https://test.invalid/smart/';
 client.context.api.searchPhysicalBoxes=async p=>{calls.push(p);return {rows:[],total:23,page:p.p_page,indicators:{}};};
 client.context.api.getPhysicalBox=async()=>({box,documents:[],items:[],total_units:0});
 await client.login();
 assert.match(client.elements['#app'].innerHTML,/data-view="boxes"[^>]*>.*?Caixas Físicas/);
 await client.click({view:'boxes'});
 client.run("boxSearch.filters.project='0004567';boxSearch.applied={...boxSearch.filters};boxSearch.page=2;");
 await client.run('loadBoxSearch()');
 await client.click({action:'physical-view',id});
 assert.match(client.elements['#app'].innerHTML,/Voltar para Caixas Físicas/);
 await client.click({action:'physical-back'});
 assert.equal(calls.at(-1).p_project,'0004567');
 assert.equal(calls.at(-1).p_page,2);
 assert.match(client.elements['#page'].innerHTML,/Página 2 de 2/);
});

test('Leitor dono do rascunho vê consulta e exportações, sem ações operacionais',async()=>{
 const own=doc('ac000000-0000-4000-8000-000000000001','A',151);
 const client=app('A',new Map([[own.id,own]]),'reader');
 await client.login();
 assert.match(client.elements['#app'].innerHTML,/Perfil: Leitor/);
 assert.doesNotMatch(client.elements['#app'].innerHTML,/data-view="picking"|data-view="settings"|data-action="new"/);
 await client.click({action:'open',id:own.id});
 assert.match(client.elements['#app'].innerHTML,/Separação em andamento — Somente consulta/);
 assert.match(client.elements['#app'].innerHTML,/data-action="download"/);
 assert.match(client.elements['#app'].innerHTML,/data-action="print"/);
 assert.match(client.elements['#app'].innerHTML,/data-action="label"/);
 assert.doesNotMatch(client.elements['#app'].innerHTML,/data-action="confirm"|data-action="edit-item"|id="scan-form"/);
 await client.click({action:'new'});
 await client.click({view:'settings'});
 assert.equal(client.run('view'),'picking');
 assert.throws(()=>access.assertEditable(own,'A',false,'reader'),/somente para consulta/);
});

const pendingPdf=(id='pdf',owner='B')=>({...doc(id,owner,28),project:'25006',station:'31110',import_state:'pending',boxes:[{id:'box-'+id,name:'Caixa 01',physical_box_id:'physical-'+id,physical_box_code:'CX-000001'}],items:[{id:'pdf-item',code:'BPZ0000001',qty:3,project:'25006',station:'31110',box:'box-'+id,source:'PDF',source_order:'YD22037',source_line:'1',pdf_allocation_id:'allocation',supplier_name:'Fornecedor preservado',supplier_code:'80794',manufacturer_reference:'BP25006-31110-001',drawing_code:'BP25006-31110-001',invoice_number:'NF1',scanned_at:'2026-11-30T12:00:00Z',operator:'Operador B'}]});
function installStart(client,server,actor='B',role='operator'){
 const starts=[];client.context.api.startPdfPicking=async id=>{
  starts.push(id);const d=server.get(id);
  if(role==='reader')throw Error('Somente operadores');
  if(d.import_state!=='pending'||d.status!=='draft')throw Error('Separação não está pendente.');
  if(d.owner_id!==actor&&role!=='admin')throw Error('Esta separação pertence a outro usuário.');
  if(access.ownDraft([...server.values()].filter(d=>d.id!==id),actor))throw Error('Conclua sua separação em andamento antes de iniciar outra.');
  const next={...d,import_state:'active',owner_id:actor};server.set(id,structuredClone(next));return structuredClone(next);
 };return starts;
}
for(const role of ['admin','operator','reader'])test('PDF pendente/cancelado: renderização real sem formulários ausentes — '+role,async()=>{
 const pending=pendingPdf(),server=new Map([[pending.id,structuredClone(pending)]]),client=app('B',server,role);await client.login();
 for(const state of ['pending','cancelled']){
  server.get('pdf').import_state=state;await client.run("openDocument('pdf')");const html=client.elements['#app'].innerHTML;
  for(const text of ['000028','25006','31110','BPZ0000001','Fornecedor preservado','BP25006-31110-001','CX-000001'])assert.ok(html.includes(text),text);
  for(const text of ['id="scan-form"','data-action="edit-item"','data-action="delete-item"','data-action="edit-box"','data-action="review"'])assert.ok(!html.includes(text),text);
  assert.equal(html.includes('data-action="pdf-start"'),role!=='reader'&&state==='pending');
  const before=structuredClone(server.get('pdf'));await assert.rejects(()=>client.run("editableDocument('pdf')"));assert.deepEqual(server.get('pdf'),before);
 }
 const starts=installStart(client,server,'B',role);await client.click({action:'pdf-start'});assert.equal(starts.length,0);
});
test('PDF: conflito orienta, abre ativa, permite retorno após conclusão e preserva materiais',async()=>{
 const pending=pendingPdf(),active=doc('active','B',27),server=new Map([['pdf',structuredClone(pending)],['active',active]]),client=app('B',server);const starts=installStart(client,server);
 await client.login();await client.run("openDocument('pdf')");await client.click({action:'pdf-start'});
 assert.equal(starts.length,0);assert.deepEqual(server.get('pdf'),pending);assert.equal(client.run('current'),'pdf');
 assert.match(client.elements['#app'].innerHTML,/separação #000027 em andamento.*iniciar a #000028/s);assert.match(client.elements['#app'].innerHTML,/Abrir separação em andamento/);
 await client.click({action:'pdf-open-active'});assert.equal(client.run('current'),'active');assert.ok(client.elements['#app'].innerHTML.includes('id="scan-form"'));
 // Server confirmation simulates another tab; the next attempt must fetch fresh state.
 server.set('active',{...active,status:'confirmed',confirmed_at:active.created_at});await client.run("openDocument('pdf')");await client.click({action:'pdf-start'});
 assert.deepEqual(starts,['pdf']);assert.equal(server.get('pdf').import_state,'active');assert.deepEqual(server.get('pdf').items,pending.items);assert.deepEqual(server.get('pdf').boxes,pending.boxes);
 assert.ok(client.elements['#app'].innerHTML.includes('id="scan-form"'));assert.equal(typeof client.elements['#scan-form'].onsubmit,'function');assert.equal(typeof client.elements['#project'].onchange,'function');
});
test('PDF: corrida entre conferência e RPC mantém pendente e apresenta bloqueadora atualizada',async()=>{
 const p=pendingPdf(),server=new Map([['pdf',structuredClone(p)]]),client=app('B',server);await client.login();await client.run("openDocument('pdf')");
 client.context.api.startPdfPicking=async()=>{server.set('raced',doc('raced','B',29));throw Error('Conclua sua separação em andamento antes de iniciar outra.');};
 await client.click({action:'pdf-start'});assert.deepEqual(server.get('pdf'),p);assert.match(client.elements['#app'].innerHTML,/#000029 em andamento/);assert.ok(!client.elements['#app'].innerHTML.includes('id="scan-form"'));
});
test('PDF: não identifica ativa alheia; assumir permanece reservado ao administrador',async()=>{
 for(const role of ['admin','operator']){
  const p=pendingPdf('pdf','A'),foreign=doc('foreign','A',999),server=new Map([['pdf',p],['foreign',foreign]]),client=app('B',server,role);const starts=installStart(client,server,'B',role);await client.login();await client.run("openDocument('pdf')");
  assert.equal(client.elements['#app'].innerHTML.includes('Assumir e iniciar separação'),role==='admin');await client.click({action:'pdf-start'});
  assert.equal(starts.length,role==='admin'?1:0);assert.equal(server.get('pdf').owner_id,role==='admin'?'B':'A');assert.ok(!client.elements['#app'].innerHTML.includes('#000999 em andamento'));
 }
});
test('PDF: estado cancelado atualizado antes do início impede RPC',async()=>{
 const p=pendingPdf(),server=new Map([['pdf',p]]),client=app('B',server);const starts=installStart(client,server);await client.login();await client.run("openDocument('pdf')");server.get('pdf').import_state='cancelled';await client.click({action:'pdf-start'});assert.equal(starts.length,0);assert.match(client.elements['#app'].innerHTML,/Importação cancelada/);
});
// Additional real-app VM scenarios use the same DOM harness as existing regressions.
test('V3.2 cancelada abre somente consulta sem bipagem, fornecedor, caixa ou confirmação',async()=>{const canceled={...doc('cancelled','A',300),status:'cancelled',cancelled_at:'2026-12-02T12:00:00Z',cancelled_by:'A',cancellation_reason:'Materiais conferidos para retorno.'};const server=new Map([[canceled.id,canceled]]),a=app('A',server);await a.login();await a.click({action:'open',id:canceled.id});const html=a.elements['#app'].innerHTML;assert.match(html,/Separação cancelada/);for(const action of ['supplier-batch','add-box','review','confirm','cancel-picking'])assert.ok(!html.includes('data-action="'+action+'"'));assert.ok(!html.includes('id="scan-form"'));assert.match(html,/Baixar CSV/);});
test('V3.2 nova separação com rascunho próprio oferece retomar/cancelar e não cria outro',async()=>{const d=doc('existing','A',301),server=new Map([[d.id,d]]),a=app('A',server);a.elements['#continue-previous']={};a.elements['#cancel-previous']={};await a.login();await a.click({action:'new'});assert.equal(server.size,1);assert.match(a.elements['#modal'].innerHTML,/Você já possui/);assert.match(a.elements['#modal'].innerHTML,/Cancelar separação anterior/);});
