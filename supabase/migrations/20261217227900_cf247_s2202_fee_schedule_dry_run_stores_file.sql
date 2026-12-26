-- CF-247 s2202 FeeSchedule-RegistrationState, part 2 (COORD-S1 release 257 §2, P0; inside the name approved by COORD-S1 in release 254 under the
-- Platform Admin's 26 Dec item 2 delegation). Generic engine; no university, address, course code, amount or year in this file.
-- No held PDF fee list could be switched on: fee-schedule-etl mode dry_run read the PDF's bytes but stored none (its record's evidence id was null),
-- and the state route compared the dry run's sha-256 with the newest stored copy of the address of any kind, which for a list read on demand is a
-- compressed text rendering. The check was right and had no file to match. This change, with fee-schedule-etl v0.9.33:
--   * fee-schedule-etl mode dry_run stores the exact bytes it read (direct or Firecrawl) through the capture path (svc_fee_schedule_capture_v1, one
--     evidence row per sha-256 and path, under the registered address; own site and robots.txt checked) and records that evidence id;
--   * security.fee_schedule_registration_state_set_v1 compares with the newest stored copy of the registered format: for a PDF list a copy stored
--     as a PDF (recorded type application/pdf, set from the file's own signature, and a .pdf object); for an HTML list a copy that is not a PDF;
--   * security.fee_schedule_dry_run_record_v1 also keeps the route read (via), the address read and the store outcome.
-- A held list still writes no fee. It activates nothing by itself. Signatures, grants and callers are unchanged.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No table, job or setting. No temporary objects. Spend: none.
-- Version 20261217227900 sits below the open #2574 (228000) and #2579 (229000) so neither needs a rename.
-- Replaces: security.fee_schedule_registration_state_set_v1 and security.fee_schedule_dry_run_record_v1 bodies (s2201; same signatures)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2202-fee-schedule-dry-run-stores-file-contract.spec.mjs; tests/uat/cf-247-ondemand-held-pdf-evidence.spec.mjs (QA, #2588);
--   rolled-back database test supabase/tests/s2202_fee_schedule_dry_run_stores_file.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

-- the live definitions are the s2201 ones this replaces
do $pre$
begin
  if md5(pg_get_functiondef('security.fee_schedule_registration_state_set_v1(text,text,text)'::regprocedure)) <> '522a6f8cc20e0bf80ddbaa4ad6b9cd61'
     or md5(pg_get_functiondef('security.fee_schedule_dry_run_record_v1(text,text[],uuid,text,jsonb)'::regprocedure)) <> '4c8a5f57a12e47b753b2c434c9100579' then
    raise exception 's2202 pre-check: a live definition is not the s2201 one this replaces';
  end if;
end $pre$;

create or replace function security.fee_schedule_dry_run_record_v1(p_schedule text, p_codes text[], p_evidence uuid, p_sha256 text, p_result jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare reg pipeline.fee_schedule_registrations; v_id bigint; v_codes jsonb := security.fee_schedule_codes_key_v1(p_codes); v_reg_codes jsonb;
        v_parsed integer;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule;
  if reg.schedule_key is null then raise exception 'INVALID_INPUT: no such fee list registration' using errcode = '22023'; end if;
  if reg.state = 'retired' then raise exception 'INVALID_INPUT: the registration is retired' using errcode = '22023'; end if;
  if coalesce(p_sha256, '') !~ '^[0-9a-f]{64}$' then raise exception 'INVALID_INPUT: the sha-256 of the bytes read is required' using errcode = '22023'; end if;
  if p_evidence is not null and not exists (select 1 from pipeline.evidence_artifacts e where e.id = p_evidence and e.content_hash = p_sha256 and e.source_url = reg.url) then
    raise exception 'INVALID_INPUT: the stored copy is not those bytes of the registered address' using errcode = '22023'; end if;
  if jsonb_typeof(p_result) is distinct from 'object' or jsonb_typeof(p_result->'parsed_rows') is distinct from 'number' then
    raise exception 'INVALID_INPUT: the dry run result names no rows parsed' using errcode = '22023'; end if;
  v_parsed := (p_result->>'parsed_rows')::numeric::integer;
  v_reg_codes := security.fee_schedule_codes_key_v1(reg.codes);
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fee_schedules', 'fee_schedule_dry_run', p_schedule,
          jsonb_build_object('schedule', p_schedule, 'codes_read', v_codes, 'registration_codes', v_reg_codes, 'codes_match', v_codes = v_reg_codes,
                             'evidence_id', p_evidence, 'sha256', p_sha256, 'parsed_rows', v_parsed,
                             'rejected_rows', p_result->'rejected_rows', 'parked', p_result->'parked', 'preview', p_result->'preview', 'conflicts', p_result->'conflicts',
                             'worker', p_result->'worker', 'read_via', p_result->'via', 'read_url', p_result->'read_url', 'store', p_result->'store',
                             'registration_state', reg.state, 'registration_updated_at', reg.updated_at, 'change_ref', 'CF-247 s2201 FeeSchedule-RegistrationState'),
          auth.uid())
  returning id into v_id;
  return jsonb_build_object('recorded', true, 'id', v_id, 'codes_match', v_codes = v_reg_codes, 'parsed_rows', v_parsed);
end $function$;

create or replace function security.fee_schedule_registration_state_set_v1(p_schedule text, p_state text, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare reg pipeline.fee_schedule_registrations; v_dry_id bigint; v_dry_sha text; v_after text; v_file text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(p_state, '') not in ('active', 'retired') then
    raise exception 'INVALID_INPUT: the state is active or retired (held is set only by registering)' using errcode = '22023'; end if;
  select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule for update;
  if reg.schedule_key is null then raise exception 'INVALID_INPUT: no such fee list registration' using errcode = '22023'; end if;
  if reg.state = 'retired' then raise exception 'INVALID_INPUT: a retired registration stays retired; register the list again' using errcode = '22023'; end if;
  if reg.state = p_state then raise exception 'INVALID_INPUT: the registration is already %', p_state using errcode = '22023'; end if;
  -- what is left: held -> active, held -> retired, active -> retired
  if p_state = 'active' then
    -- release 255 §1: the same file: the newest stored copy of the registered address
    -- release 257 §2 (s2202): of the registered format only. For a PDF list, a copy stored as a PDF (its recorded type, set from the file's own
    -- signature by the capture path, and a .pdf object, never a compressed text rendering); for an HTML list, a copy that is not a PDF. So a text
    -- rendering of the same address never decides it.
    select e.content_hash into v_file from pipeline.evidence_artifacts e
     where e.source_url = reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
       and (case when reg.format = 'html' then coalesce(e.mime_type, '') <> 'application/pdf'
                 else e.mime_type = 'application/pdf' and e.storage_path ~* '[.]pdf$' end)
     order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
    if v_file is null then raise exception 'INVALID_INPUT: no stored copy of the registered address in its registered format; run fee-schedule-etl mode dry_run, which stores the file it reads' using errcode = '22023'; end if;
    -- a dry run on record for the present codes and that file, made at or after the registration last changed, with rows parsed
    select e.id, e.detail->>'sha256' into v_dry_id, v_dry_sha
      from pipeline.admin_control_events e
     where e.area = 'fee_schedules' and e.action = 'fee_schedule_dry_run' and e.target = p_schedule
       and e.created_at >= reg.updated_at
       and e.detail->'codes_read' = security.fee_schedule_codes_key_v1(reg.codes)
       and e.detail->>'sha256' = v_file
       and coalesce((e.detail->>'parsed_rows')::integer, 0) > 0
     order by e.created_at desc, e.id desc limit 1;
    if v_dry_id is null then
      raise exception 'INVALID_INPUT: no dry run is on record for the present codes and the newest stored copy in the registered format since the registration last changed; run fee-schedule-etl mode dry_run first' using errcode = '22023';
    end if;
  end if;
  update pipeline.fee_schedule_registrations r set state = p_state, updated_at = now(), reason = left(btrim(p_reason), 500)
   where r.schedule_key = p_schedule
  returning r.state into v_after;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fee_schedules', 'fee_schedule_state', p_schedule,
          jsonb_build_object('before', jsonb_build_object('state', reg.state), 'after', jsonb_build_object('state', v_after), 'reason', btrim(p_reason),
                             'codes', security.fee_schedule_codes_key_v1(reg.codes), 'dry_run_event', v_dry_id, 'dry_run_sha256', v_dry_sha,
                             'change_ref', 'CF-247 s2201 FeeSchedule-RegistrationState',
                             'reverse', case when p_state = 'active'
                                             then format('select security.fee_schedule_registration_state_set_v1(%L, ''retired'', <reason>); then register the list again, held', p_schedule)
                                             else 'retired is final: register the list again, held (security.fee_schedule_register_v2), and dry-run it' end),
          auth.uid());
  return jsonb_build_object('ok', true, 'schedule', p_schedule, 'before', reg.state, 'after', v_after, 'dry_run_event', v_dry_id);
end $function$;

comment on function security.fee_schedule_registration_state_set_v1(text, text, text) is 'CF-247 s2201/s2202 FeeSchedule-RegistrationState: held -> active (only with a dry run on record for the present codes and the newest stored copy of the address in its registered format (a PDF list: a copy stored as a PDF) since the last change), held -> retired, active -> retired; retired is final. Platform Admin or the service, with a reason; logged with its reverse. Takes no fee off and deletes no row; activates nothing by itself.';
comment on function security.fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) is 'CF-247 s2201/s2202 FeeSchedule-RegistrationState: records one fee list dry run (codes read, stored copy, rows parsed, preview, route, address read, store outcome) as an admin_control_events row (fee_schedules / fee_schedule_dry_run). Service only; called by fee-schedule-etl mode dry_run.';
revoke all on function security.fee_schedule_registration_state_set_v1(text, text, text) from public, anon, authenticated;
revoke all on function security.fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) from public, anon, authenticated;

-- read-back
do $rb$
begin
  if pg_get_functiondef('security.fee_schedule_registration_state_set_v1(text,text,text)'::regprocedure) not like '%e.mime_type = ''application/pdf'' and e.storage_path ~* ''[.]pdf$''%' then
    raise exception 's2202 read-back: the state route does not compare the registered format'; end if;
  if pg_get_functiondef('security.fee_schedule_dry_run_record_v1(text,text[],uuid,text,jsonb)'::regprocedure) not like '%''store'', p_result->''store''%' then
    raise exception 's2202 read-back: the dry-run record does not keep the store outcome'; end if;
  if has_function_privilege('anon', 'security.fee_schedule_registration_state_set_v1(text,text,text)', 'execute')
     or has_function_privilege('anon', 'public.svc_fee_schedule_dry_run_record_v1(text,text[],uuid,text,jsonb)', 'execute') then
    raise exception 's2202 read-back: a route is open to anon'; end if;
end $rb$;
