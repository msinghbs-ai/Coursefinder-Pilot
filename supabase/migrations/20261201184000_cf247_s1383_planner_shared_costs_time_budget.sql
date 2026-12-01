-- CF-247 s1383 (S1-Build; Platform Admin 29 Nov 2026 16:43 AEDT, PC-20261129-OUTCOME-RELIABILITY P0: "permanently resolve job249 automatic planner
-- failure ... remove repeated global cost aggregation per provider ... bound AER eligibility work and isolate provider failures"; DW-02, DW-21, DW-17).
-- Job 249 enrich-plan-auto (security.enrich_plan_auto_v1, hourly) failed 49 of its last 85 runs on the 120 s statement time-out; its last persisted plan was
-- 27 Nov 2026 18:41 AEDT. Measured live 29 Nov 2026 16:50 AEDT (read only): the candidate list (security.enrich_plan_priority_v1, 1,625 providers) 26.5 s once,
-- then for EVERY provider considered (up to plans.auto_per_run x 3 = 60) security.enrich_plan_v1 16.6 s, of which 10.9 s is security.enrich_unit_costs_v1 (a global
-- 30-day aggregation, the same for every provider) and 6.5 s the AER eligibility read (security.aer_schedule_courses_v1). 26.5 + n x 16.6 s passes 120 s by the
-- sixth provider, so a run never finished and nothing was saved.
-- Fixed by anchored, md5-guarded edits, with no new job, table, scheduler or time-out change:
--   (1) shared calculation: enrich_plan_auto_v1 computes the unit costs once per run and hands them to each provider's plan through a transaction-local setting
--       (set_config(..., true), gone at the end of the run); enrich_plan_v1 uses them when present and computes them itself otherwise (Run now is unchanged);
--   (2) time budget: the loop starts no further provider once plans.auto_time_budget_seconds (new G2 setting, default 75, range 30 to 110) have passed since the run
--       began, so the plans already made are saved; the AER eligibility read is bounded by the same budget;
--   (3) isolation: a provider whose plan raises an error (other than a cancel) is counted, noted on the run record and skipped; the others are planned;
--   (4) AER eligibility from the existing measured snapshot: the AER scheduler (job aer-scheduled-read, hourly) records each run in pipeline.aer_schedule_runs.
--       When its latest run is newer than plans.aer_snapshot_minutes (new G2 setting, default 90) and found no new course to read, with no refusal and nothing
--       held, the automatic run tells each provider plan that no AER eligibility work is waiting, and the plan skips the per-provider eligibility read
--       (measured 6.5 to 12.7 s each; the global read found 0 eligible courses on 29 Nov 2026 16:58 AEDT). Otherwise the plan reads eligibility as before.
-- G3: not the consumer API (75/48 asserted). Manual locks and the active cron count are asserted unchanged.
-- Replaces: the per-provider global unit-cost aggregation and the per-provider AER eligibility search in security.enrich_plan_v1 during automatic runs, and the
-- unbounded provider loop of security.enrich_plan_auto_v1.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edits

insert into pipeline.platform_toolset_settings (toolset_key, key, kind, value, label, help, unit, min_value, max_value, section, sort, used_by, reason)
values ('pipeline', 'plans.auto_time_budget_seconds', 'number', '75'::jsonb, 'Automatic planner: time for one hourly run',
        'The hourly planner starts no further university once this many seconds have passed since its run began, so the plans it has made are saved inside the statement time-out. Keep it well below that time-out (120 s).',
        'seconds', 30, 110, 'Onboarding', 122, 'job enrich-plan-auto (security.enrich_plan_auto_v1)',
        'CF-247 s1383, Platform Admin 29 Nov 2026 16:43 AEDT (PC-20261129-OUTCOME-RELIABILITY)')
on conflict (toolset_key, key) do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, kind, value, label, help, unit, min_value, max_value, section, sort, used_by, reason)
values ('pipeline', 'plans.aer_snapshot_minutes', 'number', '90'::jsonb, 'Automatic planner: age of the AER scheduler record it trusts',
        'When the AER scheduler''s latest run is newer than this and found no course to read (no refusal, nothing held), the hourly planner does not search each university for AER work again.',
        'minutes', 15, 360, 'Onboarding', 123, 'job enrich-plan-auto (security.enrich_plan_auto_v1, security.enrich_plan_v1)',
        'CF-247 s1383, Platform Admin 29 Nov 2026 16:43 AEDT (PC-20261129-OUTCOME-RELIABILITY: bound AER eligibility work)')
