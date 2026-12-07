-- CF-247 s1791 (S1-Admin-UI, 7 Dec 2026; Platform Admin 15:26, COORD-20261207-374; simple flow v1.1 sections 2a and 2b, D82): the signed
--   Workflow & automations read for the new Admin.
--   public.admin_workflow_automations_v1() returns:
--   - observed_at and days (new setting workflow.screen_days: how many days of university runs the screen counts);
--   - template: the active university workflow (university.standard, its newest active version) with its steps in order: stage, engine
--     kind, whether it is on, the engine kind's own description, and runs_where: where the step runs (database, fetcher or
--     reader_container), from the stage kind as simple flow v1.1 section 2a records it (D82: reading work never runs as a Supabase
--     scheduled lane; the controller and validator start each step on demand and the heavy work runs in the containers);
--   - universities: every university with a university run (university.standard or university.requalify, not sandbox) in those days,
--     none cut by a limit (s930): runs, done, stopped (failed or refused) and open, and its last run (trigger, state, workflow, stage,
--     started, ended, and the held or stop reason the run recorded);
--   - scheduled: every cron job still switched on, with its catalogue label and area (what still runs on a Supabase schedule);
--   - retiring: every job the component register marks retiring, and every job switched off by a maintenance pause that was never
--     restored (the 3 Dec pause 2d8fc3ee among them) and is still off, with its register status (null when the register does not mark it
--     retiring yet), replacement, retire date, note, when it was paused and in which window, and whether it is switched on now.
--   Signed Curator or higher (rank 3, as the current Admin's Automations read); executable by signed-in users, not by anon; read only.
-- Replaces: nothing (the new Admin's Workflow & automations screen is new; the current Admin's Automations screen and
--   public.admin_automations_read are unchanged).
-- Retires: nothing.
-- One read function, one new setting (with label, range, unit and used_by) and its component register row. No table, job or write path.
-- Nothing dropped or deleted. Consumer APIs untouched (G3).

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','workflow.screen_days','Workflow & automations: days of university runs shown',
  'How many days of university runs the new Admin''s Workflow & automations screen counts for each university. The last run is always the newest in that time.',
  'number','7',1,60,'days',1261,'Workflows','public.admin_workflow_automations_v1 (new Admin › Workflow & automations)','s1791 COORD-20261207-374')
on conflict do nothing;

create or replace function public.admin_workflow_automations_v1()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_rank integer := coalesce(security.current_role_rank(), 0);
  v_days integer;
