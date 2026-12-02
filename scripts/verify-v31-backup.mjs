// Restores a private snapshot only into a fresh, in-memory PGlite database.
// This script accepts no connection URL and never connects to Supabase.
import {fixture,operator} from './performance-fixture.mjs';import {readFileSync,writeFileSync} from 'node:fs';
const backup=JSON.parse(readFileSync('tmp/v31-production-backup.json','utf8'));
const names=['public.app_members','public.notification_recipients','public.project_managers','public.picking_documents','smart_private.physical_boxes','smart_private.physical_box_deliveries','smart_private.email_attempts','smart_private.physical_box_delivery_email_attempts','smart_private.pdf_import_batches','smart_private.pdf_import_files','smart_private.pdf_order_lines','smart_private.pdf_order_allocations','smart_private.user_invites','smart_private.audit_log'];
const {db}=await fixture({baseline:true});const results=[];
try{
 await db.exec('truncate '+names.join(',')+' restart identity cascade');
 const ids=new Set([operator]);for(const rows of Object.values(backup.tables))for(const row of rows)for(const key of ['user_id','owner_id','actor_id','created_by','updated_by','closed_by'])if(typeof row[key]==='string'&&/^[a-f0-9-]{36}$/.test(row[key]))ids.add(row[key]);
 for(const id of ids)await db.query('insert into auth.users(id) values($1) on conflict do nothing',[id]);
 for(const name of names){const rows=backup.tables[name];if(!rows)throw Error('Tabela não capturada: '+name);
 const [schema,table]=name.split('.');const columns=(await db.query("select column_name from information_schema.columns where table_schema=$1 and table_name=$2 and is_generated='NEVER' order by ordinal_position",[schema,table])).rows.map(r=>'"'+r.column_name+'"');
 await db.query('insert into '+name+'('+columns.join(',')+') overriding system value select '+columns.map(c=>'r.'+c).join(',')+' from jsonb_populate_recordset(null::'+name+',$1::jsonb) r',[JSON.stringify(rows)]);
 const actual=(await db.query('select coalesce(jsonb_agg(to_jsonb(t)),\'[]\') data from '+name+' t')).rows[0].data;
 const normalize=rows=>rows.map(row=>JSON.stringify(Object.fromEntries(Object.entries(row).sort(([a],[b])=>a.localeCompare(b))))).sort();
 if(JSON.stringify(normalize(actual))!==JSON.stringify(normalize(rows)))throw Error('Restauração divergente: '+name);results.push({table:name,rows:rows.length,restored:true});}
 await db.exec(readFileSync('supabase/migrations/20261202131318_performance_v31.sql','utf8'));
 await db.exec(readFileSync('tmp/v31-rollback-functions.sql','utf8'));
 for(const name of names){const expected=backup.tables[name];const actual=(await db.query('select coalesce(jsonb_agg(to_jsonb(t)),\'[]\') data from '+name+' t')).rows[0].data;
  const same=(await db.query('select $1::jsonb @> $2::jsonb and $2::jsonb @> $1::jsonb equal',[JSON.stringify(expected),JSON.stringify(actual)])).rows[0].equal;
  if(!same||actual.length!==expected.length)throw Error('Roundtrip alterou dados: '+name);}
 console.log(JSON.stringify({tables:results,migration_and_function_rollback_preserved_rows:true}));writeFileSync('tmp/v31-backup-restore-verification.json',JSON.stringify({tables:results,migration_and_function_rollback_preserved_rows:true},null,2));
}finally{await db.close();}
