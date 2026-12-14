CREATE OR REPLACE FUNCTION security.d74_fields_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  work record;
  result jsonb;
  admissions jsonb:='[]';
  checked jsonb:='[]';
  qualified_hash text;
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  batch_size integer:=security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer;
  started timestamptz:=clock_timestamp();
  cutoff timestamptz:=clock_timestamp()+make_interval(secs=>security.pipeline_num_v1('d74.fields_tick_seconds',15));  -- v7.2 close: a setting
  build text;
  candidates integer:=0;
  timed_out boolean:=false;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-fields-tick')) then return jsonb_build_object('busy',true); end if;
  select q.validator_md5 into qualified_hash from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualified_hash is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status','held','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for work in select b.id from pipeline.d74_field_batches b
    where b.field in ('fees','english') and b.state='awaiting_readback'
    order by b.last_readback_at nulls first,b.created_at
    limit security.pipeline_num_v1('d74.field_readback_batches',2)::integer
  loop
    exit when clock_timestamp()>=cutoff;
    checked:=checked||jsonb_build_array(security.d74_validate_pending_v1(work.id,
      security.pipeline_num_v1('d74.field_readbacks_per_batch',20)::integer));
  end loop;
  build:=security.d74_build_key_v1();
  for work in select * from security.d74_field_candidates_v1(reporting_year,
        2*security.pipeline_num_v1('d74.field_jobs_per_tick',2)::integer)  -- v7.2 close: up to the setting for each of the two fields (fixed: fees and English)
  loop
    candidates:=candidates+1;
    if clock_timestamp()>=cutoff then timed_out:=true; exit; end if;
    result:=security.d74_job_batches_v1(work.provider_id,work.job_id,work.field,reporting_year,batch_size,cutoff);  -- CF-247 PR N: the job's batches back to back
    if result->>'reason' in ('NO_STRUCTURED_FEE_ROWS','NO_STRUCTURED_IELTS_ROWS') then
      insert into pipeline.d74_field_job_completion(provider_id,job_id,field,reporting_year)
        values(work.provider_id,work.job_id,work.field,reporting_year) on conflict do nothing;
    end if;
    -- gold1-fix item 2: the pass is recorded with the inputs it was judged on
    perform security.d74_job_judged_v1(work.provider_id,work.job_id,work.field,reporting_year,result,
      security.d74_job_inputs_key_v1(work.provider_id,work.field,reporting_year,build));
    admissions:=admissions||jsonb_build_array(result||jsonb_build_object(
      'provider_id',work.provider_id,'job_id',work.job_id,'field',work.field));
  end loop;
  -- gold1-fix item 1: work found, nothing batched, time ran out: recorded and alerted, never a plain result
  if timed_out and jsonb_array_length(admissions)=0 then
    perform security.d74_tick_stall_v1('d74-verified-fees-english',candidates,0,jsonb_array_length(checked),started,
      jsonb_build_object('reporting_year',reporting_year));
    return jsonb_build_object('status','timed_out','admissions',admissions,'checked',checked,'candidates',candidates);
  end if;
  perform security.d74_write_run_record_v1('d74-verified-fees-english',started,admissions);  -- CF-247 PR N: telemetry
  return jsonb_build_object('admissions',admissions,'checked',checked);
end $function$
