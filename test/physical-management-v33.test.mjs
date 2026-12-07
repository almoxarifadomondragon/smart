import test from 'node:test';import assert from 'node:assert/strict';import {randomUUID} from 'node:crypto';
import {fixture,operator,staged} from '../scripts/performance-fixture.mjs';
const ct=['uuid','uuid','bigint','uuid','text','boolean','text','uuid','boolean'];
const at=['uuid','uuid','uuid','text','text','boolean','uuid','text'];
const cancelTypes=['uuid','text','text','boolean','uuid'];
async function setup(){const f=await fixture();await f.db.exec(`update public.app_members set role='admin' where user_id='${operator}';insert into public.notification_recipients(role,email) values('PCP','pcp@example.invalid'),('Almoxarifado','alm@example.invalid');insert into public.project_managers(project_code,email,active,created_by,updated_by) values('26011','g@example.invalid',true,'${operator}','${operator}');`);return f;}
const fresh=rpc=>rpc('create_picking',['26011','31300'],['text','text']);
async function save(rpc,d,boxes=d.boxes,items=d.items){return rpc('save_picking_versioned',[d.id,d.project,d.station,JSON.stringify(boxes),JSON.stringify(items),d.revision],['uuid','text','text','jsonb','jsonb','bigint']);}
let seq=0;
async function material(rpc,d){return save(rpc,d,d.boxes,[{id:randomUUID(),code:'BMA'+String(5000000+(++seq)),qty:1,box:d.boxes[0].id,project:d.project,station:d.station,source:'Manual'}]);}
async function confirm(rpc,d){const p=await rpc('preview_recipients',[d.id,'[]',null,false],['uuid','jsonb','text','boolean']);return rpc('finalize_picking',[d.id,'[]',null,p.fingerprint,false],['uuid','jsonb','text','text','boolean']);}
test('V3.3 cancelamento vazio, histórico, permissões e replay',async()=>{const {db,rpc}=await setup();try{
 const d=await fresh(rpc),b=await rpc('create_physical_box',[d.id,randomUUID(),'Vazia'],['uuid','uuid','text']);const args=[b.id,'Cadastro realizado por engano','',true,randomUUID()];
 await assert.rejects(rpc('cancel_physical_box',[...args.slice(0,3),false,args[4]],cancelTypes),/conferência/);
 const result=await rpc('cancel_physical_box',args,cancelTypes);assert.equal(result.status,'cancelled');assert.deepEqual(await rpc('cancel_physical_box',args,cancelTypes),result);
 await assert.rejects(rpc('cancel_physical_box',[b.id,'Outro motivo diferente','',true,args[4]],cancelTypes),/incompatíveis/);
 assert.equal((await rpc('get_physical_box_operation',[args[4]],['uuid'])).state,'completed');
 assert.equal((await rpc('list_physical_boxes',[d.project,d.station,''],['text','text','text'])).length,0);
 assert.equal((await rpc('get_physical_box',[b.id],['uuid'])).box.status,'cancelled');
 await assert.rejects(save(rpc,d,d.boxes.map(v=>({...v,physical_box_id:b.id}))),/fechada|cancelada/i);
 assert.equal((await rpc('search_physical_boxes',[null,null,null,null,null,null,'cancelled'],Array(7).fill('text'))).total,1);
 assert.equal((await rpc('search_physical_boxes',[],[])).total,0);
 assert.equal((await db.query("select count(*)::int n from smart_private.audit_log where action='physical_box.cancel'")).rows[0].n,1);
 await db.exec(`set role anon`);await assert.rejects(rpc('cancel_physical_box',args,cancelTypes),/permission denied/);await db.exec('reset role');
}finally{await db.close();}});
test('V3.3 volume vazio vinculado e utilização anterior bloqueiam cancelamento',async()=>{const {db,rpc}=await setup();try{
 let d=await fresh(rpc);const b=await rpc('create_physical_box',[d.id,randomUUID(),'Histórico'],['uuid','uuid','text']);d=await save(rpc,d,d.boxes.map(v=>({...v,physical_box_id:b.id})));
 const args=[b.id,'Caixa não será utilizada','',true,randomUUID()];await assert.rejects(rpc('cancel_physical_box',args,cancelTypes),/histórico/);
 d=await save(rpc,d,d.boxes.map(({physical_box_id,physical_box_code,...v})=>v));await assert.rejects(rpc('cancel_physical_box',args,cancelTypes),/histórico/);
}finally{await db.close();}});
test('V3.3 regularizações sucessivas preservam original, itens e contabilização',async()=>{const {db,rpc}=await setup();try{
 let d=await material(rpc,await fresh(rpc));const b1=await rpc('create_physical_box',[d.id,randomUUID(),'Destino A'],['uuid','uuid','text']),b2=await rpc('create_physical_box',[d.id,randomUUID(),'Destino B'],['uuid','uuid','text']);d=await confirm(rpc,d);const original=JSON.stringify((await db.query('select * from public.picking_documents where id=$1',[d.id])).rows[0]);
 const adjust=async box=>{const review=await rpc('preview_physical_box_adjustment',[d.id,d.boxes[0].id,box.id],['uuid','uuid','uuid']);const args=[d.id,d.boxes[0].id,box.id,review.fingerprint,'Conferência administrativa do vínculo',true,randomUUID(),''];const result=await rpc('adjust_confirmed_physical_box_link',args,at);assert.deepEqual(await rpc('adjust_confirmed_physical_box_link',args,at),result);return args;};
 await adjust(b1);assert.equal((await rpc('get_physical_box',[b1.id],['uuid'])).total_units,1);await adjust(b2);
 assert.equal((await rpc('get_physical_box',[b1.id],['uuid'])).total_units,0);assert.equal((await rpc('get_physical_box',[b2.id],['uuid'])).total_units,1);
 assert.equal((await rpc('get_physical_box',[b1.id],['uuid'])).box.status,'available');
 assert.equal(JSON.stringify((await db.query('select * from public.picking_documents where id=$1',[d.id])).rows[0]),original);
 assert.equal((await rpc('get_physical_box_adjustment_history',[d.id],['uuid'])).length,2);
 await assert.rejects(db.query("update smart_private.physical_box_link_adjustments set reason='Tentativa de alteração histórica' where document_id=$1",[d.id]),/imutáv|alterad/i);
 assert.equal((await rpc('get_physical_box_links',[d.id],['uuid']))[0].current_box_id,b2.id);
 const search=await rpc('search_physical_boxes',[b2.code,null,null,null,d.items[0].code,String(d.number)],Array(6).fill('text'));assert.equal(search.rows[0].total_units,1);
 await db.exec(`insert into auth.users(id,email) values('fa000000-0000-4000-8000-000000000002','other@example.invalid');insert into public.app_members(user_id,full_name,role) values('fa000000-0000-4000-8000-000000000002','Other admin','admin');update public.app_members set role='operator' where user_id='${operator}'`);await assert.rejects(rpc('preview_physical_box_adjustment',[d.id,d.boxes[0].id,b1.id],['uuid','uuid','uuid']),/administradores/);
}finally{await db.close();}});
test('V3.3 inconsistência histórica de itens bloqueia conteúdo, ajuste e fechamento',async()=>{const {db,rpc}=await setup();try{
 let d=await material(rpc,await fresh(rpc));const b=await rpc('create_physical_box',[d.id,randomUUID(),'Origem histórica'],['uuid','uuid','text']),target=await rpc('create_physical_box',[d.id,randomUUID(),'Destino histórico'],['uuid','uuid','text']);d=await save(rpc,d,d.boxes.map(v=>({...v,physical_box_id:b.id})));d=await confirm(rpc,d);
 // Fault injection exclusively in this disposable local database.
 await db.exec('alter table public.picking_documents disable trigger guard_pdf_document');await db.query("update public.picking_documents set items=jsonb_set(items,'{0,station}','\"31400\"') where id=$1",[d.id]);await db.exec('alter table public.picking_documents enable trigger guard_pdf_document');
 await assert.rejects(rpc('get_physical_box',[b.id],['uuid']),/não pertence|inconsistente/);await assert.rejects(rpc('preview_box_delivery',[b.id,null],['uuid','text']),/não pertence|inconsistente/);await assert.rejects(rpc('preview_physical_box_adjustment',[d.id,d.boxes[0].id,target.id],['uuid','uuid','uuid']),/não pertence|inconsistente/);
}finally{await db.close();}});
test('V3.3 cadastro transacional, duplicidade explícita, rollback e idempotência',async()=>{const {db,rpc}=await setup();try{
 let d=await fresh(rpc);const args=[d.id,d.boxes[0].id,d.revision,randomUUID(),'Caixa nova',false,'',randomUUID(),true];const result=await rpc('create_and_bind_physical_box',args,ct);assert.equal(result.bound,true);assert.deepEqual(await rpc('create_and_bind_physical_box',args,ct),result);
 d=(await db.query('select * from public.picking_documents where id=$1',[d.id])).rows[0];assert.equal(d.boxes[0].physical_box_id,args[3]);
 const duplicate=[d.id,d.boxes[0].id,d.revision,randomUUID(),'  CAIXA   NOVA  ',false,'',randomUUID(),false];await assert.rejects(rpc('create_and_bind_physical_box',duplicate,ct),/semelhantes/);
 assert.equal((await db.query('select count(*)::int n from smart_private.physical_boxes')).rows[0].n,1);
 duplicate[5]=true;duplicate[6]='Outra caixa física intencional';const second=await rpc('create_and_bind_physical_box',duplicate,ct);assert.equal(second.bound,false);
 const invalid=[d.id,randomUUID(),d.revision,randomUUID(),'Inválida',false,'',randomUUID(),true];await assert.rejects(rpc('create_and_bind_physical_box',invalid,ct),/Volume/);
 assert.equal((await db.query('select count(*)::int n from smart_private.physical_boxes')).rows[0].n,2);
}finally{await db.close();}});
test('V3.3 Poka-Yoke exige declaração da revisão atual também no servidor',async()=>{const {db,rpc}=await setup();try{
 await db.exec('update smart_private.physical_management_settings set enforce_unbound=true');let d=await material(rpc,await fresh(rpc));await assert.rejects(confirm(rpc,d),/explicitamente/);
 await rpc('acknowledge_unbound_volumes',[d.id,d.revision,true],['uuid','bigint','boolean']);d=await save(rpc,d,d.boxes.map(v=>({...v,name:'Volume alterado'})));await assert.rejects(confirm(rpc,d),/explicitamente/);
 await rpc('acknowledge_unbound_volumes',[d.id,d.revision,true],['uuid','bigint','boolean']);assert.equal((await confirm(rpc,d)).status,'confirmed');
}finally{await db.close();}});
test('V3.3 confirmação transacional rejeita revisão antiga após alteração de vínculo',async()=>{const {db,rpc}=await setup();try{
 await db.exec('update smart_private.physical_management_settings set enforce_unbound=true');let d=await material(rpc,await fresh(rpc));const approval=await rpc('preview_recipients',[d.id,'[]',null,false],['uuid','jsonb','text','boolean']),oldRevision=d.revision,b=await rpc('create_physical_box',[d.id,randomUUID(),'Vínculo de revisão'],['uuid','uuid','text']);d=await save(rpc,d,d.boxes.map(v=>({...v,physical_box_id:b.id})));
 const params=[d.id,oldRevision,'[]',null,approval.fingerprint,false,true],types=['uuid','bigint','jsonb','text','text','boolean','boolean'];await assert.rejects(rpc('finalize_picking_v33',params,types),/mudou/);params[1]=d.revision;params[6]=false;assert.equal((await rpc('finalize_picking_v33',params,types)).status,'confirmed');
}finally{await db.close();}});
test('V3.3 matriz de destinos: BMA, BPZ, ORDSAT, normalização e RPC direta',async()=>{const {db,rpc}=await setup();try{
 for(const code of ['BMA','BPZ'])for(const [project,station,allowed] of [['26011','31300',true],['26011','31400',false],['26012','31300',false],['26012','31400',false]]){
  let d=await fresh(rpc);d=await save(rpc,d,d.boxes,[{id:randomUUID(),code:code+String(6000000+(++seq)),qty:1,box:d.boxes[0].id,project:d.project,station:d.station,source:'QR'}]);const id=randomUUID();await db.query('insert into smart_private.physical_boxes(id,project,station,name,created_by) values($1,$2,$3,$4,$5)',[id,project,station,'Matriz '+seq,operator]);
  if(allowed)assert.equal((await save(rpc,d,d.boxes.map(v=>({...v,physical_box_id:id})))).boxes[0].physical_box_id,id);else await assert.rejects(save(rpc,d,d.boxes.map(v=>({...v,physical_box_id:id}))),/projeto|estação/);
 }
 let sat=await rpc('create_picking',[' ordsat26024 ',' 0 '],['text','text']);const b=await rpc('create_physical_box',[sat.id,randomUUID(),'SAT'],['uuid','uuid','text']);sat=await save(rpc,sat,sat.boxes.map(v=>({...v,physical_box_id:b.id})));assert.equal(sat.station,'0');assert.equal(sat.project,'ORDSAT26024');
 await assert.rejects(save(rpc,sat,sat.boxes,[{id:randomUUID(),code:'BPZ7000001',qty:1,box:sat.boxes[0].id,project:'26011',station:'31300'}]),/destino|referência|não pertence/);
 await assert.rejects(db.query("update smart_private.physical_boxes set station='31400' where id=$1",[b.id]),/imutável/);
 await assert.rejects(db.query("insert into public.picking_documents(owner_id,responsible,project,station,boxes,items) values($1,'Teste direto','26011','31300',$2::jsonb,'[]')",[operator,JSON.stringify([{id:randomUUID(),name:'Volume',physical_box_id:b.id}])]),/projeto|estação/);
}finally{await db.close();}});
test('V3.3 destino fechado, origem compartilhada e comprovante congelado',async()=>{const {db,rpc}=await setup();try{
 let d=await material(rpc,await fresh(rpc)),e=await material(rpc,await fresh(rpc));const a=await rpc('create_physical_box',[d.id,randomUUID(),'Compartilhada'],['uuid','uuid','text']),b=await rpc('create_physical_box',[d.id,randomUUID(),'Transferência'],['uuid','uuid','text']);
 d=await save(rpc,d,d.boxes.map(v=>({...v,physical_box_id:a.id})));e=await save(rpc,e,e.boxes.map(v=>({...v,physical_box_id:a.id})));d=await confirm(rpc,d);e=await confirm(rpc,e);
 const review=await rpc('preview_physical_box_adjustment',[d.id,d.boxes[0].id,b.id],['uuid','uuid','uuid']);await rpc('adjust_confirmed_physical_box_link',[d.id,d.boxes[0].id,b.id,review.fingerprint,'Transferência do volume completo',true,randomUUID(),''],at);
 assert.equal((await rpc('get_physical_box',[a.id],['uuid'])).total_units,1);assert.equal((await rpc('get_physical_box',[a.id],['uuid'])).box.status,'in_use');assert.equal((await rpc('get_physical_box',[b.id],['uuid'])).total_units,1);
 const deliveryReview=await rpc('preview_box_delivery',[b.id,null],['uuid','text']);await rpc('close_physical_box',[b.id,deliveryReview.fingerprint,null,null],['uuid','text','text','text']);const snapshot=(await rpc('get_box_delivery',[b.id],['uuid'])).snapshot;
 assert.equal(snapshot.total_units,1);assert.equal(snapshot.items[0].document_id,d.id);
 await assert.rejects(rpc('preview_physical_box_adjustment',[d.id,d.boxes[0].id,a.id],['uuid','uuid','uuid']),/origem/);
 await assert.rejects(rpc('preview_physical_box_adjustment',[e.id,e.boxes[0].id,b.id],['uuid','uuid','uuid']),/destino/);
 assert.deepEqual((await rpc('get_box_delivery',[b.id],['uuid'])).snapshot,snapshot);
}finally{await db.close();}});
test('V3.3 transferência de um volume não move os demais volumes do romaneio',async()=>{const {db,rpc}=await setup();try{
 let d=await material(rpc,await fresh(rpc));const second={id:randomUUID(),name:'Segundo volume'};d=await save(rpc,d,[...d.boxes,second],[...d.items,{id:randomUUID(),code:'BPZ'+String(7100000+(++seq)),qty:2,box:second.id,project:d.project,station:d.station,source:'Manual'}]);
 const boxes=[];for(let i=0;i<3;i++)boxes.push(await rpc('create_physical_box',[d.id,randomUUID(),'Volume físico '+i],['uuid','uuid','text']));d=await save(rpc,d,d.boxes.map((v,i)=>({...v,physical_box_id:boxes[i].id})));d=await confirm(rpc,d);
 await assert.rejects(rpc('preview_physical_box_adjustment',[d.id,d.boxes[0].id,boxes[1].id],['uuid','uuid','uuid']),/outro volume/);
 const p=await rpc('preview_physical_box_adjustment',[d.id,d.boxes[0].id,boxes[2].id],['uuid','uuid','uuid']);await rpc('adjust_confirmed_physical_box_link',[d.id,d.boxes[0].id,boxes[2].id,p.fingerprint,'Transferência somente do primeiro volume',true,randomUUID(),''],at);
 assert.equal((await rpc('get_physical_box',[boxes[0].id],['uuid'])).total_units,0);assert.equal((await rpc('get_physical_box',[boxes[1].id],['uuid'])).total_units,2);assert.equal((await rpc('get_physical_box',[boxes[2].id],['uuid'])).total_units,1);
 const links=await rpc('get_physical_box_links',[d.id],['uuid']);assert.equal(links.find(l=>l.volume_id===second.id).current_box_id,boxes[1].id);
}finally{await db.close();}});
test('V3.3 regularização PDF conserva alocações e revisões documentais',async()=>{const {db,rpc}=await setup();try{
 const s=await staged(db,rpc,4,1,'VH99023'),imported=await rpc('confirm_pdf_import',[s.batch,JSON.stringify(s.selection)],['uuid','jsonb']);let d=await rpc('start_pdf_picking',[imported[0].id],['uuid']);
 await db.exec(`insert into public.project_managers(project_code,email,active,created_by,updated_by) values('26005','p@example.invalid',true,'${operator}','${operator}')`);const b=await rpc('create_physical_box',[d.id,randomUUID(),'PDF destino'],['uuid','uuid','text']);d=await confirm(rpc,d);
 const before=(await db.query('select jsonb_agg(to_jsonb(a) order by id) data from smart_private.pdf_order_allocations a')).rows[0].data;const review=await rpc('preview_physical_box_adjustment',[d.id,d.boxes[0].id,b.id],['uuid','uuid','uuid']);const args=[d.id,d.boxes[0].id,b.id,review.fingerprint,'Conferência do material importado',true,randomUUID(),''];await rpc('adjust_confirmed_physical_box_link',args,at);
 assert.deepEqual((await db.query('select jsonb_agg(to_jsonb(a) order by id) data from smart_private.pdf_order_allocations a')).rows[0].data,before);assert.equal((await rpc('get_physical_box',[b.id],['uuid'])).total_units,4);
 await assert.rejects(rpc('adjust_confirmed_physical_box_link',[...args.slice(0,3),'stale',...args.slice(4,6),randomUUID(),''],at),/mudou/);
}finally{await db.close();}});
test('V3.3 perfis, autoria, inativos, RLS e histórico imutável',async()=>{const {db,rpc}=await setup();try{
 const other='fa000000-0000-4000-8000-000000000003';await db.query('insert into auth.users(id,email) values($1,$2)',[other,'operator@example.invalid']);await db.query("insert into public.app_members(user_id,full_name,role) values($1,'Outro operador','operator')",[other]);const d=await fresh(rpc),b=await rpc('create_physical_box',[d.id,randomUUID(),'Perfil'],['uuid','uuid','text']);const args=[b.id,'Cadastro realizado por engano','',true,randomUUID()];
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[other]);await db.exec('set role authenticated');await assert.rejects(rpc('cancel_physical_box',args,cancelTypes),/autorizado/);assert.equal((await rpc('get_physical_box',[b.id],['uuid'])).box.can_cancel,false);await assert.rejects(db.query("update smart_private.physical_boxes set status='cancelled' where id=$1",[b.id]),/permission denied/);await db.exec('reset role');
 await db.query("update public.app_members set role='reader' where user_id=$1",[other]);await db.exec('set role authenticated');await assert.rejects(rpc('cancel_physical_box',args,cancelTypes),/autorizado|operador|consulta/i);assert.equal((await rpc('get_physical_box',[b.id],['uuid'])).box.can_close,false);await db.exec('reset role');
 await db.query('update public.app_members set active=false where user_id=$1',[other]);await assert.rejects(rpc('get_physical_box',[b.id],['uuid']),/autorizado|ativo/i);await db.query("select set_config('request.jwt.claim.sub',$1,false)",[operator]);
 const own=await rpc('create_and_bind_physical_box',[d.id,d.boxes[0].id,d.revision,randomUUID(),'Antecipada',false,'',randomUUID(),false],ct);await db.exec('set role authenticated');assert.equal((await rpc('cancel_physical_box',[own.box.id,'Caixa criada por engano','',true,randomUUID()],cancelTypes)).state,'completed');await db.exec('reset role');
 for(const name of ['physical_box_operations','physical_box_link_adjustments','physical_box_current_links','physical_box_usage','unbound_volume_approvals','physical_management_settings']){const r=(await db.query("select relrowsecurity,has_table_privilege('authenticated',oid,'INSERT,UPDATE,DELETE') can_write from pg_class where oid=$1::regclass",['smart_private.'+name])).rows[0];assert.equal(r.relrowsecurity,true);assert.equal(r.can_write,false);}
 const exposed=(await db.query("select p.oid::regprocedure::text signature,has_function_privilege('anon',p.oid,'EXECUTE') anon,has_function_privilege('authenticated',p.oid,'EXECUTE') authenticated from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('cancel_physical_box','adjust_confirmed_physical_box_link','create_and_bind_physical_box','get_physical_box_links')")).rows;assert.equal(exposed.length,4);assert.ok(exposed.every(r=>!r.anon&&r.authenticated));
}finally{await db.close();}});