begin
  if v_actor is null or v_rank < 3 then
    raise exception 'Signed Curator or higher required' using errcode = '42501';
  end if;
  v_days := greatest(1, security.pipeline_num_v1('workflow.screen_days', 7)::integer);

  return (
    with tpl as (
      select t.template_key, t.version, t.label from pipeline.workflow_templates t
       where t.template_key = 'university.standard' and t.state = 'active' order by t.version desc limit 1
    ), steps as (
      select s.seq, s.stage_kind, s.engine_kind, s.is_on, k.description,
             -- fixed: where each stage kind runs (simple flow v1.1 section 2a, D82); a design fact of the engine, not an operating value
             case when s.stage_kind = 'fetch' or s.engine_kind = 'website_discover' then 'fetcher'
                  when s.stage_kind = 'read' then 'reader_container'
                  else 'database' end as runs_where
        from pipeline.workflow_stages s join tpl on tpl.template_key = s.template_key and tpl.version = s.version
        left join pipeline.workflow_engine_kinds k on k.kind = s.engine_kind
    ), runs as materialized (
      select r.id, r.provider_id, r.trigger, r.state, r.template_key, r.stage_seq, r.started_at, r.ended_at,
             coalesce(r.report -> 'held' ->> 'reason', r.report -> 'stop' ->> 'reason', r.report ->> 'stop') as reason,
             r.report -> 'held' ->> 'stage' as held_stage,
             row_number() over (partition by r.provider_id order by r.started_at desc, r.id) as rn
        from pipeline.university_runs r
       where r.started_at >= now() - make_interval(days => v_days) and not coalesce(r.sandbox, false)
         and r.template_key in ('university.standard', 'university.requalify')
    ), uni as (
      select x.provider_id, coalesce(p.display_name, p.canonical_name) as name,
             count(*) as runs, count(*) filter (where x.state = 'done') as done,
             count(*) filter (where x.state in ('failed', 'refused')) as stopped,
             count(*) filter (where x.ended_at is null and x.state not in ('done', 'failed', 'refused')) as open
        from runs x left join catalogue.providers p on p.id = x.provider_id group by 1, 2
    ), paused as (
      select distinct on (s.name) s.name, s.window_id, s.taken_at, s.schedule
        from pipeline.maintenance_job_snapshot s where s.kind = 'job' and s.switched_off and s.restored_at is null
       order by s.name, s.taken_at desc
    ), retiring as (
      select coalesce(cr.name, pz.name) as name, j.active, cr.status, cr.area, cr.replaced_by, cr.retire_after,
             left(cr.note, 120) as note, pz.taken_at as paused_at, pz.window_id, coalesce(j.schedule, pz.schedule) as schedule
        from (select c.* from pipeline.component_register c where c.kind = 'job' and c.status = 'retiring') cr
        full join paused pz on pz.name = cr.name
        left join cron.job j on j.jobname = coalesce(cr.name, pz.name)
       where cr.name is not null or not coalesce(j.active, false)
    )
    select jsonb_build_object(
      'observed_at', now(),
      'days', v_days,
      'template', (select jsonb_build_object('key', template_key, 'version', version, 'label', label) from tpl),
      'steps', coalesce((select jsonb_agg(jsonb_build_object('seq', seq, 'stage', stage_kind, 'engine_kind', engine_kind, 'on', is_on,
                'description', description, 'runs_where', runs_where) order by seq) from steps), '[]'::jsonb),
      'universities', coalesce((select jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'name', u.name, 'runs', u.runs,
                'done', u.done, 'stopped', u.stopped, 'open', u.open,
                'last', (select jsonb_build_object('trigger', l.trigger, 'state', l.state, 'template', l.template_key, 'stage_seq', l.stage_seq,
                           'started_at', l.started_at, 'ended_at', l.ended_at, 'reason', l.reason, 'held_stage', l.held_stage)
                           from runs l where l.provider_id = u.provider_id and l.rn = 1))
                order by u.name nulls last) from uni u), '[]'::jsonb),
      'scheduled', coalesce((select jsonb_agg(jsonb_build_object('job', j.jobname, 'schedule', j.schedule,
                'label', coalesce(c.label, j.jobname), 'area', coalesce(c.area, 'Other'))
                order by coalesce(c.area, 'Other'), j.jobname)
                from cron.job j left join pipeline.automation_catalogue c on c.jobname = j.jobname where j.active), '[]'::jsonb),
      'retiring', coalesce((select jsonb_agg(jsonb_build_object('job', r.name, 'active', coalesce(r.active, false), 'status', r.status,
                'area', r.area, 'replaced_by', r.replaced_by, 'retire_after', r.retire_after, 'note', r.note, 'paused_at', r.paused_at,
                'window', left(r.window_id::text, 8), 'schedule', r.schedule)
                order by r.retire_after nulls first, r.name) from retiring r), '[]'::jsonb)
    )
  );
end $function$;

comment on function public.admin_workflow_automations_v1() is
  'CF-247 s1791 (D82): the university workflow steps with where each runs, every university''s recent runs and last run, the jobs still scheduled and every retiring or paused job with its replacement and retire date. Signed Curator or higher; read only.';
revoke all on function public.admin_workflow_automations_v1() from public, anon;
grant execute on function public.admin_workflow_automations_v1() to authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'public.admin_workflow_automations_v1', 'Operations', 'Workflows', 'Signed Workflow & automations read: workflow steps and where each runs, university runs, scheduled jobs, retiring and paused jobs (D82)', 'active', 's1791', 'COORD-20261207-374')
on conflict do nothing;
