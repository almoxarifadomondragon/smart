import test from 'node:test';import assert from 'node:assert/strict';
import {readFileSync,readdirSync} from 'node:fs';import {randomUUID} from 'node:crypto';import {PGlite} from '@electric-sql/pglite';
import {boxChoices,emptyBoxChoices,demoBoxRecipients,BoxRecipientApproval,boxRecipientControls} from '../public/box-delivery-recipients.js';
const root=new URL('../',import.meta.url),sql=p=>readFileSync(new URL(p,root),'utf8');
test('Comprovante: escolhas explícitas, normalização, SAT e deduplicação na demonstração',()=>{
 const recipients=[{role:'PCP',email:'p@example.com'},{role:'Almoxarifado',email:'a@example.com'},{role:'Elétrica',email:'p@example.com'},{role:'Elétrica',email:'e@example.com'}];
 const managers=[{active:true,project_code:'26005',email:'g@example.com'},{active:true,project_code:'ORDSAT26024',email:'s@example.com'}];
 assert.deepEqual(boxChoices({sat_code:'ORDSAT26024',sat_emails:['s@example.com']}),emptyBoxChoices());
 assert.ok(!boxRecipientControls(emptyBoxChoices()).includes('checked'));
 for(const electrical of [false,true])for(const sat of [false,true]){const r=demoBoxRecipients('26005',recipients,managers,{send_to_electrical:electrical,send_to_sat:sat,sat_emails:[' G@EXAMPLE.COM ','x@example.com']});assert.equal(r.recipient_snapshot.emails.includes('e@example.com'),electrical);assert.equal(r.recipient_snapshot.emails.includes('x@example.com'),sat);assert.equal(r.recipient_snapshot.emails.filter(e=>e==='g@example.com').length,1);}
 assert.throws(()=>demoBoxRecipients('26005',recipients,managers,{send_to_sat:true}),/Informe o e-mail/);
 assert.deepEqual(demoBoxRecipients('ORDSAT26024',recipients,managers,{send_to_sat:true}).recipient_snapshot.emails,['a@example.com','p@example.com','s@example.com']);
});
test('Comprovante: resposta atrasada ou legado não aprova novas escolhas',async()=>{
 const a=new BoxRecipientApproval(),choices=emptyBoxChoices();let resolve;
 const old=a.review(choices,()=>new Promise(r=>resolve=r));a.invalidate();
 resolve({fingerprint:'old',recipient_snapshot:{choices}});assert.equal(await old,null);assert.equal(a.approved,null);
 await assert.rejects(a.review(choices,async()=>({fingerprint:'legacy',recipient_snapshot:{}})),/validar/);
 const result={fingerprint:'new',recipient_snapshot:{choices}};await a.review(choices,async()=>result);choices.send_to_sat=true;assert.equal(a.approved.choices.send_to_sat,false);
});
test('PostgreSQL comprovante: quatro combinações, SAT, fingerprint, histórico, reenvio e perfis',async()=>{
 const db=await PGlite.create();const admin=randomUUID(),operator=randomUUID(),reader=randomUUID();
 try{
 await db.exec(`create role anon;create role authenticated;create role service_role bypassrls;create schema auth;create table auth.users(id uuid primary key,email text);
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 grant usage on schema public,auth to anon,authenticated,service_role;grant execute on function auth.uid() to public;
 create schema storage;create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
 insert into auth.users values('${admin}','admin@example.invalid'),('${operator}','operator@example.invalid'),('${reader}','reader@example.invalid');`);
 await db.exec(sql('supabase/schema.sql'));for(const n of readdirSync(new URL('supabase/migrations/',root)).filter(n=>n.endsWith('.sql')).sort())await db.exec(sql('supabase/migrations/'+n));
 await db.exec(`insert into public.app_members(user_id,full_name,role) values('${admin}','Admin','admin'),('${operator}','Operador','operator'),('${reader}','Leitor','reader');
 insert into public.project_managers(project_code,email,created_by,updated_by) values('26005','g@example.com','${admin}','${admin}'),('ORDSAT26024','s@example.com','${admin}','${admin}');`);
 const actor=async(id,role='authenticated')=>{await db.exec('reset role');await db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);await db.exec('set role '+role);};
 const rpc=async(name,args,types)=>(await db.query(`select to_jsonb(public.${name}(${args.map((_,i)=>'$'+(i+1)+'::'+types[i]).join(',')})) value`,args)).rows[0].value;
 const normal=[{role:'PCP',email:'p@example.com'},{role:'Almoxarifado',email:'a@example.com'}];
 const save=rows=>rpc('set_recipients',[JSON.stringify(rows),true],['jsonb','boolean']);
 const preview=(id,choices=emptyBoxChoices(),reason=null)=>rpc('preview_box_delivery',[id,reason,JSON.stringify(choices)],['uuid','text','jsonb']);
 const close=(id,review,choices,reason=null)=>rpc('close_physical_box',[id,review.fingerprint,reason,'Observação preservada',JSON.stringify(choices)],['uuid','text','text','text','jsonb']);
 const make=async(project='26005',station='31050',sameBox)=>{
  await actor(operator);let d=await rpc('create_picking',[project,station],['text','text']);
  const box=sameBox||await rpc('create_physical_box',[d.id,randomUUID(),'Caixa teste'],['uuid','uuid','text']);d.boxes=d.boxes.map(b=>({...b,physical_box_id:box.id}));
  const item={id:randomUUID(),code:'BMA'+String(d.number).padStart(7,'0'),project,station,qty:2,box:d.boxes[0].id,invoice_number:'NF 123',supplier_name:'Fornecedor',manufacturer_reference:'REF-123'};
  d=await rpc('save_picking_versioned',[d.id,project,station,JSON.stringify(d.boxes),JSON.stringify([item]),d.revision],['uuid','text','text','jsonb','jsonb','bigint']);
  const rev=await rpc('preview_recipients',[d.id,'[]',null,false],['uuid','jsonb','text','boolean']);await rpc('finalize_picking',[d.id,'[]',null,rev.fingerprint,false],['uuid','jsonb','text','text','boolean']);return box;
 };
 await actor(admin);await save(normal);const box=await make();
 const plain=await preview(box.id);assert.equal(plain.recipient_snapshot.choices.send_to_electrical,false);
 await assert.rejects(preview(box.id,{...emptyBoxChoices(),send_to_electrical:true}),/Nenhum destinatário/);
 await assert.rejects(preview(box.id,{...emptyBoxChoices(),send_to_sat:true}),/Informe o e-mail/);
 await assert.rejects(preview(box.id,{...emptyBoxChoices(),send_to_sat:true,sat_emails:['bad']}),/válidos/);
 await assert.rejects(preview(box.id,{...emptyBoxChoices(),send_to_sat:true,sat_code:'26024'}),/válida/);
 await actor(admin);await save([...normal,{role:'Elétrica',email:'P@example.com'},{role:'Elétrica',email:'e@example.com'}]);await actor(operator);
 for(const electrical of [false,true])for(const sat of [false,true]){
  const choices=boxChoices({send_to_electrical:electrical,send_to_sat:sat,sat_emails:[' G@EXAMPLE.COM ','x@example.com']});const r=await preview(box.id,choices);
  assert.equal(r.recipient_snapshot.emails.includes('e@example.com'),electrical);assert.equal(r.recipient_snapshot.emails.includes('x@example.com'),sat);
  assert.equal(r.recipient_snapshot.emails.filter(e=>e==='p@example.com').length,1);assert.equal(r.recipient_snapshot.emails.filter(e=>e==='g@example.com').length,1);
  if(electrical)assert.ok(r.recipient_snapshot.roles.some(x=>x.role==='Elétrica'&&x.email==='p@example.com'));
 }
 const choices={...emptyBoxChoices(),send_to_electrical:true,send_to_sat:true,sat_code:'ORDSAT26024',sat_emails:['g@example.com']};
 const before=await preview(box.id,choices);await actor(admin);await save([...normal,{role:'Elétrica',email:'changed@example.com'}]);await actor(operator);
 await assert.rejects(close(box.id,before,choices),/conferência mudou/);assert.equal((await rpc('get_physical_box',[box.id],['uuid'])).box.status,'in_use');
 await make('26005','31050',box);const reviewed=await preview(box.id,choices);assert.equal(reviewed.snapshot.documents.length,2);assert.equal(reviewed.snapshot.items.length,2);
 const closed=await close(box.id,reviewed,choices);assert.equal(closed.created,true);assert.deepEqual(closed.delivery.recipient_snapshot,reviewed.recipient_snapshot);assert.equal(closed.delivery.observations,'Observação preservada');
 assert.equal((await close(box.id,plain,emptyBoxChoices())).created,false);
 await actor(admin);await save(normal);await actor(operator);const frozen=await rpc('get_box_delivery',[box.id],['uuid']);assert.deepEqual(frozen.recipient_snapshot,reviewed.recipient_snapshot);
 await actor(operator,'service_role');const claim=await rpc('claim_box_delivery_email',[box.id,operator],['uuid','uuid']);assert.deepEqual(claim.delivery.recipient_snapshot,reviewed.recipient_snapshot);
 await rpc('finish_box_delivery_email',[box.id,claim.token,'sent','mock-provider',null],['uuid','uuid','text','text','text']);
 const resend=await rpc('claim_box_delivery_email',[box.id,operator,randomUUID(),claim.token],['uuid','uuid','uuid','uuid']);assert.deepEqual(resend.delivery.recipient_snapshot,reviewed.recipient_snapshot);assert.equal(resend.is_copy,true);
 await db.exec('reset role');await assert.rejects(db.query("update smart_private.physical_box_deliveries set recipient_snapshot='{}' where physical_box_id=$1",[box.id]),/imutável/);
 await actor(admin);await save(normal);const satbox=await make('ORDSAT26024','0');const satReview=await preview(satbox.id,{...emptyBoxChoices(),send_to_sat:true});assert.equal(satReview.snapshot.box.station,'0');assert.equal(satReview.recipient_snapshot.emails.filter(e=>e==='s@example.com').length,1);assert.ok(satReview.recipient_snapshot.roles.some(r=>r.role==='SAT'));
 await close(satbox.id,satReview,{...emptyBoxChoices(),send_to_sat:true});
 // An uncatalogued SAT retains the existing administrative exception requirement.
 await db.exec('reset role');await db.query("update public.project_managers set active=false where project_code='ORDSAT26024'");
 await actor(admin);let missing=await rpc('create_picking',['ORDSAT26024','0'],['text','text']);
 const missingBox=await rpc('create_physical_box',[missing.id,randomUUID(),'SAT sem gestor'],['uuid','uuid','text']);
 const missingItem={id:randomUUID(),code:'BMA0099999',project:'ORDSAT26024',station:'0',qty:1,box:missing.boxes[0].id};
 missing.boxes[0].physical_box_id=missingBox.id;
 missing=await rpc('save_picking_versioned',[missing.id,missing.project,missing.station,JSON.stringify(missing.boxes),JSON.stringify([missingItem]),missing.revision],['uuid','text','text','jsonb','jsonb','bigint']);
 const reason='Exceção administrativa de homologação';
 const missingRecipients=await rpc('preview_recipients',[missing.id,'[]',reason,false],['uuid','jsonb','text','boolean']);
 await rpc('finalize_picking',[missing.id,'[]',reason,missingRecipients.fingerprint,false],['uuid','jsonb','text','text','boolean']);
 await assert.rejects(preview(missingBox.id,{...emptyBoxChoices(),send_to_sat:true}),/gestor ativo/);
 await assert.rejects(preview(missingBox.id,{...emptyBoxChoices(),send_to_sat:true},reason),/Informe o e-mail/);
 const manualChoices={...emptyBoxChoices(),send_to_sat:true,sat_emails:['manual@example.com']};
 const manualReview=await preview(missingBox.id,manualChoices,reason);assert.ok(manualReview.recipient_snapshot.emails.includes('manual@example.com'));
 assert.equal((await close(missingBox.id,manualReview,manualChoices,reason)).delivery.snapshot.box.project,'ORDSAT26024');
 await actor(reader);await assert.rejects(preview(box.id),/operadores/);await assert.rejects(close(box.id,plain,emptyBoxChoices()),/operadores/);
 await actor(operator);await db.exec('reset role');await db.query('update public.app_members set active=false where user_id=$1',[operator]);await actor(operator);await assert.rejects(preview(box.id),/operadores/);
 await db.exec('reset role;set role anon');await assert.rejects(preview(box.id),/permission denied/);
 }finally{await db.close();}
});
