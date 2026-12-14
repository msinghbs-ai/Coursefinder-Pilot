CREATE OR REPLACE FUNCTION security.d74_job_settled_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_key text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select case when j.inputs_key = p_key and j.outcome in ('complete', 'held')
                               -- D74 retry after a hold clears (11 Dec 2026): and the write-side state of its refused rows is as it was judged
                               then j.write_block_fp is not distinct from security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year)
                               else false end
                     from pipeline.d74_job_judgements j where (j.provider_id, j.job_id, j.field, j.reporting_year) = (p_provider, p_job, p_field, p_year)),
                  case when p_field = 'intakes'
                       then exists (select from pipeline.d74_intake_job_completion c where (c.provider_id, c.job_id, c.reporting_year) = (p_provider, p_job, p_year))
                       else exists (select from pipeline.d74_field_job_completion c where (c.provider_id, c.job_id, c.field, c.reporting_year) = (p_provider, p_job, p_field, p_year)) end
                    and security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year) is null)
$function$
