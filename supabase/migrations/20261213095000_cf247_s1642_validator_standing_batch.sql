-- CF-247 s1642 (S2-Dev-B, 5 Dec 2026, Chat B; COORD-20261205-129 (2); G1, G2): the write validator runs on a schedule.
--   The first batch (5 Dec 17:53 to 18:08, runs 2 to 101) gave every pilot write receipt of the last 14 days an outcome. New receipts arrive all
--   day (about 12,000 on 5 Dec), so two catalogued jobs now keep the outcomes current. Each writes outcome rows only: no data changes,
--   validator.recovery_writes and validator.unattended_writes stay 0, and recovery never runs from a job.
--   (a) security.pilot_write_validator_tick_v1(kind): one firing runs security.pilot_write_validator_run_v1(kind) up to
--       validator_jobs.runs_per_tick times, each run sized by its own settings (validator.batch_size for a batch, validator.recheck_batch and
--       validator.recheck_minutes for a recheck). It stops at the first refused run (R1 RUN_IN_PROGRESS, R5 NOT_QUALIFIED: a validator changed
--       since its last passing qualification is never run by a job) or the first run with nothing to validate and nothing deferred. Only the
--       kinds batch and recheck; recover is never scheduled.
--   (b) Job validator-batch every 15 minutes: tick('batch'). Job validator-recheck hourly: tick('recheck'), which revalidates invalid
--       outcomes older than validator.recheck_minutes (a lane's completing receipt or a corrected row is picked up). Both catalogued (G1);
--       neither command carries a number (G2).
--   (c) Setting validator_jobs.runs_per_tick (default 3): runs per firing, so a firing can clear a backlog of read-backs
--       (validator.consumer_readbacks_per_run per run) while each run stays atomic. It is deliberately not a validator.* key: those make up
--       the validator md5 (security.pilot_write_validator_md5_v1), and a job size must not void the passing qualification (id 2, md5 e64f35f1).
-- Replaces: the hand-started validator batches of 5 Dec (runs 2 to 101).
-- Retires: nothing.
-- One function, two jobs, one setting, catalogue and component register rows. No table. No existing function is changed. Nothing dropped or
-- deleted. Consumer APIs untouched (G3). Active cron jobs rise by two.

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validator_run_v1(text,integer)'::regprocedure)) <> '7571ceef75258a842878fa7bb2d7311b' then
    raise exception 'CF247_S1642_PRECHECK: security.pilot_write_validator_run_v1 is not the s1621 definition';
  end if;
  if exists (select 1 from cron.job where jobname in ('validator-batch', 'validator-recheck')) then
    raise exception 'CF247_S1642_PRECHECK: a validator job is already scheduled';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1642_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

-- (c) the setting (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'validator_jobs.runs_per_tick', 'Write validator: runs per scheduled firing',
        'How many validator runs one firing of the validator-batch or validator-recheck job makes, one after another, stopping early when there is nothing left. Each run is sized by its own setting.',
        'number', to_jsonb(3), 1, 20, 'runs', 1102, 'Job sizes',
        'security.pilot_write_validator_tick_v1, jobs validator-batch and validator-recheck (s1642)', 'CF-247 s1642 (COORD-20261205-129 (2))')
on conflict do nothing;

-- (a) one firing
create or replace function security.pilot_write_validator_tick_v1(p_kind text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_n integer := greatest(security.pipeline_num_v1('validator_jobs.runs_per_tick', 3)::int, 1);
  v_runs jsonb := '[]'::jsonb; r jsonb; i integer;
begin
  if p_kind is null or p_kind not in ('batch', 'recheck') then
    return jsonb_build_object('ok', false, 'code', 'UNKNOWN_KIND', 'kind', p_kind);
  end if;
  for i in 1 .. v_n loop
    r := security.pilot_write_validator_run_v1(p_kind);
    v_runs := v_runs || jsonb_build_object('run', r->'run', 'ok', r->'ok', 'code', r->>'code', 'state', r->>'state',
                                           'validated', r->'validated', 'deferred', r->'result'->'deferred', 'errors', r->'errors');
    exit when not coalesce((r->>'ok')::boolean, false);  -- refused (R1 RUN_IN_PROGRESS, R5 NOT_QUALIFIED): stop
    exit when coalesce((r->>'validated')::int, 0) = 0 and coalesce((r->'result'->>'deferred')::int, 0) = 0;  -- nothing left
  end loop;
  return jsonb_build_object('ok', true, 'kind', p_kind, 'runs', v_runs);
end $function$;
comment on function security.pilot_write_validator_tick_v1(text) is
  'CF-247 s1642: one scheduled firing of the write validator (batch or recheck): up to validator_jobs.runs_per_tick runs, stopping at a refused run or when nothing is left. Outcome rows only.';
revoke all on function security.pilot_write_validator_tick_v1(text) from public, anon, authenticated, service_role;

-- (b) the jobs (G1 catalogue, G2 commands)
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('validator-batch', 'Platform upkeep', 16, 'Write validator batch',
        'Every 15 minutes: validates new pilot write receipts (outcome rows only; no data change), up to validator_jobs.runs_per_tick runs of validator.batch_size receipts; refused while the validator md5 has no passing qualification.', 6, true, null),
       ('validator-recheck', 'Platform upkeep', 17, 'Write validator recheck',
        'Hourly: revalidates invalid outcomes older than validator.recheck_minutes (validator.recheck_batch per run), so completing receipts and corrected rows are picked up. Outcome rows only.', 6, true, null)
on conflict (jobname) do nothing;
select cron.schedule('validator-batch', '7,22,37,52 * * * *', $cmd$select security.pilot_write_validator_tick_v1('batch');$cmd$);
select cron.schedule('validator-recheck', '41 * * * *', $cmd$select security.pilot_write_validator_tick_v1('recheck');$cmd$);

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.pilot_write_validator_tick_v1', 'Operations', 'Admission', 'One scheduled firing of the write validator (jobs validator-batch, validator-recheck)', 'active', 's1642', 'COORD-20261205-129');

-- post-check: both jobs scheduled and catalogued, commands carry no number
do $post$
begin
  if (select count(*) from cron.job j join pipeline.automation_catalogue c on c.jobname = j.jobname
       where j.active and ((j.jobname = 'validator-batch' and j.command = 'select security.pilot_write_validator_tick_v1(''batch'');')
                        or (j.jobname = 'validator-recheck' and j.command = 'select security.pilot_write_validator_tick_v1(''recheck'');'))) <> 2 then
    raise exception 'CF247_S1642_POSTCHECK: validator jobs not scheduled and catalogued as written';
  end if;
  if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5 from pipeline.pilot_write_validator_qualifications q
                                                               where q.verdict = 'pass' order by q.id desc limit 1) then
    raise exception 'CF247_S1642_POSTCHECK: the validator md5 no longer matches its last passing qualification';
  end if;
end
$post$;
