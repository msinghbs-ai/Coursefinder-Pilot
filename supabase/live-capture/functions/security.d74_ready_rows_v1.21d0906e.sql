CREATE OR REPLACE FUNCTION security.d74_ready_rows_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_key text)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 PR O fix: each page's newest stored proof of the job and kind, whatever its inputs key (an ordering hint only; the batch proves under
  -- the current key before it writes)
  with newest as (
    select distinct on (c.evidence_id) c.evidence_id, c.proof_rows from pipeline.d74_proof_checkpoints c
     where c.job_id = p_job and c.kind = p_field and c.reporting_year = p_year
     order by c.evidence_id, c.proved_at desc)
  select count(*)::integer from newest c cross join lateral jsonb_array_elements(c.proof_rows) x
   where x->>'reason' in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
     and not exists (select from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id
                      where (b.reporting_year, b.field, b.provider_id) = (p_year, p_field, p_provider) and b.job_id = p_job
                        and d.evidence_id = c.evidence_id and d.row_number = (x->>'row_number')::bigint)
$function$
