CREATE OR REPLACE FUNCTION security.d74_write_refusals_fp_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with r as materialized (
    select distinct d.course_id
      from pipeline.d74_row_judgements j
      join pipeline.d74_field_batches b on b.id = j.batch_id and b.job_id = p_job
      left join pipeline.d74_row_dispositions d on (d.batch_id, d.evidence_id, d.row_number) = (j.batch_id, j.evidence_id, j.row_number)
     where (j.provider_id, j.field, j.reporting_year) = (p_provider, p_field, p_year)
       and j.reason = any (security.d74_write_refusal_reasons_v1()))
  select case when exists (select from r)
              then md5(string_agg(security.d74_write_block_fp_v1(p_provider, p_field, r.course_id), ',' order by r.course_id nulls first)) end
    from r
$function$
