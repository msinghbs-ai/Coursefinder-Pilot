-- CF-247 s1652 (S2-Build, 6 Dec 2026; COORD-20261205-184 burst check): the completeness evaluator runs on a schedule, and every admitted cycle is stepped.
--   Found 23:55 (BUILD-20261205-2356): a burst key is delivered only when security.mdg_evaluate_v1 settles it (security.mdg_completeness_settle_v2:
--   dirty 0, verified, evaluated at or after the burst's start revision), but nothing ran the evaluator: s1562 (3 Dec) shipped it with no job
--   ("activation not approved"). Cycle 55b5cb89's bursts sat draining (fees 547 and intakes 298 pending, delivered 0). And the daily tick steps only
--   its own cycles, so a cycle started by hand was stepped by nothing.
--   (a) New security.mdg_evaluate_tick_v1(): service role and postgres only, one run at a time. It evaluates up to batch.mdg_evaluate dirty keys of
--       fees and of intakes (security.mdg_evaluate_v1, unchanged), then steps every admitted cycle, whoever started it (security.mdg_cycle_step_v1,
--       unchanged: a burst drains to delivered or held and ends at its max_until with a checkpoint). It writes completeness masks and burst states
--       only; no catalogue value.
--   (b) Job mdg-evaluate every 5 minutes (catalogued, G1); its only number is the setting batch.mdg_evaluate (G2). Live on deploy.
-- Replaces: nothing (the evaluator, the settle and the cycle step are unchanged).
-- Retires: the evaluator's unscheduled state since s1562.
-- New setting batch.mdg_evaluate; new job and function. No table. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.mdg_evaluate', 'Completeness evaluator: keys per domain a run', 'Each run of job mdg-evaluate settles at most this many dirty completeness keys of fees, and as many of intakes (oldest first).',
   'number', to_jsonb(200), 10, 1000, 'keys', 3511, 'Job sizes', 'security.mdg_evaluate_tick_v1, job mdg-evaluate (s1652)', 'CF-247 s1652 (COORD-20261205-184)')
on conflict do nothing;

create or replace function security.mdg_evaluate_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_n int := security.pipeline_num_v1('batch.mdg_evaluate', 200)::int; v_f jsonb; v_i jsonb; r record; v_steps jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 mdg evaluate tick')) then return jsonb_build_object('ok', true, 'skipped', 'another run is active'); end if;
  v_f := security.mdg_evaluate_v1('fees', v_n);
  v_i := security.mdg_evaluate_v1('intakes', v_n);
  -- every admitted cycle is stepped, whoever started it (the daily tick steps only its own)
  for r in select y.id from pipeline.mdg_cycles y where y.state = 'admitted' order by y.started_at loop
    v_steps := v_steps || jsonb_build_array(jsonb_build_object('cycle', r.id, 'step', security.mdg_cycle_step_v1(r.id) - 'bursts'));
  end loop;
  return jsonb_build_object('ok', true, 'fees', v_f, 'intakes', v_i, 'cycles_stepped', v_steps);
end $function$;
comment on function security.mdg_evaluate_tick_v1() is
  'CF-247 s1652: job mdg-evaluate: settles up to batch.mdg_evaluate dirty completeness keys of fees and of intakes, then steps every admitted controller cycle';
revoke all on function security.mdg_evaluate_tick_v1() from public, anon, authenticated;
grant execute on function security.mdg_evaluate_tick_v1() to service_role;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('mdg-evaluate', 'Platform upkeep', 17, 'Completeness evaluator', 'Every 5 minutes: settles up to batch.mdg_evaluate dirty completeness keys of fees and of intakes (verified, ready, locked and Layer 4 masks; security.mdg_evaluate_v1), then steps every admitted controller cycle so its bursts deliver or hand over at their limit. Writes no catalogue value.', 6, true, null)
on conflict (jobname) do nothing;
select cron.schedule('mdg-evaluate', '*/5 * * * *', $cmd$select security.mdg_evaluate_tick_v1();$cmd$);
