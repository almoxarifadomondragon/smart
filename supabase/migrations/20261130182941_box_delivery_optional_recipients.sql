begin;
set local lock_timeout='5s';

-- New explicit signature: legacy callers retain their existing behavior.
create function public.preview_box_delivery(p_id uuid,p_reason text,p_options jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare review jsonb; recipients jsonb; roles jsonb; emails jsonb; electrical jsonb:='[]';
 sat_emails jsonb:='[]'; additional jsonb; sat_code text; destination text; manager public.project_managers;
 send_electrical boolean; send_sat boolean; choices jsonb;
begin
 perform smart_private.require_operator();
 if jsonb_typeof(p_options) is distinct from 'object' or exists(
  select 1 from jsonb_object_keys(p_options) k where k not in ('send_to_electrical','send_to_sat','sat_code','sat_emails'))
  or jsonb_typeof(p_options->'send_to_electrical') is distinct from 'boolean'
  or jsonb_typeof(p_options->'send_to_sat') is distinct from 'boolean'
  or jsonb_typeof(p_options->'sat_code') is distinct from 'string'
  or jsonb_typeof(p_options->'sat_emails') is distinct from 'array'
 then raise exception 'Escolhas de destinatários inválidas.';end if;
 send_electrical:=(p_options->>'send_to_electrical')::boolean;
 send_sat:=(p_options->>'send_to_sat')::boolean;
 additional:=p_options->'sat_emails';sat_code:=smart_private.destination_code(p_options->>'sat_code');
 if length(sat_code)>26 or (sat_code<>'' and sat_code !~ '^ORDSAT[0-9]{1,20}$')
  or jsonb_array_length(additional)>30 or exists(select 1 from jsonb_array_elements(additional) e
   where jsonb_typeof(e) is distinct from 'string' or length(btrim(e#>>'{}'))>254
   or btrim(e#>>'{}') !~ '^[A-Za-z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$')
 then raise exception 'Informe uma Ordem SAT válida e até 30 e-mails SAT válidos.';end if;
 if not send_sat and (sat_code<>'' or jsonb_array_length(additional)>0) then
  raise exception 'Desmarque SAT sem enviar endereços adicionais.';end if;
 -- Existing review performs the physical checks, directory locks and required distribution.
 review:=smart_private.box_delivery_review(p_id,p_reason);
 recipients:=review->'recipient_snapshot';roles:=recipients->'roles';
 if send_electrical then
  if not exists(select 1 from public.notification_recipients where role='Elétrica') then
   raise exception using errcode='P4222',message='Nenhum destinatário da Elétrica está cadastrado. Cadastre um e-mail em Configurações ou desmarque esta opção para continuar.';
  end if;
  if (select count(*) from public.notification_recipients where role='Elétrica')>30 or exists(
   select 1 from public.notification_recipients where role='Elétrica' and (length(btrim(email))>254
    or btrim(email) !~ '^[A-Za-z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$'))
  then raise exception 'Confira os destinatários cadastrados na Elétrica.';end if;
  select jsonb_agg(email order by email) into electrical from
   (select distinct lower(btrim(email)) email from public.notification_recipients where role='Elétrica') x;
  select roles||jsonb_agg(jsonb_build_object('role','Elétrica','email',email) order by email)
   into roles from jsonb_array_elements_text(electrical) email;
 end if;
 if send_sat then
  destination:=review->'snapshot'->'box'->>'project';
  if sat_code='' and destination ~ '^ORDSAT[0-9]+$' then sat_code:=destination;end if;
  -- A normal project never selects an unrelated SAT implicitly.
  if sat_code<>'' then select * into manager from public.project_managers where active and project_code=sat_code;end if;
  select coalesce(jsonb_agg(email order by email),'[]') into additional from
   (select distinct lower(btrim(e)) email from jsonb_array_elements_text(additional) e) x;
  select coalesce(jsonb_agg(email order by email),'[]') into sat_emails from (
   select value email from jsonb_array_elements_text(additional)
   union select manager.email where manager.id is not null
  ) x;
  if jsonb_array_length(sat_emails)=0 then raise exception using errcode='P4223',
   message='Informe o e-mail do responsável SAT que deverá receber o comprovante ou desmarque esta opção.';end if;
  if exists(select 1 from jsonb_array_elements_text(sat_emails) e where length(e)>254 or
   e !~ '^[A-Za-z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$') then raise exception 'E-mail SAT inválido.';end if;
  select roles||jsonb_agg(jsonb_build_object('role','SAT','email',email) order by email)
   into roles from jsonb_array_elements_text(sat_emails) email;
 end if;
 choices:=jsonb_build_object('send_to_electrical',send_electrical,'send_to_sat',send_sat,
  'sat_code',nullif(sat_code,''),'sat_emails',case when send_sat then additional else '[]'::jsonb end,'sat_manager_id',manager.id);
 select jsonb_agg(email order by email) into emails from
  (select distinct lower(btrim(r->>'email')) email from jsonb_array_elements(roles) r) x;
 review:=review||jsonb_build_object('recipient_snapshot',recipients||jsonb_build_object(
  'roles',roles,'emails',emails,'choices',choices,'electrical',electrical,'sat',sat_emails));
 return review||jsonb_build_object('fingerprint',encode(sha256(convert_to(review::text,'UTF8')),'hex'));
end $$;

CREATE OR REPLACE FUNCTION public.close_physical_box(p_id uuid, p_expected text, p_reason text, p_observations text, p_options jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare box smart_private.physical_boxes; review jsonb; delivery smart_private.physical_box_deliveries;
 observations text:=nullif(replace(replace(p_observations,chr(13)||chr(10),chr(10)),chr(13),chr(10)),'');
begin
 perform smart_private.require_operator();
 -- Saves take document then box locks. Closing must never lock document rows.
 select * into box from smart_private.physical_boxes where id=p_id for update;
 if not found then raise exception 'Caixa física não encontrada.'; end if;
 if box.status='closed' then
  return smart_private.physical_box_public(box)||jsonb_build_object('delivery',public.get_box_delivery(p_id),'created',false);
 end if;
 review:=public.preview_box_delivery(p_id,p_reason,p_options);
 if p_expected is distinct from review->>'fingerprint' then
  raise exception using errcode='P4091',message='A conferência mudou ou está ausente. Confira a caixa novamente.';
 end if;
 if char_length(observations)>2000 or translate(observations,chr(10)||chr(9),'') ~ '[[:cntrl:]]' then
  raise exception 'Observações inválidas. Informe até 2.000 caracteres de texto.';
 end if;
 insert into smart_private.physical_box_deliveries(physical_box_id,closed_at,closed_by,closed_by_name,snapshot,recipient_snapshot,observations)
 values(p_id,clock_timestamp(),auth.uid(),review->>'closed_by_name',review->'snapshot',review->'recipient_snapshot',observations)
 returning * into delivery;
 update smart_private.physical_boxes set status='closed',updated_at=delivery.closed_at where id=p_id returning * into box;
 insert into smart_private.audit_log(actor_id,action,target_id,details)
 values(auth.uid(),'physical_box.close',p_id::text,jsonb_build_object(
  'code',box.code,'project',box.project,'station',box.station,
  'item_count',jsonb_array_length(delivery.snapshot->'items'),'documents',delivery.snapshot->'documents',
  'recipient_choices',delivery.recipient_snapshot->'choices','recipient_roles',delivery.recipient_snapshot->'roles',
  'has_observations',observations is not null,'exception_reason',delivery.recipient_snapshot->'exception_reason'));
 return smart_private.physical_box_public(box)||jsonb_build_object('delivery',public.get_box_delivery(p_id),'created',true);
end $function$;
revoke all on function public.preview_box_delivery(uuid,text,jsonb),public.close_physical_box(uuid,text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.preview_box_delivery(uuid,text,jsonb),public.close_physical_box(uuid,text,text,text,jsonb) to authenticated;
commit;
