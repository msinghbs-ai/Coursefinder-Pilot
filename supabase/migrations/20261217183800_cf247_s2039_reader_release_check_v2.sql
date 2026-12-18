-- CF-247 s2039 MAINT-05 reader image release check, corrected (PC-V743-ACCEPT-1825 and -1922 on s2038; Platform Admin approval admin #3498, #3664)
-- s2038 had three faults PC named:
--   1. In-flight work: "state not in ('opened','failed')" counted terminal refused rows and missed opened jobs still running. In flight is now a
--      dispatch row still queued or dispatched, or an opened row whose reader job is not terminal (done, failed, refused, stopped).
--   2. Pre- and post-dispatch: once a candidate image runs, "running differs from intended" is the expected transition until governed confirmation.
--      The check now takes the candidate and separates: drift (a running build that is neither intended nor the candidate), transition (the candidate
--      is running and not yet intended) and pre-dispatch (the candidate has not run).
--   3. Equivalence: "some row and none unequal" is replaced by the platform's own rule for each D74 field (security.d74_proof_equivalence_clean_v1's
--      build scope: at least d74.equivalence_min_jobs jobs of the field on the build, all equal), reported per field with jobs, unequal jobs and the
--      minimum; a field below the minimum blocks confirmation (its database proof stays in use until then); container-only fields, which have no
--      database proof to fall back on, are named as waiting for confirmation.
-- It also accounts for failed reader jobs by route and cause (slot-busy requeue limit, failed before any work) instead of a bare count.
-- Reads only; it confirms, writes and starts nothing.
-- Replaces: security.reader_build_release_check_v1(text) (live md5 eb51f1221db1173b27261a8fe422cd4c, s2038; guarded replacement)
-- Retires: nothing
do $g$ begin
  if md5(pg_get_functiondef('security.reader_build_release_check_v1(text)'::regprocedure)) <> 'eb51f1221db1173b27261a8fe422cd4c' then
    raise exception 's2039: reader_build_release_check_v1 changed since it was read'; end if;
end $g$;

