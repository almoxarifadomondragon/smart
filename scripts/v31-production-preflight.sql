-- READ ONLY. Run only against qrcpprvxjgcnlxyushsg after authenticating.
-- Export these results privately before considering migration installation.
select current_database(),version(),current_setting('statement_timeout') as editor_statement_timeout;
select rolname,rolconfig from pg_roles where rolname in ('authenticated','anon','authenticator');
select n.nspname,p.oid::regprocedure as signature,p.prosecdef,p.proconfig,p.proacl,pg_get_functiondef(p.oid) as definition
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname in ('public','smart_private') and p.proname in
 ('begin_pdf_import','stage_pdf_order','preview_pdf_import','confirm_pdf_import','save_picking_versioned','save_picking_impl',
 'guard_pdf_document','item_duplicate_review','preview_item_duplicates','cancel_pdf_import','review_pdf_order_line')
order by n.nspname,p.proname,p.oid;
select event_object_schema,event_object_table,trigger_name,action_timing,action_statement
from information_schema.triggers where event_object_schema='public' and event_object_table='picking_documents';
select schemaname,tablename,indexname,indexdef from pg_indexes
where schemaname='smart_private' and tablename in ('pdf_order_lines','pdf_order_allocations','pdf_import_files','pdf_import_batches');
select wait_event_type,wait_event,state,count(*) from pg_stat_activity
where datname=current_database() and pid<>pg_backend_pid() group by wait_event_type,wait_event,state;
select extname,extversion from pg_extension where extname in ('pg_stat_statements','pgcrypto');
-- If pg_stat_statements is installed, inspect its schema and aggregate timings separately.
-- Do not export raw query text: it can contain operational information.
select 'picking_documents' as resource,count(*) as rows,
 md5(coalesce(string_agg(md5(to_jsonb(d)::text),'' order by id),'')) as digest from public.picking_documents d
union all select 'pdf_order_lines',count(*),md5(coalesce(string_agg(md5(to_jsonb(d)::text),'' order by id),'')) from smart_private.pdf_order_lines d
union all select 'pdf_order_allocations',count(*),md5(coalesce(string_agg(md5(to_jsonb(d)::text),'' order by id),'')) from smart_private.pdf_order_allocations d
union all select 'physical_box_deliveries',count(*),md5(coalesce(string_agg(md5(to_jsonb(d)::text),'' order by physical_box_id),'')) from smart_private.physical_box_deliveries d;
-- These digests require distinguishing concurrent legitimate writes; never restore old
-- data just because a digest changed while operators were working.
