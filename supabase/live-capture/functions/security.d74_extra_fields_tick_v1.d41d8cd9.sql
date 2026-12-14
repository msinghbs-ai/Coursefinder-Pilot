CREATE OR REPLACE FUNCTION security.d74_extra_fields_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  work record; result jsonb; admissions jsonb := '[]'; checked jsonb := '[]'; qualified_hash text;
  reporting_year integer := security.d74_reporting_year_v1();
  cutoff timestamptz := clock_timestamp() + interval '15 seconds'; -- fixed: dispatcher time-out safety margin
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-extra-fields-tick')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into qualified_hash from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if qualified_hash is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for work in select b.id from pipeline.d74_field_batches b where b.field in ('deadline', 'duration') and b.state = 'awaiting_readback'
               order by b.last_readback_at nulls first, b.created_at
               limit security.pipeline_num_v1('d74.extra_readback_batches', 2)::integer
  loop
    exit when clock_timestamp() >= cutoff;
    checked := checked || jsonb_build_array(security.d74_validate_pending_v1(work.id, security.pipeline_num_v1('d74.extra_readbacks_per_batch', 20)::integer));
  end loop;
  for work in select * from security.d74_extra_candidates_v1(reporting_year, security.pipeline_num_v1('d74.extra_jobs_per_tick', 2)::integer) loop
    exit when clock_timestamp() >= cutoff;
    result := case work.field
      when 'deadline' then security.d74_deadline_batch_v1(work.provider_id, work.job_id, reporting_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::integer)
      else security.d74_duration_batch_v1(work.provider_id, work.job_id, reporting_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::integer) end;
    if result->>'reason' in ('NO_STRUCTURED_DEADLINE_ROWS', 'NO_STRUCTURED_DURATION_ROWS') then
      insert into pipeline.d74_extra_job_completion(provider_id, job_id, field, reporting_year)
      values (work.provider_id, work.job_id, work.field, reporting_year) on conflict do nothing;
    end if;
    admissions := admissions || jsonb_build_array(result || jsonb_build_object('provider_id', work.provider_id, 'job_id', work.job_id, 'field', work.field));
  end loop;
  return jsonb_build_object('admissions', admissions, 'checked', checked);
end $function$
