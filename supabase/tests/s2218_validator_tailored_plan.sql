-- Guards: CF-247 s2218 Engine-ValidatorBatchBound, the tailored plan (COORD-S1 release 307 §2 (a) and (c)). Rolled back.
--   (G) before: in this session, with plan_cache_mode = force_generic_plan, one call of security.pilot_write_validate_batch_v1 for 5 receipts
--       (the generic plan the sixth execution would take). Timed, and stopped at a 45 s limit if it is slower than that;
--   (A) the tick with the migration's setting: eight rounds of 5 receipts in the same session (the receipt query runs eight times, and the
--       session's cached plan for it is already the generic one from (G)). Every round finishes, none takes long, and the firing ends well inside
--       its end. The rounds' seconds are reported;
--   (P) the added planning: the same 15 due receipts' worth of work, timed with security.pilot_write_validate_v1 under the session default after
--       five warm-up calls, and under force_custom_plan; the difference per receipt is reported;
--   (C) the tick carries the setting and the validator's qualified set is unchanged (the current qualification still counts).
-- Ends with CF-DBTEST-PASSED and the timings. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '45s';  -- fixed: (G) is stopped here if the generic plan is slower

do $g$
declare t timestamptz := clock_timestamp(); v_note text := 'finished';
begin
  perform set_config('plan_cache_mode', 'force_generic_plan', true);
  begin
    perform security.pilot_write_validate_batch_v1(5);
  exception when query_canceled then v_note := 'stopped at the 45 s limit';
  end;
  perform set_config('plan_cache_mode', 'auto', true);
  perform set_config('s2218.generic', format('%s s (%s)', round(extract(epoch from clock_timestamp() - t)::numeric, 1), v_note), true);
end $g$;

set local statement_timeout = '45s';  -- fixed: the firing's limit in (A) (its end is 45 - 30 = 15 s)
do $a$
declare r jsonb;
begin
  update pipeline.platform_toolset_settings set value = to_jsonb(8) where toolset_key = 'pipeline' and key = 'validator_jobs.runs_per_tick';
  update pipeline.platform_toolset_settings set value = to_jsonb(5) where toolset_key = 'pipeline' and key = 'validator_jobs.receipts_first_run';
  update pipeline.platform_toolset_settings set value = to_jsonb(5) where toolset_key = 'pipeline' and key = 'validator_jobs.receipts_per_run_max';
  update pipeline.platform_toolset_settings set value = to_jsonb(100) where toolset_key = 'pipeline' and key = 'validator_jobs.run_fill_percent';
  update pipeline.platform_toolset_settings set value = to_jsonb(110) where toolset_key = 'pipeline' and key = 'validator_jobs.tick_seconds_max';
  r := security.pilot_write_validator_tick_v1('batch');
  perform set_config('s2218.tick', r::text, true);
end $a$;

set local statement_timeout = '30s';  -- fixed: the planning comparison
do $p$
declare r record; t timestamptz; v_auto numeric := 0; v_custom numeric := 0; n_auto int := 0; n_custom int := 0; i int := 0;
begin
  perform set_config('plan_cache_mode', 'auto', true);
  for r in select x.id from pipeline.admin_control_events x
            where x.created_at >= now() - make_interval(days => security.pipeline_num_v1('validator.lookback_days', 14)::int)
              and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1') order by x.id desc limit 35 loop
    i := i + 1;
    if i = 21 then perform set_config('plan_cache_mode', 'force_custom_plan', true); end if;
    t := clock_timestamp();
    perform security.pilot_write_validate_v1(r.id, 0, false);
    if i between 6 and 20 then v_auto := v_auto + extract(epoch from clock_timestamp() - t); n_auto := n_auto + 1;
    elsif i > 20 then v_custom := v_custom + extract(epoch from clock_timestamp() - t); n_custom := n_custom + 1; end if;
  end loop;
  perform set_config('plan_cache_mode', 'auto', true);
  -- the forced plan may cost some planning on each receipt, but never several times the work
  if v_custom / greatest(n_custom, 1) > 3 * (v_auto / greatest(n_auto, 1)) + 0.1 then
    raise exception 's2218 (P): planning for every call costs too much: % s against % s a receipt', round(v_custom / greatest(n_custom, 1), 3), round(v_auto / greatest(n_auto, 1), 3); end if;
  perform set_config('s2218.plan', format('session default %s s a receipt (n %s), force_custom_plan %s s a receipt (n %s), added %s s a receipt',
    round(v_auto / greatest(n_auto, 1), 3), n_auto, round(v_custom / greatest(n_custom, 1), 3), n_custom,
    round(v_custom / greatest(n_custom, 1) - v_auto / greatest(n_auto, 1), 3)), true);
end $p$;

set local statement_timeout = '20s';  -- fixed: the checks
do $t$
declare a jsonb := current_setting('s2218.tick')::jsonb; v_max numeric; v_out text;
begin
  if not exists (select 1 from pg_proc p where p.oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure and 'plan_cache_mode=force_custom_plan' = any(p.proconfig)) then
    raise exception 's2218 (C): the tick does not carry the setting'; end if;
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q where q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass') then
    raise exception 's2218 (C): the current qualification no longer counts'; end if;
  select max((x->>'seconds')::numeric) into v_max from jsonb_array_elements(a->'runs') x;
  if (a->>'ok')::boolean is not true or jsonb_array_length(a->'runs') < 6
     or exists (select 1 from jsonb_array_elements(a->'runs') x where (x->>'ok')::boolean is not true)
     or v_max >= 10 or (a->>'elapsed_ms')::numeric >= 45000 then
    raise exception 's2218 (A): % (generic before: %)', a, current_setting('s2218.generic'); end if;
  select format('G generic plan, one call: %s; A %s rounds of 5 with the tick''s setting: %s s, longest %s s, firing %s s, %s; P %s; C setting on, qualification counts',
           current_setting('s2218.generic'), jsonb_array_length(a->'runs'),
           (select string_agg(x->>'seconds', ', ' order by o) from jsonb_array_elements(a->'runs') with ordinality e(x, o)), v_max,
           round((a->>'elapsed_ms')::numeric / 1000, 1), coalesce(a->>'stopped_for', 'all rounds'), current_setting('s2218.plan')) into v_out;
  raise exception 'CF-DBTEST-PASSED s2218: %', v_out;
end $t$;
