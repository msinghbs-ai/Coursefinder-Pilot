CREATE OR REPLACE FUNCTION security.d74_promote_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR J (rollup target d74-promote): the fee and English batches of jobs whose proof source is candidates, as many as the settings allow. The batches are
-- D74's own (security.d74_fee_batch_v1 / d74_english_batch_v1): same writers, receipts, dispositions and read-back; the judgement is recorded as D74 does.
declare y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  t0 timestamptz := clock_timestamp();
  cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.promote_tick_seconds', 60));
  lim int := security.pipeline_num_v1('d74.promote_jobs_per_tick', 40)::int;
  rows_per int := security.pipeline_num_v1('d74.promote_rows_per_job', 400)::int;
  qualified_hash text; build text; w record; res jsonb; out jsonb := '[]'::jsonb; n int := 0; judged int := 0; admitted int := 0;
begin
  if coalesce(security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}', 'db') <> 'container' or lim <= 0 then return jsonb_build_object('status', 'off'); end if;
  if not pg_try_advisory_xact_lock(hashtext('d74-promote')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into qualified_hash from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if qualified_hash is distinct from security.pilot_write_validator_md5_v1() then return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED'); end if;
  build := security.d74_build_key_v1();
  for w in
    select x.* from (
      select distinct c.provider_id, c.stored_by_job job_id, c.field
        from pipeline.d74_proved_candidates c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done'
       where c.reporting_year = y and c.provider_id is not null and c.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::int)) x
     where security.d74_write_stop_v1(x.provider_id, x.field, y) is null  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule
       and not security.d74_job_settled_v1(x.provider_id, x.job_id, x.field, y, security.d74_job_inputs_key_v1(x.provider_id, x.field, y, build))
     limit lim * 4  -- fixed: look further than the limit, as some jobs fall back to D74 below
  loop
    exit when clock_timestamp() >= cutoff or n >= lim;
    continue when security.d74_proof_source_v1(w.provider_id, w.job_id, w.field, y) <> 'candidates';
    res := case w.field when 'fees' then security.d74_fee_batch_v1(w.provider_id, w.job_id, y, rows_per) else security.d74_english_batch_v1(w.provider_id, w.job_id, y, rows_per) end;
    if res->>'reason' in ('NO_STRUCTURED_FEE_ROWS', 'NO_STRUCTURED_IELTS_ROWS') then
      insert into pipeline.d74_field_job_completion(provider_id, job_id, field, reporting_year) values (w.provider_id, w.job_id, w.field, y) on conflict do nothing;
    end if;
    perform security.d74_job_judged_v1(w.provider_id, w.job_id, w.field, y, res, security.d74_job_inputs_key_v1(w.provider_id, w.field, y, build));
    n := n + 1;
    judged := judged + coalesce((select count(*) from pipeline.d74_row_dispositions d where d.batch_id::text = coalesce(res->>'batch_id', res->>'id')), 0)::int;
    admitted := admitted + coalesce((select count(*) from pipeline.d74_row_dispositions d where d.batch_id::text = coalesce(res->>'batch_id', res->>'id') and d.reason = 'ADMITTED'), 0)::int;
    out := out || jsonb_build_array(res || jsonb_build_object('provider_id', w.provider_id, 'job_id', w.job_id, 'field', w.field));
  end loop;
  insert into pipeline.d74_promote_runs (started_at, ms, jobs, rows_judged, rows_admitted, detail)
  values (t0, (extract(epoch from clock_timestamp() - t0) * 1000)::int, n, judged, admitted, jsonb_build_object('admissions', out));
  return jsonb_build_object('jobs', n, 'rows_judged', judged, 'rows_admitted', admitted);
end $function$