on conflict (toolset_key, key) do nothing;

do $t$
declare v_def text; v_n int; r record; v jsonb;
  v_locks bigint := (select count(*) from pipeline.manual_locks); v_jobs bigint := (select count(*) from cron.job where active);
begin
  -- the live definitions this change was written against
  if md5(pg_get_functiondef('security.enrich_plan_auto_v1()'::regprocedure)) not in ('f5d2c19a6ba027d26c3939483b16f933')
     and position('s1383' in pg_get_functiondef('security.enrich_plan_auto_v1()'::regprocedure)) = 0 then
    raise exception 'guard: security.enrich_plan_auto_v1 is not the definition s1383 was written against';
  end if;
  if md5(pg_get_functiondef('security.enrich_plan_v1(uuid)'::regprocedure)) not in ('b637caae7b71d9930a9f6cddd63e128c')
     and position('s1383' in pg_get_functiondef('security.enrich_plan_v1(uuid)'::regprocedure)) = 0 then
    raise exception 'guard: security.enrich_plan_v1 is not the definition s1383 was written against';
  end if;

  -- (1b) enrich_plan_v1 uses the run's shared unit costs when the automatic planner set them
  v_def := pg_get_functiondef('security.enrich_plan_v1(uuid)'::regprocedure);
  if position('s1383' in v_def) = 0 then
    v_n := (length(v_def) - length(replace(v_def, 'c jsonb := security.enrich_unit_costs_v1();', ''))) / length('c jsonb := security.enrich_unit_costs_v1();');
    if v_n <> 1 then raise exception 'guard: the unit-cost line of security.enrich_plan_v1 found % times', v_n; end if;
    execute replace(v_def, 'c jsonb := security.enrich_unit_costs_v1();',
      'c jsonb := coalesce(nullif(current_setting(''enrich.unit_costs'', true), '''')::jsonb, security.enrich_unit_costs_v1()) /* s1383: shared once per automatic run */;');
  else raise notice 's1383 enrich_plan_v1: already applied';
  end if;
  -- (4b) enrich_plan_v1 skips the per-provider AER eligibility read when the automatic run found none waiting in the scheduler's record
  v_def := pg_get_functiondef('security.enrich_plan_v1(uuid)'::regprocedure);
  if position('enrich.aer_none' in v_def) = 0 then
    v_n := (length(v_def) - length(replace(v_def, $a$v_ent := (select count(*) from security.aer_schedule_courses_v1(security.pipeline_num_v1('aer.schedule_daily_max', 200)::int, true, p_provider));$a$, '')))
           / length($a$v_ent := (select count(*) from security.aer_schedule_courses_v1(security.pipeline_num_v1('aer.schedule_daily_max', 200)::int, true, p_provider));$a$);
    if v_n <> 1 then raise exception 'guard: the AER eligibility line of security.enrich_plan_v1 found % times', v_n; end if;
    execute replace(v_def, $a$v_ent := (select count(*) from security.aer_schedule_courses_v1(security.pipeline_num_v1('aer.schedule_daily_max', 200)::int, true, p_provider));$a$,
      $b$v_ent := case when current_setting('enrich.aer_none', true) = '1' then 0 /* s1383: the AER scheduler's latest record found none waiting */
                   else (select count(*) from security.aer_schedule_courses_v1(security.pipeline_num_v1('aer.schedule_daily_max', 200)::int, true, p_provider)) end;$b$);
  else raise notice 's1383 enrich_plan_v1 AER: already applied';
  end if;

  for r in select * from (values
    (1, $o1$        v_re_used int; v_re int := 0; v_is_re boolean; v_in jsonb; v_why text[]; v_fp text; v_same int := 0; v_gaps boolean; v_ev boolean; v_rt jsonb; v_seen int := 0; v_capped int := 0;
begin
$o1$,
        $n1$        v_re_used int; v_re int := 0; v_is_re boolean; v_in jsonb; v_why text[]; v_fp text; v_same int := 0; v_gaps boolean; v_ev boolean; v_rt jsonb; v_seen int := 0; v_capped int := 0;
        -- s1383 (29 Nov 2026): the run's time budget, providers whose plan failed, and whether the budget ended the run
        v_t0 timestamptz := clock_timestamp(); v_budget int := security.pipeline_num_v1('plans.auto_time_budget_seconds', 75)::int;
        v_failed int := 0; v_errors jsonb := '[]'::jsonb; v_budget_stop boolean := false;
begin
$n1$),
    (2, $o2$  for q in select z.* from (
$o2$,
        $n2$  -- s1383: the unit costs are the same for every provider; worked out once for this run and read by security.enrich_plan_v1 (transaction-local)
  perform set_config('enrich.unit_costs', security.enrich_unit_costs_v1()::text, true);
  -- s1383: the AER scheduler's latest measured run (pipeline.aer_schedule_runs) says whether any AER eligibility work is waiting
  perform set_config('enrich.aer_none', case when exists (select 1 from (select a.* from pipeline.aer_schedule_runs a order by a.ran_at desc limit 1) a
      where a.ran_at > now() - make_interval(mins => security.pipeline_num_v1('plans.aer_snapshot_minutes', 90)::int)
        and a.course_reads = 0 and a.refusal is null and jsonb_array_length(coalesce(a.detail->'new', '[]'::jsonb)) = 0
        and jsonb_array_length(coalesce(a.detail->'held', '[]'::jsonb)) = 0) then '1' else '' end, true);
  for q in select z.* from (
$n2$),
    (3, $o3$    exit when v_n >= v_room;
$o3$,
        $n3$    exit when v_n >= v_room;
    -- s1383: no further provider once the run's time budget has passed; the plans already made are saved
    if clock_timestamp() - v_t0 > make_interval(secs => v_budget) then v_budget_stop := true; exit; end if;
$n3$),
    (4, $o4$    v_plan := security.enrich_plan_v1(q.provider_id);
$o4$,
        $n4$    -- s1383: one provider's failure is noted and skipped; a cancel (the statement time-out) still ends the run
    begin
      v_plan := security.enrich_plan_v1(q.provider_id);
    exception when query_canceled then raise;
      when others then
        v_failed := v_failed + 1;
        if jsonb_array_length(v_errors) < 5 then v_errors := v_errors || jsonb_build_object('provider_id', q.provider_id, 'error', left(sqlerrm, 200)); end if;  -- fixed: errors kept on the run note
        continue;
    end;
$n4$),
    (5, $o5$'considered', v_seen, 'replan_capped', v_capped)$o5$,
        $n5$'considered', v_seen, 'replan_capped', v_capped,
                                                         'failed', v_failed, 'errors', v_errors, 'budget_stop', v_budget_stop,
                                                         'seconds', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1))$n5$)
  ) x(n, old, new) order by n loop
    v_def := pg_get_functiondef('security.enrich_plan_auto_v1()'::regprocedure);
    if position(r.new in v_def) > 0 then raise notice 's1383 edit %: already applied', r.n; continue; end if;
    v_n := (length(v_def) - length(replace(v_def, r.old, ''))) / length(r.old);
    if v_n <> 1 then raise exception 'guard: fragment % of security.enrich_plan_auto_v1 found % times', r.n, v_n; end if;
    execute replace(v_def, r.old, r.new);
  end loop;

  v := security.consumer_api_check_v1();
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
  if (select count(*) from pipeline.manual_locks) <> v_locks then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from cron.job where active) <> v_jobs then raise exception 'post-check: active job count changed'; end if;
end $t$;
