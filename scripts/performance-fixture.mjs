// Disposable PGlite only. Never connects to a hosted database.
import {PGlite} from '@electric-sql/pglite';
import {readFileSync,readdirSync} from 'node:fs';import {randomUUID} from 'node:crypto';
export const root=new URL('../',import.meta.url),read=p=>readFileSync(new URL(p,root),'utf8');
export const operator='fa000000-0000-4000-8000-000000000001';
export async function fixture({baseline=false,database,through}={}){
 const db=database||await PGlite.create();
 await db.exec(`create role anon;create role authenticated;create role service_role bypassrls;create schema auth;
 create table auth.users(id uuid primary key,email text);create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 grant usage on schema public,auth to anon,authenticated,service_role;grant execute on function auth.uid() to public;
 create schema storage;create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
 insert into auth.users values('${operator}','benchmark@example.invalid');`);
 await db.exec(read('supabase/schema.sql'));
 for(const f of readdirSync(new URL('supabase/migrations/',root)).filter(f=>f.endsWith('.sql')&&(!through||f<through)&&(!baseline||f<'20261202')).sort())await db.exec(read('supabase/migrations/'+f));
 await db.exec(`insert into public.app_members(user_id,full_name,role) values('${operator}','Benchmark','operator');`);
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[operator]);
 const rpc=async(name,args,types)=>(await db.query(`select to_jsonb(public.${name}(${args.map((_,i)=>'$'+(i+1)+'::'+types[i]).join(',')})) value`,args)).rows[0].value;
 return {db,rpc};
}
export async function staged(db,rpc,count,groups=8,order='VH90001'){
 const batch=randomUUID(),file=randomUUID();
 const rows=Array.from({length:count},(_,i)=>({order,line:String(i+1),sequence:String(i+1),code:'BPZ'+String(i+1).padStart(7,'0'),project:'26005',station:String(31000+i%groups),description:'Peça sintética '+i,ordered:1,page:1,warnings:[],errors:[],supplier_name:'Fornecedor original',manufacturer_reference:'REF-'+i}));
 await rpc('begin_pdf_import',[batch],['uuid']);
 await db.query('insert into smart_private.pdf_import_files(id,batch_id,name,sha256,path,pages,parsed) values($1,$2,$3,$4,$5,1,$6::jsonb)',[file,batch,'synthetic.pdf','a'.repeat(64),operator+'/'+batch+'/synthetic.pdf',JSON.stringify({origin:'MONDRAGON-BRASIL',order,rows})]);
 return {batch,selection:rows.map((r,i)=>({file_id:file,index:i+1,quantity:1,project:r.project,station:r.station,description:r.description,reason:''}))};
}
