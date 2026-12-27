-- CF-247 s2217 Engine-ValidatorBatchBound: the firing keeps inside the statement limit it really has (COORD-S1 release 306 §2, P0, 27 Dec 2026
-- 17:30 AEDT; a fix inside the approved Engine-ValidatorBatchBound, s1951, Platform Admin 14 Dec 2026 12:11, and PR-A A12; mandate §4).
-- Generic D74 check machinery; no catalogue value; no setting value changed.
-- Failing case (live, read by COORD-S1 17:22 to 17:28): job validator-batch was cancelled after 120 seconds at 15:07, 16:07 and 17:07 (and
--   validator-recheck at 14:41). The firing's budget validator_jobs.tick_seconds_max is 110 and the statement limit is 120 s. The tick started a
--   later run whenever it was predicted to end inside 110 s, from the slowest rate measured so far; a later run slower than that rate ran past
--   120 s and the whole firing was cancelled, so no outcome of any of its runs was saved.
-- What changes, in security.pilot_write_validator_tick_v1 only:
--   1. the statement limit the firing really has is read from the session (statement_timeout); the firing's end is its budget and never later
--      than that limit less a fixed margin of 30 seconds. A later run starts only when its predicted end stays inside that end, and is sized
--      from the time left to it (as s1951, with the same settings);
--   2. a run that still reaches the statement limit (a run slower than measured by more than the margin, or a cancel) is undone alone: the runs
--      before it keep their outcomes, the firing ends there and reports stopped_for statement_limit. Its receipts stay due for the next firing;
--   3. the firing reports statement_limit_s, margin_s and end_s beside its runs.
--   What each run validates, and how, is unchanged: the validator's qualified set (security.pilot_write_validator_md5_v1) and the D74 build key
--   are checked not to move, so the current qualification still counts and no job pauses. No job, schedule, setting, consumer object, spend or
--   writer is added or changed. Nothing dropped or deleted. No temporary objects.
-- Replaces: security.pilot_write_validator_tick_v1 (prosrc md5 d1c9834e85f9b8c729a52900abc52289, s1951)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2217-validator-statement-limit-contract.spec.mjs; rolled-back database test supabase/tests/s2217_validator_statement_limit.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure;
  if v is distinct from 'd1c9834e85f9b8c729a52900abc52289' then raise exception 's2217: security.pilot_write_validator_tick_v1 is not the s1951 body (%)', v; end if;
  perform set_config('s2217.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2217.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- the tick
create or replace function security.pilot_write_validator_tick_v1(p_kind text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_n integer := greatest(security.pipeline_num_v1('validator_jobs.runs_per_tick', 3)::int, 1);
  v_runs jsonb := '[]'::jsonb; r jsonb; i integer;
  v_t0 timestamptz := clock_timestamp(); v_budget numeric := security.pipeline_num_v1('validator_jobs.tick_seconds_max', 75); v_stop text;  -- s1666
  v_run_t0 timestamptz; v_longest numeric := 0;  -- PR-A A12: the longest run of this firing, in seconds
  -- s1951: each run is sized to the time left. The first run of a firing takes validator_jobs.receipts_first_run receipts; later runs take
  -- as many as the slowest measured seconds per receipt of this firing allow in validator_jobs.run_fill_percent of the time left, never more
  -- than validator_jobs.receipts_per_run_max. What each run validates, and how, is unchanged (the qualified set is not touched).
  v_first integer := greatest(security.pipeline_num_v1('validator_jobs.receipts_first_run', 20)::int, 1);
  v_cap integer := greatest(security.pipeline_num_v1('validator_jobs.receipts_per_run_max', 200)::int, 1);
  v_fill numeric := least(greatest(security.pipeline_num_v1('validator_jobs.run_fill_percent', 50), 1), 100) / 100.0;
  v_rate numeric; v_lim integer; v_secs numeric; v_did integer; v_left numeric;
  -- s2217 (release 306 §2): the statement limit the firing really has, read from the session (seconds; 0 or null: none), and the firing's end:
  -- its budget, and never later than that limit less a fixed margin
  v_stmt numeric; v_end numeric; v_cancelled boolean := false;
  v_margin constant numeric := 30;  -- fixed: room inside the statement limit for one run slower than measured to finish, and for the firing's own records
begin
  if p_kind is null or p_kind not in ('batch', 'recheck') then
    return jsonb_build_object('ok', false, 'code', 'UNKNOWN_KIND', 'kind', p_kind);
  end if;
  v_stmt := case when current_setting('statement_timeout') ~ '^[0-9]+$' then current_setting('statement_timeout')::numeric / 1000.0  -- fixed: a bare number is milliseconds
                 else extract(epoch from current_setting('statement_timeout')::interval) end;
  v_end := case when coalesce(v_stmt, 0) > 0 then least(v_budget, v_stmt - v_margin) else v_budget end;
  for i in 1 .. v_n loop
    v_left := v_end - extract(epoch from (clock_timestamp() - v_t0));  -- s2217: time left to the firing's end, not to the budget alone
    -- s1666: start another run only while the firing is inside its time budget
    if i > 1 and v_left <= 0 then v_stop := 'time_budget'; exit; end if;
    -- s1951: the size of this run from the measured seconds per receipt
    v_lim := case when v_rate is null then least(v_first, v_cap)
                  else least(v_cap, floor(v_left * v_fill / greatest(v_rate, 0.001))::int) end;  -- fixed: a floor on the rate avoids a division by zero
    -- PR-A A12, sized: only a run predicted to end inside the budget starts
    if i > 1 and (v_lim < 1 or v_lim * coalesce(v_rate, 0) >= v_left) then v_stop := 'predicted_overrun'; exit; end if;
    v_run_t0 := clock_timestamp();
    begin
      r := security.pilot_write_validator_run_v1(p_kind, v_lim);
    exception when query_canceled then
      -- s2217 (release 306 §2): the statement limit (or a cancel) was reached inside this run. Only this run is undone; the runs before it keep
      -- their outcomes, and the firing ends here instead of being cancelled as a whole. Its receipts stay due for the next firing.
      v_cancelled := true;
      r := jsonb_build_object('ok', false, 'code', 'STATEMENT_LIMIT', 'state', 'rolled_back');
    end;
    v_secs := extract(epoch from (clock_timestamp() - v_run_t0));
    v_longest := greatest(v_longest, v_secs);
    v_did := coalesce((r->>'validated')::int, 0) + coalesce((r->>'errors')::int, 0) + coalesce((r->'result'->>'deferred')::int, 0);
    if v_did > 0 then v_rate := greatest(coalesce(v_rate, 0), v_secs / v_did); end if;  -- the slowest measured rate of this firing
    v_runs := v_runs || jsonb_build_object('run', r->'run', 'ok', r->'ok', 'code', r->>'code', 'state', r->>'state', 'limit', v_lim, 'seconds', round(v_secs, 2),
                                           'validated', r->'validated', 'deferred', r->'result'->'deferred', 'errors', r->'errors');
    if v_cancelled then v_stop := 'statement_limit'; exit; end if;  -- s2217
    exit when not coalesce((r->>'ok')::boolean, false);  -- refused (R1 RUN_IN_PROGRESS, R5 NOT_QUALIFIED): stop
    exit when coalesce((r->>'validated')::int, 0) = 0 and coalesce((r->'result'->>'deferred')::int, 0) = 0;  -- nothing left
  end loop;
  return jsonb_build_object('ok', true, 'kind', p_kind, 'runs', v_runs, 'elapsed_ms', round(extract(epoch from (clock_timestamp() - v_t0)) * 1000), 'stopped_for', v_stop,
                            'longest_run_ms', round(v_longest * 1000), 'seconds_per_receipt', round(v_rate, 3),
                            'statement_limit_s', v_stmt, 'margin_s', v_margin, 'end_s', round(v_end, 2));  -- s2217
end$function$;

-- checks: the new body is live, and the validator's qualified set and the D74 build key did not move
do $post$
declare c text := pg_get_functiondef('security.pilot_write_validator_tick_v1(text)'::regprocedure);
begin
  if position('exception when query_canceled then' in c) = 0 or position('v_stop := ''statement_limit''' in c) = 0
     or position('least(v_budget, v_stmt - v_margin)' in c) = 0 then
    raise exception 's2217: the tick is not the new body'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2217.validator_md5', true) then
    raise exception 's2217: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2217.build_key', true) then
    raise exception 's2217: the D74 build key moved'; end if;
end $post$;
