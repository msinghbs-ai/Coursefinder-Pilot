-- Guards: CF-247 s2217 Engine-ValidatorBatchBound, the statement limit (COORD-S1 release 306 §2, P0). Rolled back.
-- Reproduces 27 Dec's case: a later run slower than the first run's rate. Inside this transaction only, security.pilot_write_validator_run_v1 is
-- replaced by a stand-in that sleeps its size times a chosen seconds-per-receipt (one rate for the first run, another for the later runs) and
-- records one row in pipeline.pilot_write_validator_runs; the tick under test is the migration's own. The settings the tick reads are set here.
-- Each firing is its own statement with a real statement limit of 36 s (so the firing's end is 36 - 30 = 6 s).
--   (A) first run 20 receipts at 0.05 s, later runs at 0.3 s (six times slower). The s1951 tick sized the second run from its 110 s budget
--       (200 receipts, 60 s at the slower rate) and was cancelled at 36 s with nothing saved. Now the second run is sized to the 6 s end
--       (at most 50 receipts, predicted at most 2.5 s, actual about 15 s), the firing ends cleanly (stopped_for time_budget) inside the limit, and both runs' rows
--       are kept;
--   (B) later runs at 1 s a receipt: the second run (50 receipts, 50 s) reaches the real 36 s statement limit. Only that run is undone: the
--       firing returns stopped_for statement_limit, the first run's row is kept and the second run's row is not;
--   (C) the tick reads the session's own limit (statement_limit_s, end_s), and the validator's qualified set is unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

create or replace function security.pilot_write_validator_run_v1(p_kind text, p_limit integer default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_call int := coalesce(nullif(current_setting('s2217.calls', true), ''), '0')::int + 1; v_rate numeric; v_run bigint;
begin
  perform set_config('s2217.calls', v_call::text, true);
  v_rate := case when v_call = 1 then current_setting('s2217.rate_first')::numeric else current_setting('s2217.rate_later')::numeric end;
  perform pg_sleep(p_limit * v_rate);
  insert into pipeline.pilot_write_validator_runs (kind, state, requested_limit, finished_at, result)
  values (p_kind, 'done', p_limit, now(), jsonb_build_object('s2217_case', current_setting('s2217.case'), 's2217_call', v_call)) returning id into v_run;
  return jsonb_build_object('ok', true, 'run', v_run, 'kind', p_kind, 'state', 'done', 'validated', p_limit, 'errors', 0, 'result', jsonb_build_object('deferred', 0));
end $f$;

do $setup$
begin
  update pipeline.platform_toolset_settings set value = to_jsonb(110) where toolset_key = 'pipeline' and key = 'validator_jobs.tick_seconds_max';
  update pipeline.platform_toolset_settings set value = to_jsonb(3) where toolset_key = 'pipeline' and key = 'validator_jobs.runs_per_tick';
  update pipeline.platform_toolset_settings set value = to_jsonb(20) where toolset_key = 'pipeline' and key = 'validator_jobs.receipts_first_run';
  update pipeline.platform_toolset_settings set value = to_jsonb(200) where toolset_key = 'pipeline' and key = 'validator_jobs.receipts_per_run_max';
  update pipeline.platform_toolset_settings set value = to_jsonb(50) where toolset_key = 'pipeline' and key = 'validator_jobs.run_fill_percent';
  perform set_config('s2217.md5', security.pilot_write_validator_md5_v1(), true);
end $setup$;

-- (A) a later run six times slower than the first
select set_config('s2217.case', 'A', true), set_config('s2217.calls', '0', true), set_config('s2217.rate_first', '0.05', true), set_config('s2217.rate_later', '0.3', true);
set local statement_timeout = '36s';  -- fixed: the firing's real statement limit in this case
select set_config('s2217.result_a', security.pilot_write_validator_tick_v1('batch')::text, true);
set local statement_timeout = '95s';  -- fixed: back to the test's own limit

-- (B) a later run that reaches the statement limit
select set_config('s2217.case', 'B', true), set_config('s2217.calls', '0', true), set_config('s2217.rate_first', '0.05', true), set_config('s2217.rate_later', '1', true);
set local statement_timeout = '36s';  -- fixed: the firing's real statement limit in this case
select set_config('s2217.result_b', security.pilot_write_validator_tick_v1('batch')::text, true);
set local statement_timeout = '95s';  -- fixed: back to the test's own limit

do $t$
declare a jsonb := current_setting('s2217.result_a')::jsonb; b jsonb := current_setting('s2217.result_b')::jsonb; v_out text := '';
begin
  -- (A)
  if (a->>'ok')::boolean is not true or a->>'stopped_for' is distinct from 'time_budget' or jsonb_array_length(a->'runs') <> 2
     or (a#>>'{runs,0,limit}')::int <> 20 or (a#>>'{runs,1,limit}')::int not between 1 and 50 or (a->>'elapsed_ms')::numeric >= 36000 then
    raise exception 's2217 (A): %', a; end if;
  if (select count(*) from pipeline.pilot_write_validator_runs x where x.result->>'s2217_case' = 'A') <> 2 then
    raise exception 's2217 (A): the two runs'' rows are not kept'; end if;
  v_out := v_out || 'A second run sized ' || (a#>>'{runs,1,limit}') || ' (not 200), ended ' || round((a->>'elapsed_ms')::numeric / 1000, 1) || ' s, time_budget, 2 rows kept; ';
  -- (B)
  if (b->>'ok')::boolean is not true or b->>'stopped_for' is distinct from 'statement_limit' or jsonb_array_length(b->'runs') <> 2
     or b#>>'{runs,1,code}' is distinct from 'STATEMENT_LIMIT' or (b#>>'{runs,0,ok}')::boolean is not true then
    raise exception 's2217 (B): %', b; end if;
  if (select count(*) from pipeline.pilot_write_validator_runs x where x.result->>'s2217_case' = 'B' and x.result->>'s2217_call' = '1') <> 1
     or exists (select 1 from pipeline.pilot_write_validator_runs x where x.result->>'s2217_case' = 'B' and x.result->>'s2217_call' = '2') then
    raise exception 's2217 (B): the first run''s row is not kept alone'; end if;
  v_out := v_out || 'B second run reached the limit at ' || (b#>>'{runs,1,seconds}') || ' s and was undone alone, first run kept, statement_limit; ';
  -- (C)
  if (a->>'statement_limit_s')::numeric <> 36 or (a->>'end_s')::numeric <> 6 or (a->>'margin_s')::numeric <> 30 then
    raise exception 's2217 (C): the limit was not read: %', a; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2217.md5') then
    raise exception 's2217 (C): the validator qualified set moved'; end if;
  v_out := v_out || 'C limit 36 s read, end 6 s, qualified set unchanged; ';
  raise exception 'CF-DBTEST-PASSED s2217: %', v_out;
end $t$;
