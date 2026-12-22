-- CF-247 s2115 a cycle held only for an incomplete receipt is re-checked within a bounded wait (COORD-S1 release 99 §3), rolled back.
-- Test cycles are made inside the transaction from the shape of the newest live cycle (its country and universities; none is named), each held
-- HELD:INCOMPLETE_RECEIPT as security.mdg_cycle_admit_v1 records it. A job id with no job row counts as incomplete (s1619), so:
--   (1) a receipt that never completes: the cycle admit re-checks it and holds it again; a hold made before s2115 starts its wait at the first
--       re-check (receipt_held_at set, receipt_rechecks 1); the workflow's admit stage answers wait ("receipt re-check");
--   (2) the wait ends: with the hold older than mdg.held_cycle_close_hours, the admit answers recheck = wait_expired and leaves the cycle held with
--       its reason; the admit stage is held with the cycle's reason "(receipt wait ended)", so the run ends held;
--   (3) held first, receipt condition met later: the cycle's jobs now hold no incomplete receipt, and the next re-check admits it through the
--       normal path (state admitted, C23 receipts passed), with no hand step;
--   (4) control: a cycle held for another reason (HELD:SOURCE_OUTCOME_MISSING) is unchanged by the admit, and the admit stage still waits on it;
--       a reading cycle is checked as before.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare src pipeline.mdg_cycles; c1 uuid; c3 uuid; c4 uuid; run uuid; a jsonb; s jsonb; y pipeline.mdg_cycles; v_hours numeric;
begin
  select * into src from pipeline.mdg_cycles order by started_at desc limit 1;
  if src.id is null then raise exception 'test setup: no live cycle to take a shape from'; end if;
  v_hours := greatest(security.pipeline_num_v1('mdg.held_cycle_close_hours', 1), 1);
  select r.id into run from pipeline.university_runs r
   where r.trigger is distinct from 'changed_pages' and r.template_key is distinct from 'module.canary' order by r.started_at desc limit 1;
  if run is null then raise exception 'test setup: no workflow run to drive the admit stage'; end if;

  -- (1) a receipt that never completes (a job id with no job row), held before s2115 (no receipt_held_at)
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, report, requested_by, reason)
  values (src.country_id, src.provider_ids, 'held', jsonb_build_array(gen_random_uuid()),
          jsonb_build_object('stop', 'HELD:INCOMPLETE_RECEIPT (1 job(s) without a complete receipt; nothing admitted)'), 's2115 test', 's2115 test')
  returning id into c1;
  a := security.mdg_cycle_admit_v1(c1);
  select * into y from pipeline.mdg_cycles where id = c1;
  if y.state <> 'held' or a->>'stop' <> 'HELD:INCOMPLETE_RECEIPT' then raise exception '(1) an incomplete receipt was not held again: % %', y.state, a; end if;
  if (y.report->>'receipt_rechecks')::int <> 1 or not pg_input_is_valid(y.report->>'receipt_held_at', 'timestamp with time zone') then
    raise exception '(1) the first re-check did not start the wait: %', y.report; end if;
  if (y.report->>'receipt_held_at')::timestamptz < now() - interval '1 minute' then raise exception '(1) a pre-s2115 hold was dated in the past'; end if;
  a := security.mdg_cycle_admit_v1(c1);
  select * into y from pipeline.mdg_cycles where id = c1;
  if (y.report->>'receipt_rechecks')::int <> 2 or y.state <> 'held' then raise exception '(1) the second re-check was not counted: %', y.report; end if;
  update pipeline.university_runs set stage_state = coalesce(stage_state, '{}'::jsonb) || jsonb_build_object('cycle', c1) where id = run;
  s := security.workflow_stage_v1(run, 'admit', '{}'::jsonb);
  if s->>'status' <> 'wait' or s->>'reason' <> 'receipt re-check' then raise exception '(1) the admit stage did not re-check: %', s; end if;
  select * into y from pipeline.mdg_cycles where id = c1;
  if (y.report->>'receipt_rechecks')::int <> 3 or y.state <> 'held' then raise exception '(1) the admit stage re-check was not counted: %', y.report; end if;

  -- (2) the wait ends: the hold is older than mdg.held_cycle_close_hours
  update pipeline.mdg_cycles set report = report || jsonb_build_object('receipt_held_at', (now() - make_interval(secs => (v_hours * 3600)::int + 60))::text)
   where id = c1;
  a := security.mdg_cycle_admit_v1(c1);
  select * into y from pipeline.mdg_cycles where id = c1;
  if a->>'recheck' <> 'wait_expired' or y.state <> 'held' or y.report->>'stop' not like 'HELD:INCOMPLETE_RECEIPT%' then
    raise exception '(2) an expired wait was not reported held: % %', a, y.state; end if;
  if (y.report->>'receipt_rechecks')::int <> 3 then raise exception '(2) an expired wait re-checked the receipt'; end if;
  s := security.workflow_stage_v1(run, 'admit', '{}'::jsonb);
  if s->>'status' <> 'held' or s->>'reason' not like 'HELD:INCOMPLETE_RECEIPT%(receipt wait ended)' then raise exception '(2) the admit stage was not held: %', s; end if;

  -- (3) held first; later no job of the cycle lacks a complete receipt: the next re-check admits through the normal path
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, report, requested_by, reason)
  values (src.country_id, src.provider_ids, 'reading', jsonb_build_array(gen_random_uuid()), '{}'::jsonb, 's2115 test', 's2115 test')
  returning id into c3;
  a := security.mdg_cycle_admit_v1(c3);
  select * into y from pipeline.mdg_cycles where id = c3;
  if y.state <> 'held' or not pg_input_is_valid(y.report->>'receipt_held_at', 'timestamp with time zone') then
    raise exception '(3) a new hold did not record its time: % %', y.state, y.report; end if;
  update pipeline.mdg_cycles set jobs = '[]'::jsonb where id = c3;  -- the receipt condition is now met
  update pipeline.university_runs set stage_state = stage_state || jsonb_build_object('cycle', c3) where id = run;
  s := security.workflow_stage_v1(run, 'admit', '{}'::jsonb);
  select * into y from pipeline.mdg_cycles where id = c3;
  if s->>'status' <> 'wait' or y.state not in ('admitted', 'ended') or (y.report #>> '{c23,passed}') is distinct from 'true' then
    raise exception '(3) a completed receipt was not admitted through the normal path: % % %', s, y.state, y.report->'c23'; end if;

  -- (4) control: another hold reason is unchanged; the stage still waits on it
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, report, requested_by, reason)
  values (src.country_id, src.provider_ids, 'held', '[]'::jsonb, jsonb_build_object('stop', 'HELD:SOURCE_OUTCOME_MISSING (1 cohort key(s) without a source outcome)'),
          's2115 test', 's2115 test')
  returning id into c4;
  a := security.mdg_cycle_admit_v1(c4);
  select * into y from pipeline.mdg_cycles where id = c4;
  if a->>'note' <> 'already admitted' or y.state <> 'held' or y.report ? 'receipt_rechecks' then raise exception '(4) another hold was re-checked: % %', a, y.report; end if;
  update pipeline.university_runs set stage_state = stage_state || jsonb_build_object('cycle', c4) where id = run;
  s := security.workflow_stage_v1(run, 'admit', '{}'::jsonb);
  if s->>'status' <> 'wait' or s->>'reason' <> 'cycle held' then raise exception '(4) the admit stage changed for another hold: %', s; end if;

  raise exception 'CF-DBTEST-PASSED s2115 held receipt re-check (wait % h)', v_hours;
end $t$;
