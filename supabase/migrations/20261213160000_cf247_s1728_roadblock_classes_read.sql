-- CF-247 s1728 (S2-Dev-B for S3-UI, 7 Dec 2026; gap closure plan v1.0 U-1, COORD-20261207-310): the signed Roadblocks class read.
--   Autonomy › Roadblocks shows every roadblock class with its playbook steps, whether each step is on, whether an executor exists, and the
--   class's gaps queued, solved and in exception, all read live. A missing executor must never look as if it works (G6).
--   public.admin_brain_roadblock_classes_v1() returns, for every class key held anywhere in pipeline.brain_roadblock_classes,
--   brain_playbooks, brain_playbook_steps or brain_gap_progress (none is cut by a limit, s930):
--   - label, scope kind and escalation from pipeline.brain_roadblock_classes;
--   - counts {queued, solved, exception} from pipeline.brain_gap_progress (its three states);
--   - steps, every version and position: active (the playbook version), action_kind, toolset_key, enabled, max_attempts, estimated_usd,
--     success_test, execution_mode and target from pipeline.brain_action_routes, and executor_exists with executor_reason:
--       registered: a route registered_service or observation whose target function exists (to_regprocedure);
--       no_route: the step's action kind has no route;
--       pending_gate: the route is pending_gate (no executor written);
--       no_target: the route names no target;
--       target_missing: the target function does not exist in the database.
--     executor_exists is true only for registered; execution_mode observation is shown as observation only by the screen.
--   Signed Platform Admin only (rank 6), the same check as security.brain_admin_read_v1; executable by signed-in users, not by anon.
-- Replaces: nothing (the screen's fallback, admin_brain_playbooks_v1, stays and is cut at brain.admin_page_size; this read is not).
-- Retires: nothing.
-- One read function and its component register row. No table, job, setting or write. Nothing dropped or deleted. Consumer APIs untouched (G3).

create or replace function public.admin_brain_roadblock_classes_v1()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'Signed Platform Admin required' using errcode = '42501';
  end if;
  return (
    with keys as (
      select class_key from pipeline.brain_roadblock_classes
      union select class_key from pipeline.brain_playbooks
      union select class_key from pipeline.brain_playbook_steps
      union select class_key from pipeline.brain_gap_progress
    ), counts as (
      select g.class_key,
             count(*) filter (where g.state = 'queued') as queued,
             count(*) filter (where g.state = 'solved') as solved,
             count(*) filter (where g.state = 'exception') as exception
        from pipeline.brain_gap_progress g group by g.class_key
    ), routed as (
      select s.class_key, s.version, s.position, s.action_kind, s.toolset_key, s.enabled, s.max_attempts, s.estimated_usd, s.success_test,
             coalesce(p.active, false) as active, r.action_kind as route_kind, r.execution_mode, r.target,
             case when r.target is null then null
                  else to_regprocedure(case when split_part(r.target, '(', 1) like '%.%' then r.target else 'public.' || r.target end) end as target_fn
        from pipeline.brain_playbook_steps s
        left join pipeline.brain_playbooks p on (p.class_key, p.version) = (s.class_key, s.version)
        left join pipeline.brain_action_routes r on r.action_kind = s.action_kind
    ), steps as (
      select x.class_key, jsonb_agg(jsonb_build_object(
               'version', x.version, 'active', x.active, 'position', x.position, 'action_kind', x.action_kind, 'toolset_key', x.toolset_key,
               'enabled', x.enabled, 'max_attempts', x.max_attempts, 'estimated_usd', x.estimated_usd, 'success_test', x.success_test,
               'execution_mode', coalesce(x.execution_mode, 'unregistered'), 'target', x.target,
               'executor_exists', x.reason = 'registered', 'executor_reason', x.reason)
             order by x.version, x.position) as steps
        from (select r.*, case
                when r.route_kind is null then 'no_route'
                when r.execution_mode = 'pending_gate' then 'pending_gate'
                when r.target is null then 'no_target'
                when r.target_fn is null then 'target_missing'
                else 'registered' end as reason
                from routed r) x
       group by x.class_key
    )
    select coalesce(jsonb_agg(jsonb_build_object(
             'class_key', k.class_key, 'label', c.label, 'scope_kind', c.scope_kind, 'escalation', c.escalation,
             'active_version', (select max(p.version) from pipeline.brain_playbooks p where p.class_key = k.class_key and p.active),
             'counts', jsonb_build_object('queued', coalesce(n.queued, 0), 'solved', coalesce(n.solved, 0), 'exception', coalesce(n.exception, 0)),
             'steps', coalesce(st.steps, '[]'::jsonb))
           order by coalesce(c.label, k.class_key), k.class_key), '[]'::jsonb)
      from keys k
      left join pipeline.brain_roadblock_classes c on c.class_key = k.class_key
      left join counts n on n.class_key = k.class_key
      left join steps st on st.class_key = k.class_key
  );
end $function$;

comment on function public.admin_brain_roadblock_classes_v1() is
  'CF-247 s1728 (U-1): every roadblock class with its gap counts and playbook steps, each step on or off and whether its executor exists (registered route with an existing target function). Signed Platform Admin only.';
revoke all on function public.admin_brain_roadblock_classes_v1() from public, anon;
grant execute on function public.admin_brain_roadblock_classes_v1() to authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'public.admin_brain_roadblock_classes_v1', 'Operations', 'Autonomy', 'Signed Roadblocks class read: classes, gap counts, steps, step setting and executor existence (U-1)', 'active', 's1728', 'COORD-20261207-310')
on conflict do nothing;
