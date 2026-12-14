CREATE OR REPLACE FUNCTION security.d74_job_judged_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_result jsonb, p_key text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_outcome text := case
    when p_result->>'state' = 'busy' then 'busy'
    when p_result->>'reason' in ('NO_STRUCTURED_INTAKE_ROWS', 'NO_STRUCTURED_FEE_ROWS', 'NO_STRUCTURED_IELTS_ROWS') then 'complete'
    when p_result->>'state' = 'held' and p_result->>'reason' is distinct from 'PRIOR_D57_BATCH_PENDING_OR_STOPPED' then 'held'
    else 'batched' end;
begin
  insert into pipeline.d74_job_judgements as j (provider_id, job_id, field, reporting_year, inputs_key, outcome, reason, batch_id, write_block_fp)
  values (p_provider, p_job, p_field, p_year, p_key, v_outcome, p_result->>'reason',
          case when pg_input_is_valid(coalesce(p_result->>'batch_id', p_result->>'id'), 'uuid') then coalesce(p_result->>'batch_id', p_result->>'id')::uuid end,
          security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year))  -- D74 retry after a hold clears (11 Dec 2026)
  on conflict (provider_id, job_id, field, reporting_year) do update
     set outcome = excluded.outcome, reason = excluded.reason, write_block_fp = excluded.write_block_fp, batch_id = coalesce(excluded.batch_id, j.batch_id), last_judged_at = now(),
         passes = case when j.inputs_key = excluded.inputs_key then j.passes + 1 else 1 end, inputs_key = excluded.inputs_key;
  return v_outcome;
end $function$
