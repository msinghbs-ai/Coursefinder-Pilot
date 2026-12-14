CREATE OR REPLACE FUNCTION security.d74_intakes_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  candidate record;
  result jsonb;
  checked jsonb:='[]'::jsonb;
  admissions jsonb:='[]'::jsonb;
  qualification text;
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  started timestamptz:=clock_timestamp();
  cutoff timestamptz:=clock_timestamp()+make_interval(secs=>security.pipeline_num_v1('d74.intakes_tick_seconds',15));  -- CF-247 PR O: a setting (G2)
  build text;
  candidates integer:=0;
  timed_out boolean:=false;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-intakes-tick')) then return jsonb_build_object('busy',true); end if;
  select q.validator_md5 into qualification from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualification is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status','held','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for candidate in select b.id from pipeline.d74_field_batches b where b.field='intakes' and b.state='awaiting_readback'
    order by b.last_readback_at nulls first,b.created_at
    limit security.pipeline_num_v1('d74.intake_readback_batches',2)::integer
  loop
    exit when clock_timestamp()>=cutoff;
    checked:=checked||jsonb_build_array(security.d74_validate_pending_v1(candidate.id,
      security.pipeline_num_v1('d74.intake_readbacks_per_batch',20)::integer));
  end loop;
  build:=security.d74_build_key_v1();
  for candidate in select * from security.d74_intake_candidates_v1(reporting_year,
    security.pipeline_num_v1('d74.intake_jobs_per_tick',2)::integer) loop
    candidates:=candidates+1;
    if clock_timestamp()>=cutoff then timed_out:=true; exit; end if;
    result:=security.d74_job_batches_v1(candidate.provider_id,candidate.job_id,'intakes',reporting_year,
      security.pipeline_num_v1('d74.intake_rows_per_batch',40)::integer,cutoff);  -- CF-247 PR N: the job's batches back to back
    if result->>'reason'='NO_STRUCTURED_INTAKE_ROWS' then
      insert into pipeline.d74_intake_job_completion(provider_id,job_id,reporting_year)
        values(candidate.provider_id,candidate.job_id,reporting_year) on conflict do nothing;
    end if;
    -- gold1-fix item 2: the pass is recorded with the inputs it was judged on
    perform security.d74_job_judged_v1(candidate.provider_id,candidate.job_id,'intakes',reporting_year,result,
      security.d74_job_inputs_key_v1(candidate.provider_id,'intakes',reporting_year,build));
    admissions:=admissions||jsonb_build_array(result||jsonb_build_object('provider_id',candidate.provider_id,'job_id',candidate.job_id));
  end loop;
  -- gold1-fix item 1: work found, nothing batched, time ran out: recorded and alerted, never a plain result
  if timed_out and jsonb_array_length(admissions)=0 then
    perform security.d74_tick_stall_v1('d74-verified-intakes',candidates,0,jsonb_array_length(checked),started,
      jsonb_build_object('reporting_year',reporting_year));
    return jsonb_build_object('status','timed_out','admissions',admissions,'checked',checked,'candidates',candidates);
  end if;
  perform security.d74_write_run_record_v1('d74-verified-intakes',started,admissions);  -- CF-247 PR N: telemetry
  return jsonb_build_object('admissions',admissions,'checked',checked);
end $function$
