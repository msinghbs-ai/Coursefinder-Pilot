-- CF-247 s1543 (S1-Build, 3 Dec 2026; overnight fees and intakes build, Stage 0 F1, and PC-20261202-2158-FOLD-RECURRENCE).
-- One route per folded job, on every switch-on path, and a bounded audience-stamp pick.
-- Replaces: security.admin_automation_control_v1 (in-place edit, live md5 116a1ed69647c05c05223c273cb96684); public.svc_audience_stamp_next_v1 (s1540, live md5 84486437aaf1de1d3e48debb1472b518).
-- Retires: nothing.
--
-- Found (rolled-back probes, 3 Dec 2026 00:40 to 00:55 AEDT): 11 functions can switch a cron row on (cron.alter_job): maintenance pause and resume,
-- Automations (area and single), job_switch_v1, admin_flags, waste_idle_guard_v1, pipeline_setting_cron_arg, the Layer 3 and scholarship controls,
-- and lean_entry_qualify_start_v1. s1539 guarded the maintenance resume and s1541 marked fee-reader and fid-det-sweep retiring (UR-07 then keeps
-- the Automations resumes off them). Any other path, or a job folded later, could still switch a cron row on beside the lane that carries it.
-- Fix:
--   1. Automations (security.admin_automation_control_v1): an area resume skips, and a single resume refuses, any job a live lane or admission rule
--      carries (security.job_dispatched_v1), whatever its register status.
--   2. One guard for every other path, now and later: security.folded_cron_guard_v1 switches off any active cron row whose work a live lane or rule
--      carries and records it (admin_control_events, area automations, action fold_guard_off). It runs as lane fold-guard every minute on the
--      existing dispatcher (no new cron).
--   3. public.svc_audience_stamp_next_v1 (s1540) sorted every stored capture before taking a batch and timed out three times (M3, 3 Dec 00:06).
--      It now takes the batch through an anti-join with no sort over the whole set.
-- The post-check switches fee-reader on inside a rolled-back sub-block and proves the guard switches it off (negative resume-path proof).
-- Locks, G3 75/48 and the cron row count are checked; nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edits

create temp table s1543_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1543 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.admin_automation_control_v1(text,text,jsonb)'::regprocedure)) <> '116a1ed69647c05c05223c273cb96684' then
    raise exception 's1543 pre-check: admin_automation_control_v1 is not the expected live definition';
  end if;
  if md5(pg_get_functiondef('public.svc_audience_stamp_next_v1(integer,text)'::regprocedure)) <> '84486437aaf1de1d3e48debb1472b518' then
    raise exception 's1543 pre-check: svc_audience_stamp_next_v1 is not the s1540 definition';
  end if;
end $pre$;

create function pg_temp.s1543_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1543: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

-- 1. Automations: never switch on a job a live lane or rule carries
do $ac$
declare d text := pg_get_functiondef('security.admin_automation_control_v1(text,text,jsonb)'::regprocedure);
begin
  execute pg_temp.s1543_edit(d, array[
$o1$                 and not (p_action='resume_area' and exists (select 1 from pipeline.component_register cr where cr.kind='job' and cr.name=j2.jobname and cr.status in ('retiring','retired'))) loop$o1$,
$o2$  if p_action in ('pause','resume') then
    perform cron.alter_job(j.jobid, active => p_action='resume');$o2$],
  array[
$n1$                 and not (p_action='resume_area' and exists (select 1 from pipeline.component_register cr where cr.kind='job' and cr.name=j2.jobname and cr.status in ('retiring','retired')))
                 -- s1543 (F1): nor a job a live lane or admission rule carries (it would run twice)
                 and not (p_action='resume_area' and security.job_dispatched_v1(j2.jobname) is not null) loop$n1$,
$n2$  -- s1543 (F1): a job a live lane or admission rule carries is never switched on as a cron row (it would run twice)
  if p_action = 'resume' and security.job_dispatched_v1(p_job) is not null then
    raise exception 'this automation runs as % on the dispatcher; it is not switched on as its own job', security.job_dispatched_v1(p_job) using errcode = '55000';
  end if;
  if p_action in ('pause','resume') then
    perform cron.alter_job(j.jobid, active => p_action='resume');$n2$]);
