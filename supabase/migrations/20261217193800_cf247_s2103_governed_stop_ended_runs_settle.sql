-- CF-247 s2103 Engine-ReaderGateMaintenance: the run start ignores ended runs and stops every other open run through the governed stop, verified,
-- before an on-demand read; settlement resolves ended runs from their recorded outcome (COORD-S1 release 93 §2, P0; S3-Build QA-7 04:20 and
-- QA-8 05:14 on #2440; release 91 §1 (a) and (c); MANDATE-V743 rule 6, on demand, not schedules).
--   * Defect 1 (downstream of s2102): security.university_run_start_v1's supersede and refusal both ignored ended_at. An ended 'planned' run had its
--     historical end and report rewritten; an ended 'fetching' run refused the read ("a run of this university is in progress"); an open automatic
--     run reading within the day refused instead of being stopped; an open automatic run older than a day passed with no recorded stop.
--   * Fix 1: a run whose ended_at is set is history: never superseded, never refusing; its end and report are kept exactly.
--   * Fix 2: only an open on-demand run working (fetching, reading or admitting) within the day keeps the university (one writer). The on-demand
--     route joins it (same steps) or refuses it (other steps) before the run start is reached (s2081).
--   * Fix 3: every other open run of the university (any trigger, state or age) is stopped through the governed stop (the s1658 supersede,
--     extended): state failed, ended_at, next_at and lease cleared, report.stop 'SUPERSEDED by run <new run>' with the stopped state, and one
--     receipt per stop in pipeline.admin_control_events (engine, run_stopped). The stop is verified (no open run of the university remains) before
--     the new run is written. A run whose admission cycle is still running is never stopped here: the start is refused STOP_NOT_VERIFIED and
--     nothing changes (no second writer).
--   * Fix 4: starts of one university are serialised across requests (a transaction advisory lock on the university, taken by the on-demand start
--     before it looks for an open run and again by the run start).
--   * Defect 2: security.ondemand_settle_v1 waited on any linked run whose state was not terminal, even one that had ended, so a request linked to
--     an ended run never settled and Admit now waited for ever.
--   * Fix 5: an ended run no longer holds settlement. Each run in the result carries its outcome: its terminal state, or 'ended_without_result'
--     for a run that ended without one, counted in the result; it adds nothing to admitted counts. A pending start still holds settlement.
-- No run is ended by this migration: open runs are stopped by the next on-demand start of their university. G3 untouched. Nothing dropped or
-- deleted. No catalogue value in code. No job, schedule or spend.
-- Replaces: the s1658 supersede limited to unfetched runs and the one-day age pass; the settlement wait on ended runs
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2103-governed-stop-ended-runs-contract.spec.mjs; rolled-back database test supabase/tests/s2103_governed_stop_ended_runs.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2103 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2103 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the run start: ended runs are history; every other open run is stopped through the governed stop, verified, before the new run
select pg_temp.cf_edit_def('security.university_run_start_v1(uuid,text)'::regprocedure, 'ff2024cc55a952b56e2ead846dd5a3af',
  array[
$o1$v_maps jsonb := '[]'::jsonb; v_m jsonb; v_gate jsonb;$o1$,
$o2$  -- s1658: a new run supersedes an open run that has fetched nothing yet ('mapping' or 'planned')
  update pipeline.university_runs r set state = 'failed', ended_at = now(), report = r.report || jsonb_build_object('stop', 'SUPERSEDED by run ' || v_run)
   where r.provider_id = p_provider and not r.sandbox and r.state in ('mapping', 'planned');
  if exists (select 1 from pipeline.university_runs r where r.provider_id = p_provider and not r.sandbox and r.state in ('fetching', 'reading', 'admitting')
               and r.started_at > now() - interval '1 day') then  -- fixed: a run older than a day no longer holds the university
    raise exception 'INVALID_INPUT: a run of this university is in progress' using errcode = '22023';
  end if;$o2$,
$o3$  return jsonb_build_object('run', v_run, 'modules', v_mods,$o3$],
  array[
$n1$v_maps jsonb := '[]'::jsonb; v_m jsonb; v_gate jsonb;
        v_stopped jsonb := '[]'::jsonb; v_cyc text;  -- CF-247 s2103$n1$,
$n2$  -- CF-247 s2103 (release 93 §2): one start per university at a time, across requests (the on-demand start takes the same lock first)
  perform pg_advisory_xact_lock(hashtextextended('university_run_start:' || p_provider::text, 0));
  -- a run whose ended_at is set is history: it is never superseded and never refuses; its end and report are kept exactly.
  -- only an open on-demand run working within the day keeps the university (one writer); the on-demand route joins or refuses it before this point
  if exists (select 1 from pipeline.university_runs r where r.provider_id = p_provider and not r.sandbox and r.ended_at is null
               and r.state in ('fetching', 'reading', 'admitting') and r.trigger = 'on_demand'
               and r.started_at > now() - interval '1 day') then  -- fixed: a run older than a day no longer holds the university
    raise exception 'INVALID_INPUT: a run of this university is in progress' using errcode = '22023';
  end if;
  -- a run whose admission cycle is still running is never stopped here: refused, nothing changed (no second writer)
  select r.id || ' (cycle ' || y.id || ', ' || y.state || ')' into v_cyc
    from pipeline.university_runs r join pipeline.mdg_cycles y
      on y.id = case when pg_input_is_valid(r.stage_state->>'cycle', 'uuid') then (r.stage_state->>'cycle')::uuid end or y.requested_by = 'workflow:' || r.id::text
   where r.provider_id = p_provider and not r.sandbox and r.ended_at is null and r.state not in ('done', 'failed', 'refused')
     and y.state not in ('ended', 'held')
   limit 1;
  if v_cyc is not null then
    raise exception 'INVALID_INPUT: STOP_NOT_VERIFIED: the open run % has an admission cycle still running', v_cyc using errcode = '22023';
  end if;
  -- the governed stop (s1658 supersede, extended to every open run of any trigger, state or age): the stop is recorded and bound to the new run
  with s as (
    update pipeline.university_runs r
       set state = 'failed', ended_at = now(), next_at = null, lease_until = null,
           report = coalesce(r.report, '{}'::jsonb) || jsonb_build_object('stop', 'SUPERSEDED by run ' || v_run, 'stopped_state', r.state,
                                                                          'stopped_by_run', v_run, 'stopped_at', now())
     where r.provider_id = p_provider and not r.sandbox and r.ended_at is null and r.state not in ('done', 'failed', 'refused')
    returning r.id, r.trigger, r.report->>'stopped_state' stopped_state),
  rc as (
    insert into pipeline.admin_control_events (area, action, target, detail)
    select 'engine', 'run_stopped', s.id::text,
           jsonb_build_object('run', s.id, 'trigger', s.trigger, 'stopped_state', s.stopped_state, 'stopped_by_run', v_run, 'provider_id', p_provider,
                              'rule', 'an on-demand start stops every other open run of the university through the governed stop (s2103)')
      from s
    returning target)
  select coalesce(jsonb_agg(jsonb_build_object('run', s.id, 'trigger', s.trigger, 'stopped_state', s.stopped_state)), '[]'::jsonb) into v_stopped
    from s where s.id::text in (select target from rc);
  -- verified stop: no open run of this university remains before the new run is written
  if exists (select 1 from pipeline.university_runs r where r.provider_id = p_provider and not r.sandbox and r.ended_at is null
               and r.state not in ('done', 'failed', 'refused')) then
    raise exception 'INVALID_INPUT: STOP_NOT_VERIFIED: an open run of this university remains after the stop' using errcode = '22023';
  end if;$n2$,
$n3$  return jsonb_build_object('run', v_run, 'stopped', v_stopped, 'modules', v_mods,$n3$]);

-- the on-demand start: the university is locked before its open run is looked for (two requests never make two writers)
select pg_temp.cf_edit_def('security.ondemand_start_one_v1(uuid,uuid)'::regprocedure, 'ade09b8b61f1f1f3164949a62fb5c71d',
  array[$o4$  v_reason := 'On-demand request ' || q.id || ' (s1795, s2076, s2083)';$o4$],
  array[$n4$  v_reason := 'On-demand request ' || q.id || ' (s1795, s2076, s2083)';
  -- CF-247 s2103 (release 93 §2): starts of one university are serialised across requests (the run start takes the same lock)
  perform pg_advisory_xact_lock(hashtextextended('university_run_start:' || p_provider::text, 0));$n4$]);

-- settlement: an ended run no longer holds a request; each run carries its recorded outcome, and an ended run without one is counted, never a success
select pg_temp.cf_edit_def('security.ondemand_settle_v1(uuid)'::regprocedure, '72994782050bb0ccce12f1122fe3ca21',
  array[
$o5$              and not exists (select 1 from pipeline.university_runs u where u.id = any(r.run_ids || r.joined_run_ids) and u.state not in ('done', 'failed', 'refused'))$o5$,
$o6$             'run_id', u.id, 'provider_id', u.provider_id, 'joined', u.id = any(q.joined_run_ids), 'state', u.state,$o6$,
$o7$      'settled_at', now(), 'runs', v_runs,$o7$],
  array[
$n5$              and not exists (select 1 from pipeline.university_runs u where u.id = any(r.run_ids || r.joined_run_ids) and u.state not in ('done', 'failed', 'refused')
                                and u.ended_at is null)  -- CF-247 s2103: an ended run is resolved from its recorded outcome$n5$,
$n6$             'run_id', u.id, 'provider_id', u.provider_id, 'joined', u.id = any(q.joined_run_ids), 'state', u.state,
             'outcome', case when u.state in ('done', 'failed', 'refused') then u.state else 'ended_without_result' end,  -- CF-247 s2103$n6$,
$n7$      'settled_at', now(), 'runs', v_runs,
      'ended_without_result', (select count(*) from jsonb_array_elements(v_runs) r where r->>'outcome' = 'ended_without_result'),  -- CF-247 s2103$n7$]);

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure);
  if strpos(d, 'where r.provider_id = p_provider and not r.sandbox and r.ended_at is null and r.state not in (''done'', ''failed'', ''refused'')') = 0
     or strpos(d, 'r.state in (''mapping'', ''planned'');') > 0 or strpos(d, 'STOP_NOT_VERIFIED') = 0 or strpos(d, 'pg_advisory_xact_lock') = 0
     or strpos(d, '''run_stopped''') = 0 then
    raise exception 's2103 read-back: the run start is not fixed'; end if;
  if strpos(pg_get_functiondef('security.ondemand_start_one_v1(uuid,uuid)'::regprocedure), 'pg_advisory_xact_lock(hashtextextended(''university_run_start:''') = 0 then
    raise exception 's2103 read-back: the on-demand start does not lock the university'; end if;
  d := pg_get_functiondef('security.ondemand_settle_v1(uuid)'::regprocedure);
  if strpos(d, 'and u.ended_at is null)  -- CF-247 s2103') = 0 or strpos(d, '''ended_without_result''') = 0 then
    raise exception 's2103 read-back: settlement still waits on ended runs'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2103 read-back: build drift is not empty'; end if;
end $rb$;
