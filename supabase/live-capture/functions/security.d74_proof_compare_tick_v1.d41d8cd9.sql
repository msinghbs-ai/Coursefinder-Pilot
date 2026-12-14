CREATE OR REPLACE FUNCTION security.d74_proof_compare_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR J (rollup target d74-proof-compare): compares jobs that carry container proofs and were not yet compared on their build and rules (all five fields)
declare y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.compare_tick_seconds', 30));
  lim int := security.pipeline_num_v1('d74.compare_jobs_per_tick', 4)::int; w record; out jsonb := '[]'::jsonb;
  since timestamptz := now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::int);
begin
  if lim <= 0 or not pg_try_advisory_xact_lock(hashtext('d74-proof-compare')) then return jsonb_build_object('skipped', true); end if;
  for w in
    with z as materialized (select z0.* from (
      select c.provider_id, c.stored_by_job job_id, c.field, j.reader_build, c.rules_sha, max(c.created_at) at
        from pipeline.d74_proved_candidates c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done'
       where c.reporting_year = y and c.provider_id is not null and c.created_at >= since
         and not exists (select from pipeline.d74_proof_equivalence q where q.job_id = c.stored_by_job and q.field = c.field and q.rules_sha = c.rules_sha
                           and q.reader_build is not distinct from j.reader_build)
       group by 1, 2, 3, 4, 5
      union all
      select c.provider_id, c.stored_by_job, c.field, j.reader_build, c.rules_sha, max(c.created_at)
        from pipeline.d74_proved_rows c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done'
       where c.reporting_year = y and c.provider_id is not null and c.created_at >= since
         and not exists (select from pipeline.d74_proof_equivalence_rows q where q.job_id = c.stored_by_job and q.field = c.field and q.rules_sha = c.rules_sha
                           and q.reader_build is not distinct from j.reader_build)
       group by 1, 2, 3, 4, 5) z0),
    -- CF-247 s1899: only jobs the container read on the provider's current rules (a job read before a rule change is not a fair comparison)
    cur as materialized (select p.provider_id, security.d74_rules_sha_v1(p.provider_id, y) sha from (select distinct z.provider_id from z) p)
    select z.* from z join cur on cur.provider_id = z.provider_id and cur.sha = z.rules_sha
     order by z.at desc limit lim
  loop
    exit when clock_timestamp() >= cutoff;
    out := out || jsonb_build_array(jsonb_build_object('provider_id', w.provider_id, 'job_id', w.job_id, 'field', w.field)
             || case when w.field in ('fees', 'english') then security.d74_proof_compare_v1(w.provider_id, w.job_id, w.field, y)
                     else security.d74_proof_compare_rows_v1(w.provider_id, w.job_id, w.field, y) end);
  end loop;
  return jsonb_build_object('compared', out);
end $function$
