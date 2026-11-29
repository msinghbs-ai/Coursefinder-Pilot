-- CF-247 s1390 (30 Nov 2026, S1-Build; PC-20261130-0305/0405/0505-OUTCOME, DW-02/21/23/24 P0): separate budget-deferred plans from stalled ones,
-- and record a policy refusal as a policy hold, with the existing controls only.
--   1. Rule s720 (security.enrich_plan_auto_v1) released every automatic plan with no task movement for plans.auto_stall_hours (2), including
--      plans whose step the tick holds in its waiting state: waiting for room in a budget share, or deferred behind a capped lane (for example
--      the course page search lane at search.daily_picked_cap, "searching resumes at 00:00 UTC"). In the 24 hours to 30 Nov 05:15 AEDT, 32 of 94
--      automatic plans were released as stalled this way. A waiting step is now left to the tick, which already ends it after
--      plans.step_wait_hours (48) as deferred_dependency or blocked_policy; the plan keeps its place in plans.auto_open_max, so the planner
--      stops opening plans that can only wait. A plan whose task has not moved, or whose steps were never started, is still released.
--   2. security.provider_task_prepare_v1 refuses course page search for a provider that is not a search target ("Not started: ... target
--      universities only"). The tick recorded that as a failed step and the plan as failed_remediation (UNSW College, Avondale University,
--      EQUALS International, Servilles Academy on 30 Nov). A "Not started:" refusal now ends the step skipped, and the plan outcome reads it as
--      blocked_policy.
-- Recorded outcomes are not rewritten. No setting, cap, spend, job or schedule changes.
-- Replaces: security.enrich_plan_auto_v1 (rule s720 condition), security.enrich_plan_tick_v1 (task start refusal), security.plan_outcome_compute_v1 (skipped policy note)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$
declare r record;
begin
  for r in select * from (values
      ('security.enrich_plan_auto_v1()', '7a04003e562caa8d5a2f65240e21e75c'),
      ('security.enrich_plan_tick_v1(uuid)', '08287fd10fbab2ab3283095467b1f3b9'),
      ('security.plan_outcome_compute_v1(uuid,boolean)', '953a160cf72ac1a25fded32c4e804373')) v(fn, m) loop
    if md5(pg_get_functiondef(r.fn::regprocedure)) <> r.m then
      raise exception 'CF-247 s1390: % is not the expected live definition (md5 %)', r.fn, r.m;
    end if;
  end loop;
end $g$;

create function pg_temp.s1390_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1390: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

-- 1. s720: a waiting step (budget share or capped lane) is deferred, not stalled
select pg_temp.s1390_patch('security.enrich_plan_auto_v1()',
  $o$
     for update of r skip locked)  -- a plan a worker is changing now is left for the next run$o$,
  $n$
       -- s1390: a step the tick holds waiting (room in a budget share, or deferred behind a capped lane) is not a stall; the tick ends it after
       -- plans.step_wait_hours as deferred_dependency or blocked_policy
       and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(r.steps) = 'array' then r.steps else '[]'::jsonb end) s
                        where s->>'status' = 'waiting'
                          and coalesce((s->'deferred'->>'since')::timestamptz, (s->>'waiting_since')::timestamptz, now())
                              > now() - make_interval(hours => security.pipeline_num_v1('plans.step_wait_hours', 48)::int))
     for update of r skip locked)  -- a plan a worker is changing now is left for the next run$n$);

-- 2. the tick: a policy refusal ends the step as a policy hold
select pg_temp.s1390_patch('security.enrich_plan_tick_v1(uuid)',
  $o$        exception when others then
          v_state := 'failed'; v_note := left(sqlerrm, 300);$o$,
  $n$        exception when others then
          -- s1390: a policy refusal ("Not started: ...", for example not a search target) is a policy hold, not a failure needing remediation
          v_state := case when sqlerrm like 'Not started:%' then 'skipped' else 'failed' end; v_note := left(sqlerrm, 300);$n$);

-- 3. the plan outcome reads that skipped step as blocked_policy
select pg_temp.s1390_patch('security.plan_outcome_compute_v1(uuid,boolean)',
  $o$when 'skipped' then case when coalesce(e->>'note', '') like 'no room in the % share%' then 'blocked_policy'$o$,
  $n$when 'skipped' then case when coalesce(e->>'note', '') like 'no room in the % share%' or coalesce(e->>'note', '') like 'Not started:%' then 'blocked_policy'$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
end $post$;
