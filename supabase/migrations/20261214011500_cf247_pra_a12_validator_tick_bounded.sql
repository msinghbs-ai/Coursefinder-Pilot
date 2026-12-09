-- CF-247 v7.2 PR-A item A12, part 2 (9 Dec 2026, PR-A fees build for COORD; Platform Admin 18:37 AEDT, part of PR-A approved by name 9 Dec 17:45).
-- The validator tick stays inside its time budget. Cron validator-batch (security.pilot_write_validator_tick_v1('batch')) failed at 07:22 UTC with
-- "canceling statement due to statement timeout" while it was inside
--   select count(*) from search.course_documents d where lower(d.course_stable_key)=... or lower(d.course_code)=... or d.course_id in (...)
-- That count is the identifier lookup of the frozen consumer functions public.website_v2_course and api.zoho_course_lookup_v1 (G3), reached
-- through the fee and intake consumer read-backs (security.fee_readback_v2, security.intake_readback_v1 -> website_v3_course, zoho_v3_course).
-- The OR with a sub-select makes it a sequential scan of search.course_documents (about 0.5 s a call, measured 9 Dec), so one read-back costs
-- about 2 s and a batch run with its 40 read-backs takes 25 to 47 s. The tick checked its budget (validator_jobs.tick_seconds_max) only before
-- starting a run, so a second or third run could carry the firing past the statement timeout, and the whole firing was rolled back.
-- The frozen functions are not changed (G3), and nothing in the validator's qualified set is changed (security.pilot_write_validator_md5_v1 covers
-- pilot_write_validate_batch_v1, pilot_write_validate_v1 and the validator.* settings; changing them would need a new qualification and would
-- hold every gate that waits on it). Instead the tick paces itself: it starts another run only when the time used so far plus the longest run of
-- this firing still fits in validator_jobs.tick_seconds_max. What each run validates, and how, is unchanged; receipts not reached stay due for
-- the next firing. The result names why it stopped (time_budget, or predicted_overrun).
-- Guards: the live body is md5-checked first. G1: no new job (the cron rows are unchanged). G2: no new number (the existing tick budget and the
-- run's own measured time). G3: no consumer object. No spend. No catalogue value. Nothing is dropped or deleted.
-- live md5 before: security.pilot_write_validator_tick_v1(text) prosrc 968c23b71783f9b048b7f6a69b1f32e2 (read 9 Dec 2026 19:00 AEDT).
-- Replaces: security.pilot_write_validator_tick_v1 (another run starts only when it is predicted to fit in the tick budget)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure) <> '968c23b71783f9b048b7f6a69b1f32e2' then
    raise exception 'A12: security.pilot_write_validator_tick_v1 is not the expected live body';
  end if;
end
$do$;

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
begin
  if p_kind is null or p_kind not in ('batch', 'recheck') then
    return jsonb_build_object('ok', false, 'code', 'UNKNOWN_KIND', 'kind', p_kind);
  end if;
  for i in 1 .. v_n loop
    -- s1666: start another run only while the firing is inside its time budget
    if i > 1 and extract(epoch from (clock_timestamp() - v_t0)) >= v_budget then v_stop := 'time_budget'; exit; end if;
    -- PR-A A12: and only when the longest run so far would still end inside it (a run cannot be stopped part way without changing what it validates)
    if i > 1 and extract(epoch from (clock_timestamp() - v_t0)) + v_longest >= v_budget then v_stop := 'predicted_overrun'; exit; end if;
    v_run_t0 := clock_timestamp();
    r := security.pilot_write_validator_run_v1(p_kind);
    v_longest := greatest(v_longest, extract(epoch from (clock_timestamp() - v_run_t0)));
    v_runs := v_runs || jsonb_build_object('run', r->'run', 'ok', r->'ok', 'code', r->>'code', 'state', r->>'state',
                                           'validated', r->'validated', 'deferred', r->'result'->'deferred', 'errors', r->'errors');
    exit when not coalesce((r->>'ok')::boolean, false);  -- refused (R1 RUN_IN_PROGRESS, R5 NOT_QUALIFIED): stop
    exit when coalesce((r->>'validated')::int, 0) = 0 and coalesce((r->'result'->>'deferred')::int, 0) = 0;  -- nothing left
  end loop;
  return jsonb_build_object('ok', true, 'kind', p_kind, 'runs', v_runs, 'elapsed_ms', round(extract(epoch from (clock_timestamp() - v_t0)) * 1000), 'stopped_for', v_stop,
                            'longest_run_ms', round(v_longest * 1000));
end $function$;
