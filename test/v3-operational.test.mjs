import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,readdirSync,existsSync,writeFileSync} from 'node:fs';
import {randomUUID} from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
import {readOrderPdf,groupOrderRows} from '../public/pdf-orders.js';
import {parseQR} from '../public/domain.js';
import {applySupplier,supplierSuggestions,destination} from '../public/item-metadata.js';
import {createManifestPdf} from '../public/manifest-pdf.js';
import {PDFDocument} from '../public/vendor/pdf-lib/pdf-lib.esm.min.js';
const dir=process.env.SMART_PDF_FIXTURES||'C:/Users/sn1078588/Downloads';
const sources=[['YD22037 - ORDSAT26024 BP26010 - MECTROL.pdf','YD22037','80794',23,64],['EZ22102 - BP26005 - MECTROL.pdf','EZ22102','80794',2,70],['EZ22109 - BP26010 BP26011 ORDSAT26024 - FESTO.pdf','EZ22109','80110',34,142],['VH21347 - BP26005 - MAK.pdf','VH21347','26521',56,321],['VH21353 - BP26005 - MAK.pdf','VH21353','26521',21,73],['VH21715 - BP25024 - MAK.pdf','VH21715','26521',6,6]];
const real=sources.every(([name])=>existsSync(dir+'/'+name));
async function parsed(name){globalThis.DOMMatrix ||= class {};return readOrderPdf(new File([readFileSync(dir+'/'+name)],'Documento.pdf'));}
test('V3: seis conteúdos reais, nome independente, fornecedor, RefFab, SAT e distribuições', {skip:!real},async()=>{
 for(const [name,order,supplier,lines,qty] of sources){const p=await parsed(name);assert.equal(p.order,order);assert.equal(p.supplier_code,supplier);assert.equal(p.supplier_name,supplier==='26521'?'MONDRAGON ASSEMBLY KUNSHAN CO., LTD':supplier==='80110'?'FESTO BRASIL LTDA':'MECTROL DO BRASIL COMERCIAL LTDA');assert.equal(p.rows.length,lines);assert.equal(p.rows.reduce((n,r)=>n+r.ordered,0),qty);assert.ok(p.rows.every(r=>!r.errors.length));assert.ok(p.rows.every(r=>r.supplier_name===p.supplier_name));assert.ok(!/Rua:|CNPJ|Tlf|E-mail/i.test(p.supplier_name));assert.match(p.buyer,/OLIVEIRA|DIAS|LELLIS/i);
  if(order==='YD22037'){const rows=p.rows.filter(r=>r.code==='BMA0000497');assert.deepEqual(rows.map(r=>[r.project,r.station,r.ordered]),[['26010','31300',4],['26010','31100',4],['26010','31400',16],['ORDSAT26024','0',3]]);assert.equal(p.rows.find(r=>r.line==='15').page,2);assert.equal(p.rows.find(r=>r.line==='15').code,'BMA0000714');}
  if(order==='EZ22102'){assert.equal(p.rows[0].manufacturer_reference,'MGN12-CZ-FC');assert.equal(p.rows[0].drawing_code,'');}
  if(order==='EZ22109'){assert.ok(groupOrderRows(p.rows).some(g=>g.project==='ORDSAT26024'&&g.station==='0'));assert.ok(groupOrderRows(p.rows).some(g=>g.project==='ORDSAT26030'&&g.station==='0'));assert.ok(p.rows.some(r=>r.reconciliation_warnings?.length));}
  if(order==='VH21715')assert.ok(p.rows.some(r=>r.drawing_code.split('-')[1]!==r.station));
  if(order==='VH21353'){const r=p.rows.find(r=>r.code==='BPZ0043229');assert.equal(r.drawing_code,'BP26005-31100-007');assert.equal(r.station,'31100');}
 }
});
test('V3: QR SAT real, fornecedor opcional, seleção em lote e NF independente',()=>{
 const qr=parseQR('180$BMA0000491$ORDSAT26024$$10,00$22109$26');assert.equal(qr.project,'ORDSAT26024');assert.equal(qr.station,'0');assert.equal(qr.purchase_order,'22109');assert.equal(parseQR('Art: BPZ0043229; Dest: ORDSAT26030; QTY: 1').station,'0');assert.throws(()=>destination('ORDSAT26024','31300'),/estação 0/);
 const items=[{id:'a',code:'BMA0000001',invoice_number:'NF1',supplier_name:''},{id:'b',code:'BPZ0000002',invoice_number:'NF2',supplier_name:'Empresa B'}];
 const first=applySupplier(items,['a','b'],'Empresa A',{onlyEmpty:true});assert.equal(first.changed,1);assert.equal(first.items[1].supplier_name,'Empresa B');assert.equal(first.items[0].invoice_number,'NF1');assert.equal(items[0].supplier_name,'');
 assert.throws(()=>applySupplier(items,['b'],'Empresa A'),/Confirme/);const second=applySupplier(items,['b'],'Empresa A',{replace:true});assert.equal(second.changed,1);assert.equal(second.items[0].supplier_name,'');assert.equal(second.items[1].invoice_number,'NF2');assert.deepEqual(supplierSuggestions([{items:second.items}]),['Empresa A']);
});
test('V3: PDF compartilhado representa fornecedores diversos, BP e quebras de página',async()=>{
 const doc={number:999,project:'ORDSAT26024',station:'0',status:'confirmed',responsible:'Operador de Teste',confirmed_at:'2026-11-30T12:00:00Z',boxes:[{id:'b',name:'Caixa 01'}],items:Array.from({length:25},(_,n)=>({id:String(n),code:n%2?'BMA0000001':'BPZ0000002',qty:n+1,box:'b',supplier_name:n%3?'Fornecedor A':'Fornecedor B',manufacturer_reference:n%2?'MGN12-CZ-FC':'BP26005-31100-007',source_order:'YD22037',source_line:String(n+1),invoice_number:'NF-TESTE',operator:'Operador',scanned_at:'2026-11-30T12:00:00Z'}))};
 const bytes=await createManifestPdf(doc),pdf=await PDFDocument.load(bytes);assert.ok(pdf.getPageCount()>1);assert.equal(new TextDecoder().decode(bytes.slice(0,5)),'%PDF-');writeFileSync('tmp/v3-manifest-proof.pdf',bytes);
});
test('V3 PostgreSQL: SAT, fornecedor auditado, permissões, saldos e destinatários congelados',async()=>{
 const db=await PGlite.create(),actor='dd000000-0000-4000-8000-000000000001',reader='dd000000-0000-4000-8000-000000000002';
 const call=async(name,args=[],types=[])=>(await db.query(`select to_jsonb(public.${name}(${args.map((_,i)=>'$'+(i+1)+'::'+types[i]).join(',')})) v`,args)).rows[0].v;
 const role=async(id=actor)=>{await db.exec('reset role');await db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);await db.exec('set role authenticated');};
 const save=(d,items)=>call('save_picking_versioned',[d.id,d.project,d.station,JSON.stringify(d.boxes),JSON.stringify(items),d.revision],['uuid','text','text','jsonb','jsonb','bigint']);
 try{
  await db.exec(`create role anon;create role authenticated;create role service_role bypassrls;create schema auth;create table auth.users(id uuid primary key,email text);create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;grant usage on schema public,auth to anon,authenticated,service_role;grant execute on function auth.uid() to public;create schema storage;create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);insert into auth.users values('${actor}','o@example.invalid'),('${reader}','r@example.invalid');`);
  await db.exec(readFileSync(new URL('../supabase/schema.sql',import.meta.url),'utf8'));for(const name of readdirSync(new URL('../supabase/migrations/',import.meta.url)).filter(n=>n.endsWith('.sql')).sort())await db.exec(readFileSync(new URL('../supabase/migrations/'+name,import.meta.url),'utf8'));
  await db.exec(`insert into public.app_members(user_id,full_name,role,active) values('${actor}','Operador','operator',true),('${reader}','Leitor','reader',true);insert into public.notification_recipients(role,email) values('PCP','p@example.invalid'),('Almoxarifado','a@example.invalid'),('Elétrica','e@example.invalid');`);
  await role();await assert.rejects(call('create_picking',['ORDSAT26024','31300'],['text','text']),/Destino inválido/);let d=await call('create_picking',['ORDSAT26024','0'],['text','text']);
  d=await save(d,[{id:randomUUID(),code:'BPZ0000001',project:d.project,station:d.station,qty:1,box:d.boxes[0].id,source:'QR',invoice_number:'NF1',supplier_name:''}]);
  d=await save(d,d.items.map(i=>({...i,supplier_name:'Fornecedor A',manufacturer_reference:'MGN12-CZ-FC'})));assert.equal(d.items[0].supplier_name,'Fornecedor A');assert.equal(d.items[0].invoice_number,'NF1');assert.equal(d.items[0].drawing_code,'');
  const history=await call('search_picking_documents_v3',[null,null,null,null,null,null,1,'all','Fornecedor A',null,null],['text','text','text','text','date','date','integer','text','text','text','text']);assert.equal(history.total,1);
  await assert.rejects(call('preview_recipients',[d.id,'[]',null,false],['uuid','jsonb','text','boolean']),/Ordem SAT/);
  const snapshot=await call('preview_recipients',[d.id,'["sat@example.invalid"]',null,true],['uuid','jsonb','text','boolean']);assert.ok(snapshot.emails.includes('sat@example.invalid'));assert.ok(snapshot.cc.includes('e@example.invalid'));
  d=await call('finalize_picking',[d.id,'["sat@example.invalid"]',null,snapshot.fingerprint,true],['uuid','jsonb','text','text','boolean']);assert.equal(d.status,'confirmed');assert.equal(d.items[0].supplier_name,'Fornecedor A');await assert.rejects(save(d,d.items.map(i=>({...i,supplier_name:'Alterado'}))),/confirmado/);
  await role(reader);await assert.rejects(call('create_picking',['ORDSAT26024','0'],['text','text']),/operadores/);await assert.rejects(call('supplier_suggestions'),/operadores/);
  await db.exec('reset role');assert.ok(Number((await db.query("select count(*) n from smart_private.audit_log where action='picking.supplier'")).rows[0].n)>=1);
  if(real){await role();const p=await parsed(sources[0][0]),batch=randomUUID();await call('begin_pdf_import',[batch],['uuid']);await db.exec('reset role;set role service_role');const file=await call('stage_pdf_order',[actor,batch,'qualquer.pdf',p.hash,actor+'/'+batch+'/'+p.hash+'.pdf',p.pages,JSON.stringify(p)],['uuid','uuid','text','text','text','integer','jsonb']);await role();const selection=p.rows.map((r,i)=>({file_id:file,index:i+1,quantity:r.ordered,project:r.project,station:r.station,description:r.description,reason:''}));const result=await call('confirm_pdf_import',[batch,JSON.stringify(selection)],['uuid','jsonb']);assert.equal(result.reduce((n,g)=>n+g.items,0),23);assert.deepEqual(await call('confirm_pdf_import',[batch,JSON.stringify(selection)],['uuid','jsonb']),result);
   const target=result.find(g=>g.project==='ORDSAT26024');let imported=await call('start_pdf_picking',[target.id],['uuid']);assert.equal(imported.items[0].source_order,'YD22037');assert.equal(imported.items[0].supplier_code,'80794');assert.ok(imported.items[0].manufacturer_reference);await assert.rejects(save(imported,imported.items.map((i,n)=>n?i:{...i,manufacturer_reference:'FALSO'})),/imutável/);await assert.rejects(save(imported,imported.items.map((i,n)=>n?i:{...i,qty:999})),/reserva/);
   imported=await save(imported,imported.items.map((i,n)=>n?i:{...i,supplier_name:'Fornecedor corrigido',supplier_code:''}));assert.equal(imported.items[0].supplier_name,'Fornecedor corrigido');assert.equal(imported.items[0].source_order,'YD22037');
  }
 }finally{await db.close();}
});
