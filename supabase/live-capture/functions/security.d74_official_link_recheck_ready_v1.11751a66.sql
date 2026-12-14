CREATE OR REPLACE FUNCTION security.d74_official_link_recheck_ready_v1(p_provider uuid, p_job uuid, p_year integer, p_field text, p_evidence uuid DEFAULT NULL::uuid, p_row bigint DEFAULT NULL::bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists(select from pipeline.d74_official_link_rechecks q
  join catalogue.course_links l on l.id=q.official_link_id and l.course_id=q.course_id and l.url=q.source_url
    and l.status='active' and l.link_type in ('official_course','official')
    and q.link_revision=security.d74_official_link_revision_v1(l.id,l.evidence_id)
  where (q.provider_id,q.job_id,q.reporting_year,q.field)=(p_provider,p_job,p_year,p_field)
    and q.rechecked_batch_id is null and (p_evidence is null or (q.evidence_id,q.row_number)=(p_evidence,p_row)))
$function$