end $ac$;

-- 2. the guard for every other path
create or replace function security.folded_cron_guard_v1()
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare r record; v_by text; v_off jsonb := '[]'::jsonb;
begin
  -- s1543 (F1): a cron row whose work a live lane or admission rule carries is switched off, whichever path switched it on
  for r in select j.jobid, j.jobname from cron.job j where j.active loop
    v_by := security.job_dispatched_v1(r.jobname);
    continue when v_by is null;
    perform cron.alter_job(r.jobid, active := false);
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('automations', 'fold_guard_off', r.jobname, jsonb_build_object('carried_by', v_by, 'rule', 's1543 one route per folded job'), null);
    v_off := v_off || to_jsonb(r.jobname);
  end loop;
  return jsonb_build_object('switched_off', v_off);
end $function$;
revoke all on function security.folded_cron_guard_v1() from public, anon, authenticated;

insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)
values ('fold-guard', 'worker_lane', 'fold-guard', 'select security.folded_cron_guard_v1()', md5('select security.folded_cron_guard_v1()'), '* * * * *', 10, true, 'live', 2000, 50, false, 'S1-Build',
        'CF-247 s1543 (F1): switches off any cron row whose work a live lane or admission rule carries, whichever path switched it on; no pg_cron job')
on conflict (lane_code) do nothing;

-- 3. a bounded audience-stamp pick (no sort over every stored capture)
create or replace function public.svc_audience_stamp_next_v1(p_limit integer, p_detector_version text)
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
declare v_lim int := least(greatest(coalesce(p_limit, 1), 1), 1000);  -- fixed: the setting's own range
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if coalesce(p_detector_version, '') = '' then raise exception 'INVALID_INPUT: detector version required'; end if;
  -- s1543: the batch is the first captures with no stamp of this detector version, found through an anti-join that stops at the limit
  return jsonb_build_object('detector_version', p_detector_version, 'items', coalesce((
    select jsonb_agg(jsonb_build_object('evidence_id', z.evidence_id, 'course_code', z.course_code, 'storage_path', z.storage_path))
      from (select e.id evidence_id, c.course_code, e.storage_path
              from pipeline.coverage_course_pages g
              join pipeline.evidence_artifacts e on e.id = g.evidence_id
              join catalogue.courses c on c.id = g.course_id
             where e.storage_path is not null
               and not exists (select 1 from pipeline.evidence_audience_signals a where a.evidence_id = e.id and a.detector_version = p_detector_version)
             limit v_lim) z), '[]'::jsonb));
end $function$;

-- 4. post-check, with the negative resume-path proof
do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); r jsonb; v_job bigint;
begin
  select * into b from s1543_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1543 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1543 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1543 post-check: a cron job row was added or removed'; end if;
  if (select count(*) from pipeline.field_execution_registry where lane_code = 'fold-guard' and enabled and mode = 'live') <> 1 then raise exception 's1543 post-check: lane fold-guard is not live'; end if;
  if jsonb_array_length(public.svc_audience_stamp_next_v1(5, 's1543-post-check')->'items') < 1 then raise exception 's1543 post-check: the audience-stamp pick returned nothing'; end if;
  -- negative proof: a folded cron row switched on by any path is switched off by the guard (rolled back)
  select jobid into v_job from cron.job where jobname = 'fee-reader';
  if v_job is not null then
    begin
      perform cron.alter_job(v_job, active := true);
      r := security.folded_cron_guard_v1();
      if exists (select 1 from cron.job where jobid = v_job and active) or not (r->'switched_off') ? 'fee-reader' then
        raise exception 's1543 post-check: the guard did not switch fee-reader off: %', r;
      end if;
      raise exception 's1543-fixture-ok';
    exception when raise_exception then if sqlerrm <> 's1543-fixture-ok' then raise; end if;
    end;
  end if;
end $post$;
