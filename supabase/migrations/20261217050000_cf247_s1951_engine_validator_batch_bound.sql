-- CF-247 s1951: Engine-ValidatorBatchBound (each validator run sized to the time left, so a firing always commits its progress).
-- Approval (RULE 0.1): Platform Admin, 14 Dec 2026 12:11 AEDT, "Approve Engine-ValidatorBatchBound and UI-AdmissionDiagnosticsCohort"
--   (PC-V73-20261214-05, relayed by SS-Programme-Control); priority PA-P0-ADMISSION-RECOVERY-01 (14 Dec 2026 12:58 AEDT).
-- Failing case before (S1-Build fixture, admin docs/platform/globaled-pim/v7.3/evidence/s1build/s1951_fixture.sql): the tick paced itself only
--   between runs (A12), and its first run always took the batch default (validator.batch_size receipts, with up to
--   validator.consumer_readbacks_per_run consumer read-backs). A first run longer than the statement timeout rolls back the whole firing,
--   and the next firing takes the same newest receipts again: on the fixture (300 receipts, 0.05 s each, timeout 4 s) eight firings
--   validated 0. Live: validator-batch failed 96 times in 24 hours (13 to 14 Dec; Scheduled jobs: "ran out of time").
-- What changes (generic engine; no catalogue value; the validator's qualified set is not touched, checked at the end):
--   security.pilot_write_validator_tick_v1 passes a size to each run: the first run of a firing takes validator_jobs.receipts_first_run
--   receipts; each later run takes as many as the slowest measured seconds per receipt of this firing allow in
--   validator_jobs.run_fill_percent of the time left, at most validator_jobs.receipts_per_run_max. A run predicted to overrun does not
--   start. Receipts not reached stay due for the next firing, so none is skipped; a receipt validated in a run has its outcome, so no
--   run of the firing takes it again; a cancelled firing rolls back as before and the next firing continues. Fixture after: 49 receipts
--   per firing, all 300 validated once in 7 firings, and after a cancelled firing 300 of 300, 0 duplicates, 0 missing.
--   What each run validates, and how, is unchanged (security.pilot_write_validator_run_v1 and the validator functions are not changed).
--   No job, schedule, consumer object, spend or writer is added or changed. Nothing is dropped or deleted.
-- Replaces: security.pilot_write_validator_tick_v1 (prosrc md5 0c9359e75fc4beee4a9680b0a9f76497, PR-A A12).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure;
  if v is distinct from '0c9359e75fc4beee4a9680b0a9f76497' then raise exception 's1951: security.pilot_write_validator_tick_v1 is not the reviewed body (%)', v; end if;
  perform set_config('s1951.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s1951.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values
 ('pipeline', 'validator_jobs.receipts_first_run', 'Write validator: receipts in the first run of a firing',
  'The first run of a validator-batch or validator-recheck firing validates at most this many receipts, so the firing measures its own speed before it takes more. Lower it if a firing still runs out of time.',
  'number', to_jsonb(20), 1, 2000, 'receipts', 1104, 'Job sizes', 'security.pilot_write_validator_tick_v1, jobs validator-batch and validator-recheck (s1951)', 'CF-247 s1951 Engine-ValidatorBatchBound (Platform Admin named approval, 14 Dec 2026 12:11)'),
 ('pipeline', 'validator_jobs.receipts_per_run_max', 'Write validator: most receipts in one run of a firing',
  'A later run of a firing takes as many receipts as its measured speed allows, but never more than this.',
  'number', to_jsonb(200), 1, 2000, 'receipts', 1105, 'Job sizes', 'security.pilot_write_validator_tick_v1, jobs validator-batch and validator-recheck (s1951)', 'CF-247 s1951 Engine-ValidatorBatchBound (Platform Admin named approval, 14 Dec 2026 12:11)'),
 ('pipeline', 'validator_jobs.run_fill_percent', 'Write validator: share of the time left a later run may use',
  'A later run of a firing is sized to end within this share of the time the firing has left, at the slowest speed measured in the firing.',
  'number', to_jsonb(50), 1, 100, 'percent', 1106, 'Job sizes', 'security.pilot_write_validator_tick_v1, jobs validator-batch and validator-recheck (s1951)', 'CF-247 s1951 Engine-ValidatorBatchBound (Platform Admin named approval, 14 Dec 2026 12:11)')
on conflict do nothing;

-- 2. the tick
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
begin
  if p_kind is null or p_kind not in ('batch', 'recheck') then
    return jsonb_build_object('ok', false, 'code', 'UNKNOWN_KIND', 'kind', p_kind);
  end if;
  for i in 1 .. v_n loop
    v_left := v_budget - extract(epoch from (clock_timestamp() - v_t0));
    -- s1666: start another run only while the firing is inside its time budget
    if i > 1 and v_left <= 0 then v_stop := 'time_budget'; exit; end if;
    -- s1951: the size of this run from the measured seconds per receipt
    v_lim := case when v_rate is null then least(v_first, v_cap)
                  else least(v_cap, floor(v_left * v_fill / greatest(v_rate, 0.001))::int) end;  -- fixed: a floor on the rate avoids a division by zero
    -- PR-A A12, sized: only a run predicted to end inside the budget starts
    if i > 1 and (v_lim < 1 or v_lim * coalesce(v_rate, 0) >= v_left) then v_stop := 'predicted_overrun'; exit; end if;
    v_run_t0 := clock_timestamp();
    r := security.pilot_write_validator_run_v1(p_kind, v_lim);
    v_secs := extract(epoch from (clock_timestamp() - v_run_t0));
    v_longest := greatest(v_longest, v_secs);
    v_did := coalesce((r->>'validated')::int, 0) + coalesce((r->>'errors')::int, 0) + coalesce((r->'result'->>'deferred')::int, 0);
    if v_did > 0 then v_rate := greatest(coalesce(v_rate, 0), v_secs / v_did); end if;  -- the slowest measured rate of this firing
    v_runs := v_runs || jsonb_build_object('run', r->'run', 'ok', r->'ok', 'code', r->>'code', 'state', r->>'state', 'limit', v_lim, 'seconds', round(v_secs, 2),
                                           'validated', r->'validated', 'deferred', r->'result'->'deferred', 'errors', r->'errors');
    exit when not coalesce((r->>'ok')::boolean, false);  -- refused (R1 RUN_IN_PROGRESS, R5 NOT_QUALIFIED): stop
    exit when coalesce((r->>'validated')::int, 0) = 0 and coalesce((r->'result'->>'deferred')::int, 0) = 0;  -- nothing left
  end loop;
  return jsonb_build_object('ok', true, 'kind', p_kind, 'runs', v_runs, 'elapsed_ms', round(extract(epoch from (clock_timestamp() - v_t0)) * 1000), 'stopped_for', v_stop,
                            'longest_run_ms', round(v_longest * 1000), 'seconds_per_receipt', round(v_rate, 3));
end$function$;

-- 3. checks: the validator's qualified set and the D74 build key did not move
do $post$ begin
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s1951.validator_md5', true) then
    raise exception 's1951: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s1951.build_key', true) then
    raise exception 's1951: the D74 build key moved'; end if;
end $post$;
