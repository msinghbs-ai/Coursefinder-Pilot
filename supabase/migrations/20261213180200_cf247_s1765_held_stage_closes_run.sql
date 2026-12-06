-- CF-247 s1765 (COORD-20261207-348, engine defect 8): a run whose stage is held closes itself and opens a brain stall gap; it never blocks the next run.
--   security.workflow_advance_v1 records a held stage (for example "Monitor stage exceeded its time limit", "Calendar refresh credit budget",
--   "STAGE_ERROR: ...") by setting next_at to null and leaving the run open. security.workflow_park_refusal_v1 closes a run only after
--   workflow.same_refusal_attempts held steps with the same reason across runs. A first hold never gets a second attempt, because the open run
--   itself stops every new run of the university (security.university_run_start_v1 "a run of this university is in progress",
--   security.workflow_start_tick_v1, and the per-country open-run limit). On 7 Dec, 45 runs at 23 universities sat held from about 03:20 to
--   10:27 and stopped the engine for 7 hours, until COORD closed them by hand.
--   security.workflow_close_held_v1(run, seq, stage, reason) runs after the park step for every held or refused stage answer. When the run is
--   still open, it:
--     - closes the run as failed, with the stage, reason and gap kept on the run's report (report.closed_held);
--     - opens (or finds) one typed gap per university, template, stage and reason (unresolved_hold, source key "workflow-stall:<sha>"), with a
--       flag and a brain progress row of the playbook class the park step uses (plan_gate_failure for plan stages, else stall), so the brain
--       works on the cause;
--     - finishes the run's requalification row, if it has one, with the hold.
--   A run the park step or a stage handler already closed (refused, failed, done) is left as it is. The next run of the university starts as
--   usual and, if the same hold recurs, the park step parks it as before.
-- Replaces: the held branch of security.workflow_advance_v1 (one exact replacement, found once).
-- Retires: workflow runs left open with no next step after a held stage.
-- One new function. No table, column, setting or job. Nothing dropped or deleted. Consumer APIs untouched (G3).

create function security.workflow_close_held_v1(p_run uuid, p_seq integer, p_stage text, p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  run pipeline.university_runs;
  work pipeline.workflow_requalifications;
  v_class text;
  v_version integer;
  v_active boolean;
  v_key text;
  v_evidence jsonb;
  v_flag jsonb;
  v_gap bigint;
  v_module text;
begin
  select * into run from pipeline.university_runs u where u.id = p_run for update;
  if run.id is null or run.state in ('done', 'failed', 'refused') then return null; end if;
  select * into work from pipeline.workflow_requalifications q where q.run_id = p_run;
  v_module := coalesce(work.module, nullif(btrim(p_stage), ''), 'workflow');
  v_class := case when p_stage in ('plan', 'ai_plan') or p_reason = 'NO_COURSE_PAGE_PATTERN' then 'plan_gate_failure' else 'stall' end;
  select p.version, p.active into v_version, v_active from pipeline.brain_playbooks p where p.class_key = v_class order by p.active desc, p.version desc limit 1;
  v_key := 'workflow-stall:' || encode(sha256(convert_to(jsonb_build_array(run.provider_id, run.template_key, run.template_version, p_seq, p_stage,
                                                                          coalesce(nullif(btrim(p_reason), ''), 'held'))::text, 'UTF8')), 'hex');
  v_evidence := jsonb_strip_nulls(jsonb_build_object('class_key', v_class, 'run_id', p_run, 'template', run.template_key, 'seq', p_seq,
                  'stage', p_stage, 'reason', coalesce(nullif(btrim(p_reason), ''), 'held'), 'started_at', run.started_at, 'module', v_module));
  if run.provider_id is not null then
    v_flag := security.flag_raise_v1('workflow_run', p_run::text, run.provider_id, v_module, 'workflow_stage_held_closed',
                coalesce(nullif(btrim(p_reason), ''), 'held'), 'hard', 'workflow-close-held', 'auto', v_evidence, v_key, null);
    v_gap := security.engine_gap_open_v1('unresolved_hold', 'university', run.provider_id::text, run.provider_id, v_module,
                v_evidence || jsonb_build_object('flag_id', v_flag->'id'), 'workflow-close-held', v_key);
    if v_version is not null then
      insert into pipeline.brain_gap_progress (gap_id, flag_id, class_key, version, state, finished_at)
      values (v_gap, (v_flag->>'id')::bigint, v_class, v_version, case when v_active then 'queued' else 'exception' end, case when not v_active then now() end)
      on conflict (gap_id) do nothing;
    end if;
  end if;
  update pipeline.university_runs u set state = 'failed', ended_at = coalesce(u.ended_at, now()), next_at = null, lease_until = null,
         report = coalesce(u.report, '{}'::jsonb) || jsonb_build_object('closed_held', jsonb_strip_nulls(jsonb_build_object(
           'stage', p_stage, 'seq', p_seq, 'reason', p_reason, 'gap_id', v_gap, 'class_key', v_class, 'at', now())))
   where u.id = p_run;
  if work.run_id is not null then
    update pipeline.workflow_requalifications q set finished_at = coalesce(q.finished_at, now()),
           result = q.result || jsonb_strip_nulls(jsonb_build_object('hold', coalesce(q.result->>'hold', p_reason), 'stall_gap_id', v_gap))
     where q.run_id = p_run;
  end if;
  return jsonb_strip_nulls(jsonb_build_object('closed', 'failed', 'gap_id', v_gap, 'class_key', v_class));
end $fn$;
comment on function security.workflow_close_held_v1(uuid, integer, text, text) is
  'CF-247 s1765 (COORD-348, engine defect 8): a workflow run whose stage is held, and that is still open after the park step, closes as failed and opens one typed stall gap per university, template, stage and reason for the brain; the next run is never blocked.';
revoke all on function security.workflow_close_held_v1(uuid, integer, text, text) from public, anon, authenticated, service_role;

do $advance$
declare
  d text := pg_get_functiondef('security.workflow_advance_v1(uuid)'::regprocedure);
  o text := $o$  if a->>'status' in ('held','refused') then
    a:=a||jsonb_strip_nulls(jsonb_build_object(
      'refusal_park',security.workflow_park_refusal_v1(p_run,s.seq,coalesce(s.engine_kind,s.stage_kind),a->>'reason')));
  end if;$o$;
  n text := $n$  if a->>'status' in ('held','refused') then
    a:=a||jsonb_strip_nulls(jsonb_build_object(
      'refusal_park',security.workflow_park_refusal_v1(p_run,s.seq,coalesce(s.engine_kind,s.stage_kind),a->>'reason')));
    -- s1765 (COORD-348, engine defect 8): a run still open after the park step closes itself and opens a stall gap
    a:=a||jsonb_strip_nulls(jsonb_build_object(
      'closed_held',security.workflow_close_held_v1(p_run,s.seq,coalesce(s.engine_kind,s.stage_kind),a->>'reason')));
  end if;$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1765: the held branch of workflow_advance_v1 is not the expected one'; end if;
  execute replace(d, o, n);
end $advance$;
