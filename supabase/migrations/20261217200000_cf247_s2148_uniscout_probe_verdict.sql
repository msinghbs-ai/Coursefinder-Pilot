-- CF-247 s2148 Engine-ModulesEndToEnd (part 1, UniScout): the probe verdict runs again, and profiles left open by a run that has ended are closed
-- with a reason (COORD-S1 release 126 item 1, P0, Platform Admin 22 Dec 2026 05:37: "make sure all 9 modules are working end to end").
--   * Fault (live security.uniscout_stage_v1 read 22 Dec 2026 06:10 AEDT, definition md5 1673b29e): the function declares a variable x (text) and
--     the s1923 and s1935 edits use x as a row alias in the probing verdict (missing_sections and own_code). Every probe that reached its verdict
--     raised "column reference "x" is ambiguous"; the stage error watch ended the run (8,767 runs of 1,119 universities held STAGE_ERROR since
--     11 Dec, Western Sydney profile 5beb681b among them) and the profile stayed probing, mapping or sampling for good.
--   * Fix: the three aliases are renamed (pr); nothing else in the stage changes.
--   * A profile whose run has ended (done, failed, refused) and that has not moved for uniscout.profile_stale_minutes is closed: state failed,
--     finished now, with the reason (the run's state and held reason) in profile.closed. The stage closes the university's older open profiles
--     itself when a new run starts it; the backlog is closed by the service call security.uniscout_profile_close_ended_v1(null, true). A closed
--     profile is never re-run by itself: the next on-demand start of that university (MANDATE §2.6, on demand) makes a new profile version.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. One new setting (G2); no job or schedule.
-- Replaces: the probing verdict that raised an ambiguous column on every probe; open profiles of ended runs left open
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2148-uniscout-probe-verdict-contract.spec.mjs; rolled-back database test supabase/tests/s2148_uniscout_probe_verdict.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'uniscout.profile_stale_minutes', 'UniScout: close a profile whose run has ended after',
        'A UniScout profile still mapping, sampling or probing whose workflow run has ended (done, failed or refused) and that has not moved this long is closed as failed with the run''s reason, so the next on-demand start of the university makes a fresh profile.',
        'number', to_jsonb(60), 5, 10080, 'minutes', 9173, 'CF-247 s2148 (release 126 item 1)', 'Job sizes', 'security.uniscout_profile_close_ended_v1 (s2148)')
on conflict (toolset_key, key) do nothing;

create or replace function security.uniscout_profile_close_ended_v1(p_provider uuid default null, p_apply boolean default false, p_ignore_age boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_age int := greatest(5, security.pipeline_num_v1('uniscout.profile_stale_minutes', 60)::int); v_n int := 0;
begin
  if not p_apply then
    return jsonb_build_object('mode', 'preview', 'profiles', (
      select count(*) from pipeline.university_profiles u join pipeline.university_runs r on r.id = u.run_id
       where u.state in ('mapping', 'sampling', 'probing') and r.state in ('done', 'failed', 'refused')
         and (p_provider is null or u.provider_id = p_provider)
         and (p_ignore_age or u.updated_at < now() - make_interval(mins => v_age))));
  end if;
  with c as (
    update pipeline.university_profiles u
       set state = 'failed', updated_at = now(), finished_at = now(),
           profile = coalesce(u.profile, '{}'::jsonb) || jsonb_build_object('closed', jsonb_build_object(
             'reason', 'RUN_ENDED: the workflow run ended ' || r.state || coalesce(' (' || left(coalesce(r.report #>> '{held,0,reason}', r.report #>> '{held,reason}', r.report ->> 'held'), 300) || ')', ''),
             'state_was', u.state, 'run_state', r.state, 'at', now(), 'by', 'CF-247 s2148'))
      from pipeline.university_runs r
     where r.id = u.run_id and u.state in ('mapping', 'sampling', 'probing') and r.state in ('done', 'failed', 'refused')
       and (p_provider is null or u.provider_id = p_provider)
       and (p_ignore_age or u.updated_at < now() - make_interval(mins => v_age))
    returning 1)
  select count(*) into v_n from c;
  return jsonb_build_object('mode', 'apply', 'closed', v_n);
end $function$;
revoke all on function security.uniscout_profile_close_ended_v1(uuid, boolean, boolean) from public, anon, authenticated;
comment on function security.uniscout_profile_close_ended_v1(uuid, boolean, boolean) is 'CF-247 s2148: closes UniScout profiles left mapping, sampling or probing by a workflow run that has ended (after uniscout.profile_stale_minutes), with the run''s reason; preview by default.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2148 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2148 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.uniscout_stage_v1(uuid,text,jsonb)'::regprocedure, '1673b29eef6d6fa2a123229c4946dc1c',
  array[
$oa$not exists (select 1 from jsonb_array_elements(v_results) x where x->'missing_sections' ? split_part(z, '=', 1))))$oa$,
$ob$case when exists (select 1 from jsonb_array_elements(v_results) x where x->'missing_sections' ? split_part(z, '=', 1))$ob$,
$oc$not exists (select 1 from jsonb_array_elements(v_results) x where x->>'own_code' is distinct from 'cricos')$oc$,
$od$  if p.id is null or p.run_id is distinct from p_run then
    insert into pipeline.university_profiles(provider_id, version, state, run_id, mapping_version, reason)$od$],
  array[
$na$not exists (select 1 from jsonb_array_elements(v_results) pr where pr->'missing_sections' ? split_part(z, '=', 1))))$na$,
$nb$case when exists (select 1 from jsonb_array_elements(v_results) pr where pr->'missing_sections' ? split_part(z, '=', 1))$nb$,
$nc$not exists (select 1 from jsonb_array_elements(v_results) pr where pr->>'own_code' is distinct from 'cricos')$nc$,
$nd$  if p.id is null or p.run_id is distinct from p_run then
    -- CF-247 s2148: older profiles of this university left open by a run that has ended are closed with its reason first
    perform security.uniscout_profile_close_ended_v1(r.provider_id, true, true);
    insert into pipeline.university_profiles(provider_id, version, state, run_id, mapping_version, reason)$nd$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.uniscout_stage_v1(uuid,text,jsonb)'::regprocedure);
begin
  if strpos(d, 'jsonb_array_elements(v_results) x ') > 0 then raise exception 's2148 read-back: an x alias is left in the probe verdict'; end if;
  if strpos(d, 'perform security.uniscout_profile_close_ended_v1(r.provider_id, true, true);') = 0 then raise exception 's2148 read-back: no closure at a new run'; end if;
  if security.pipeline_num_v1('uniscout.profile_stale_minutes', -1) < 5 then raise exception 's2148 read-back: the setting is missing'; end if;
end $rb$;
