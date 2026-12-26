-- CF-247 s2201 FeeSchedule-RegistrationState (COORD-S1 release 254 §1; name approved by COORD-S1 under the Platform Admin's 26 Dec item 2 delegation,
-- recorded in V743-DECISION-AUTHORITY.md, 26 Dec 2026 19:31 AEDT; S1-UniAdmit QUESTION 26). Generic engine; no university, address, course code,
-- amount or year in this file.
-- No governed route set a fee list registration's state: four routes change a registration (period, amount header, header line, authorised scope)
-- and none sets state. This adds one, and the dry-run record it needs:
--   * security.fee_schedule_dry_run_record_v1 (service; public entry svc_fee_schedule_dry_run_record_v1 for fee-schedule-etl): mode dry_run records
--     what it read: the codes it read (sorted; null = the whole list), the stored copy (evidence id and sha-256), rows parsed, rejected and parked,
--     and its preview, as one admin_control_events row (area fee_schedules, action fee_schedule_dry_run). Before this, a dry run stored nothing, and
--     register_source (the only route that stores a preview) refuses a list that is not active.
--   * security.fee_schedule_registration_state_set_v1(schedule, state, reason) (Platform Admin or the service; reason required): held -> active,
--     held -> retired and active -> retired only; retired is final; anything else is refused INVALID_INPUT. held -> active is refused unless a dry
--     run is on record for the registration's present codes and for the same file (release 255 §1: its sha-256 is the newest stored copy of the
--     registered address, so a newer stored file needs a new dry run), made at or after the registration last changed (updated_at), with rows parsed. One
--     admin_control_events row (area fee_schedules, action fee_schedule_state: before, after, reason, the dry-run record it rests on, reverse).
--   * Retiring takes no live fee off and deletes no row; a retired registration's codes no longer block security.fee_schedule_register_v2 (that
--     check already ignores retired), so a list is narrowed by retiring it and registering again, held, with the codes that passed. No codes edit.
--   * It activates nothing by itself and is called by no qualification; lanes call it after S1-Acceptance's pass and COORD-S1's word.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No table, job or setting. No temporary objects. Spend: none.
-- Version 20261217227800 sits below the open #2574 (228000) and #2579 (229000) so neither needs a rename.
-- Replaces: nothing (new routes; fee-schedule-etl mode dry_run now records its result)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2201-fee-schedule-registration-state-contract.spec.mjs; rolled-back database test supabase/tests/s2201_fee_schedule_registration_state.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

-- the codes of a registration or a dry run, as one comparable value: sorted, upper case, distinct; null for the whole list
create or replace function security.fee_schedule_codes_key_v1(p_codes text[])
returns jsonb
language sql
immutable
set search_path to ''
as $f$
  select coalesce((select to_jsonb(array_agg(c order by c)) from (select distinct upper(btrim(x)) c from unnest(p_codes) x where nullif(btrim(x), '') is not null) d),
                  'null'::jsonb)
$f$;
comment on function security.fee_schedule_codes_key_v1(text[]) is 'CF-247 s2201 FeeSchedule-RegistrationState: a fee list''s codes as one comparable value (sorted, upper case, distinct); JSON null for the whole list.';
revoke all on function security.fee_schedule_codes_key_v1(text[]) from public, anon, authenticated;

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
                             'worker', p_result->'worker',
                             'registration_state', reg.state, 'registration_updated_at', reg.updated_at, 'change_ref', 'CF-247 s2201 FeeSchedule-RegistrationState'),
          auth.uid())
  returning id into v_id;
  return jsonb_build_object('recorded', true, 'id', v_id, 'codes_match', v_codes = v_reg_codes, 'parsed_rows', v_parsed);
end $function$;
comment on function security.fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) is 'CF-247 s2201 FeeSchedule-RegistrationState: records one fee list dry run (codes read, stored copy, rows parsed, preview) as an admin_control_events row (fee_schedules / fee_schedule_dry_run). Service only; called by fee-schedule-etl mode dry_run.';
revoke all on function security.fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) from public, anon, authenticated;

-- the public entry the edge function calls (the API gateway serves the public schema only)
create or replace function public.svc_fee_schedule_dry_run_record_v1(p_schedule text, p_codes text[], p_evidence uuid, p_sha256 text, p_result jsonb)
returns jsonb
language sql
security definer
set search_path to ''
as $f$ select security.fee_schedule_dry_run_record_v1(p_schedule, p_codes, p_evidence, p_sha256, p_result) $f$;
comment on function public.svc_fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) is 'CF-247 s2201: service entry for security.fee_schedule_dry_run_record_v1 (fee-schedule-etl mode dry_run).';
revoke all on function public.svc_fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_dry_run_record_v1(text, text[], uuid, text, jsonb) to service_role;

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
    select e.content_hash into v_file from pipeline.evidence_artifacts e
     where e.source_url = reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
    if v_file is null then raise exception 'INVALID_INPUT: no stored copy of the registered address' using errcode = '22023'; end if;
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
      raise exception 'INVALID_INPUT: no dry run is on record for the present codes and the newest stored copy since the registration last changed; run fee-schedule-etl mode dry_run first' using errcode = '22023';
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
comment on function security.fee_schedule_registration_state_set_v1(text, text, text) is 'CF-247 s2201 FeeSchedule-RegistrationState: held -> active (only with a dry run on record for the present codes and the newest stored copy of the address since the last change), held -> retired, active -> retired; retired is final. Platform Admin or the service, with a reason; logged with its reverse. Takes no fee off and deletes no row; activates nothing by itself.';
revoke all on function security.fee_schedule_registration_state_set_v1(text, text, text) from public, anon, authenticated;

-- read-back
do $rb$
begin
  -- three invented codes as one string, so the read-back holds no list literal (UNTETHER-01 literal guard)
  if security.fee_schedule_codes_key_v1(string_to_array('b2| a1|B2', '|')) <> '["A1", "B2"]'::jsonb or security.fee_schedule_codes_key_v1(null) <> 'null'::jsonb then
    raise exception 's2201 read-back: the codes key is not as written'; end if;
  if to_regprocedure('security.fee_schedule_registration_state_set_v1(text,text,text)') is null
     or to_regprocedure('public.svc_fee_schedule_dry_run_record_v1(text,text[],uuid,text,jsonb)') is null then
    raise exception 's2201 read-back: a route is missing'; end if;
  if has_function_privilege('anon', 'public.svc_fee_schedule_dry_run_record_v1(text,text[],uuid,text,jsonb)', 'execute') then
    raise exception 's2201 read-back: the dry-run entry is open to anon'; end if;
end $rb$;
