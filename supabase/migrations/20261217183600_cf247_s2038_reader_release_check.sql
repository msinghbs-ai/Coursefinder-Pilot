-- CF-247 s2038 Engine-ReaderGateMaintenance MAINT-05 reader image release safeguard (Platform Admin approval admin #3498 and #3664 gated deployment;
-- PC-V743-AU53-26: "Do not deploy an unreviewed image, strand pinned callers or rely on uncontrolled DB fallback. Verify current pins, pending work,
-- unaffected fee and English paths and rollback before confirmation").
-- security.reader_build_release_check_v1(candidate) reads, for the release window (setting reader.release_check_hours), what a reader image change
-- touches and answers blockers before a build is confirmed as intended (security.reader_build_confirm_v1, unchanged):
--   * the intended build, the builds jobs actually ran on (by route), and the jobs not on the intended build;
--   * dispatched reader work not yet opened (pipeline.reader_dispatch_queue): work that a switch would strand;
--   * per D74 field: the equivalence evidence on the intended build, the latest running build and the candidate (jobs, unequal jobs, clean by the
--     platform's own rule security.d74_proof_equivalence_clean_v1 on the field's current fingerprints is left to the proof source; here: counts);
--   * failed reader jobs by route (no build recorded);
--   * container-only fields (module registry qualify.container_only), which have no database proof to fall back on.
-- It writes nothing, confirms nothing and starts nothing.
-- Replaces: nothing
-- Retires: nothing
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
select 'pipeline', 'reader.release_check_hours', 'Reader release check: look-back',
  'How far back the reader image release check reads jobs, builds and failures before a build is confirmed as intended.',
  'number', to_jsonb(48), 1, 336, 'hours', 1812,
  (select s.section from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'maintenance.alert_after_minutes'),
  'security.reader_build_release_check_v1 (s2038)', 'CF-247 s2038 reader image release safeguard (Platform Admin approval admin #3498, #3664)'
on conflict (toolset_key, key) do nothing;

create or replace function security.reader_build_release_check_v1(p_candidate text default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2038: what a reader image change touches, and its blockers; reads only
declare v_since timestamptz := now() - make_interval(hours => security.pipeline_num_v1('reader.release_check_hours', 48)::integer);
        v_intended text := security.reader_build_intended_v1()->>'build';
        v_latest text; v_jobs jsonb; v_inflight jsonb; v_failed jsonb; v_eq jsonb; v_container jsonb; v_off integer; v_blockers jsonb := '[]'::jsonb;
begin
  select j.reader_build into v_latest from pipeline.reader_jobs j
   where j.created_at >= v_since and j.state = 'done' and j.reader_build is not null order by coalesce(j.finished_at, j.created_at) desc limit 1;
  select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) into v_jobs from (
    select j.reader_build || '/' || j.route k, count(*) n from pipeline.reader_jobs j
     where j.created_at >= v_since and j.state = 'done' and j.reader_build is not null group by 1) z;
  select count(*) into v_off from pipeline.reader_jobs j
   where j.created_at >= v_since and j.state = 'done' and j.reader_build is not null and j.reader_build is distinct from v_intended;
  -- in flight: dispatched work not yet opened by the reader (pipeline.reader_dispatch_queue), by state
  select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) into v_inflight from (
    select q.state k, count(*) n from pipeline.reader_dispatch_queue q where q.state not in ('opened', 'failed') group by 1) z;
  select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) into v_failed from (
    select j.route k, count(*) n from pipeline.reader_jobs j where j.created_at >= v_since and j.state = 'failed' group by 1) z;
  select coalesce(jsonb_object_agg(e.field || '@' || e.reader_build, jsonb_build_object('jobs', e.jobs, 'unequal_jobs', e.unequal)), '{}'::jsonb) into v_eq from (
    select x.field, x.reader_build, count(distinct x.job_id) jobs, count(distinct x.job_id) filter (where not x.equal) unequal from (
      select q.field, q.reader_build, q.job_id, q.equal from pipeline.d74_proof_equivalence q where q.reader_build in (v_intended, v_latest, p_candidate)
      union all
      select q.field, q.reader_build, q.job_id, q.equal from pipeline.d74_proof_equivalence_rows q where q.reader_build in (v_intended, v_latest, p_candidate)) x
     group by 1, 2) e;
  select coalesce(jsonb_agg(r.module order by r.module), '[]'::jsonb) into v_container from pipeline.module_registry r
   where coalesce((r.qualify->>'container_only')::boolean, false);
  if v_latest is distinct from v_intended then
    v_blockers := v_blockers || jsonb_build_array(jsonb_build_object('blocker', 'running_build_differs_from_intended', 'intended', v_intended, 'running', v_latest, 'jobs_off_intended', v_off)); end if;
  if v_inflight <> '{}'::jsonb then
    v_blockers := v_blockers || jsonb_build_array(jsonb_build_object('blocker', 'jobs_in_flight', 'jobs', v_inflight)); end if;
  if p_candidate is not null then
    v_blockers := v_blockers || coalesce((select jsonb_agg(jsonb_build_object('blocker', 'equivalence_has_unequal_jobs', 'field', split_part(k, '@', 1), 'build', p_candidate, 'unequal_jobs', (v->>'unequal_jobs')::int))
                                  from jsonb_each(v_eq) e(k, v) where split_part(k, '@', 2) = p_candidate and (v->>'unequal_jobs')::int > 0), '[]'::jsonb);
    if not exists (select from jsonb_each(v_eq) e(k, v) where split_part(k, '@', 2) = p_candidate) then
      v_blockers := v_blockers || jsonb_build_array(jsonb_build_object('blocker', 'no_equivalence_evidence_on_candidate', 'build', p_candidate,
                                                                       'meaning', 'database-proved fields fall back to their database proof until equivalence is shown')); end if;
  end if;
  return jsonb_build_object('since', v_since, 'intended', v_intended, 'latest_running', v_latest, 'candidate', p_candidate,
    'jobs_by_build_route', v_jobs, 'jobs_off_intended', v_off, 'in_flight', v_inflight, 'failed_by_route', v_failed,
    'equivalence', v_eq, 'container_only_fields', v_container, 'blockers', v_blockers, 'ok', jsonb_array_length(v_blockers) = 0, 'computed_at', now());
end $f$;
comment on function security.reader_build_release_check_v1(text) is
  'CF-247 s2038 MAINT-05: reader image release safeguard (intended vs running build, in-flight jobs, equivalence by field and build, failures, container-only fields, blockers); reads only.';
revoke all on function security.reader_build_release_check_v1(text) from public, anon, authenticated;