create or replace function security.reader_build_release_check_v1(p_candidate text default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2038, s2039: what a reader image change touches, and its blockers; reads only
declare v_since timestamptz := now() - make_interval(hours => security.pipeline_num_v1('reader.release_check_hours', 48)::integer);
        v_intended text := security.reader_build_intended_v1()->>'build';
        v_min integer := security.pipeline_num_v1('d74.equivalence_min_jobs', 20)::integer;
        v_running jsonb; v_jobs jsonb; v_inflight jsonb; v_failed jsonb; v_eq jsonb; v_container jsonb; v_cand_ran boolean;
        v_phase text; v_blockers jsonb := '[]'::jsonb; v_drift jsonb;
begin
  -- builds that finished work in the window, most recent first
  select coalesce(jsonb_agg(jsonb_build_object('build', b.reader_build, 'jobs', b.n, 'last', b.last) order by b.last desc), '[]'::jsonb) into v_running from (
    select j.reader_build, count(*) n, max(coalesce(j.finished_at, j.created_at)) last from pipeline.reader_jobs j
     where j.created_at >= v_since and j.state = 'done' and j.reader_build is not null group by 1) b;
  select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) into v_jobs from (
    select j.reader_build || '/' || j.route k, count(*) n from pipeline.reader_jobs j
     where j.created_at >= v_since and j.state = 'done' and j.reader_build is not null group by 1) z;
  v_cand_ran := p_candidate is not null and exists (select from jsonb_array_elements(v_running) r where r->>'build' = p_candidate);
  v_phase := case when p_candidate is null then 'no_candidate' when p_candidate = v_intended then 'candidate_is_intended'
                  when v_cand_ran then 'post_dispatch_transition' else 'pre_dispatch' end;
  -- drift: work on a build that is neither intended nor the candidate, after the candidate's first job when it ran
  select coalesce(jsonb_object_agg(z.reader_build, z.n), '{}'::jsonb) into v_drift from (
    select j.reader_build, count(*) n from pipeline.reader_jobs j
     where j.created_at >= greatest(v_since, coalesce((select min(j2.created_at) from pipeline.reader_jobs j2 where j2.reader_build = p_candidate and j2.created_at >= v_since), v_since))
       and j.state = 'done' and j.reader_build is not null and j.reader_build is distinct from v_intended and j.reader_build is distinct from p_candidate
     group by 1) z;
  -- in flight: queued or dispatched rows, and opened rows whose reader job is not terminal
  select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) into v_inflight from (
    select case when q.state = 'opened' then 'opened/' || coalesce(j.state, 'no_job') || '/' || coalesce(j.reader_build, 'none') else q.state end k, count(*) n
      from pipeline.reader_dispatch_queue q left join pipeline.reader_jobs j on j.id = q.job_id
     where q.state in ('queued', 'dispatched') or (q.state = 'opened' and (j.id is null or j.state not in ('done', 'failed', 'refused', 'stopped')))
     group by 1) z;
  -- failures in the window, by route and cause
  select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) into v_failed from (
    select j.route || '/' || case when q.last_answer->>'slot_busy_requeue' = 'limit' then 'slot_busy_requeue_limit'
                                  when coalesce(j.wall_ms, 0) = 0 and j.reader_build is null then 'failed_before_any_work'
                                  else 'failed_in_reader' end k, count(*) n
      from pipeline.reader_jobs j left join pipeline.reader_dispatch_queue q on q.job_id = j.id
     where j.created_at >= v_since and j.state = 'failed' group by 1) z;
  -- equivalence by D74 field: the platform's build-scope rule (security.d74_proof_equivalence_clean_v1)
  select coalesce(jsonb_object_agg(e.field || '@' || e.reader_build, jsonb_build_object('jobs', e.jobs, 'unequal_jobs', e.unequal, 'minimum', v_min,
                                                                                         'clean', e.jobs >= v_min and e.unequal = 0)), '{}'::jsonb) into v_eq from (
    select f.field, b.reader_build, count(distinct x.job_id) jobs, count(distinct x.job_id) filter (where not x.equal) unequal
      from (values ('fees'), ('english'), ('intakes'), ('deadline'), ('duration')) f(field)
      cross join (select distinct unnest(array[v_intended, p_candidate]) reader_build) b
      left join (select q.field, q.reader_build, q.job_id, q.equal from pipeline.d74_proof_equivalence q
                 union all select q.field, q.reader_build, q.job_id, q.equal from pipeline.d74_proof_equivalence_rows q) x
        on x.field = f.field and x.reader_build = b.reader_build
     where b.reader_build is not null
     group by 1, 2) e;
  select coalesce(jsonb_agg(r.module order by r.module), '[]'::jsonb) into v_container from pipeline.module_registry r
   where coalesce((r.qualify->>'container_only')::boolean, false);

  if v_drift <> '{}'::jsonb then
    v_blockers := v_blockers || jsonb_build_array(jsonb_build_object('blocker', 'unexplained_build_drift', 'intended', v_intended, 'candidate', p_candidate, 'jobs_by_build', v_drift)); end if;
  if v_inflight <> '{}'::jsonb then
    v_blockers := v_blockers || jsonb_build_array(jsonb_build_object('blocker', 'work_in_flight', 'work', v_inflight)); end if;
  if v_phase in ('post_dispatch_transition', 'pre_dispatch') then
    v_blockers := v_blockers || coalesce((select jsonb_agg(jsonb_build_object('blocker', case when (v->>'unequal_jobs')::int > 0 then 'field_equivalence_unequal' else 'field_equivalence_below_minimum' end,
                                                                     'field', split_part(k, '@', 1), 'build', p_candidate, 'jobs', (v->>'jobs')::int, 'unequal_jobs', (v->>'unequal_jobs')::int, 'minimum', v_min))
                                            from jsonb_each(v_eq) e(k, v) where split_part(k, '@', 2) = p_candidate and not (v->>'clean')::boolean), '[]'::jsonb);
  end if;
  if v_phase = 'pre_dispatch' then
    v_blockers := v_blockers || jsonb_build_array(jsonb_build_object('blocker', 'candidate_not_yet_running', 'candidate', p_candidate)); end if;
  return jsonb_build_object('since', v_since, 'phase', v_phase, 'intended', v_intended, 'candidate', p_candidate,
    'running_builds', v_running, 'jobs_by_build_route', v_jobs, 'in_flight', v_inflight, 'failed_by_route_cause', v_failed,
    'equivalence', v_eq, 'container_only_fields', v_container,
    'container_only_waiting', case when v_phase = 'post_dispatch_transition' then v_container else '[]'::jsonb end,
    'blockers', v_blockers, 'ok', jsonb_array_length(v_blockers) = 0, 'computed_at', now());
end $f$;
comment on function security.reader_build_release_check_v1(text) is
  'CF-247 s2038/s2039 MAINT-05: reader image release check by phase (pre-dispatch, post-dispatch transition, intended): unexplained drift, active in-flight work, per-field equivalence by the platform rule, failures by cause, container-only fields; reads only.';
revoke all on function security.reader_build_release_check_v1(text) from public, anon, authenticated;
