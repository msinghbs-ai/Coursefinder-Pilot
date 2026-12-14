CREATE OR REPLACE FUNCTION security.d74_quote_recheck_enqueue_v1(p_evidence uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n integer;
begin
  insert into pipeline.d74_official_link_rechecks
    (source_batch_id,provider_id,course_id,field,reporting_year,job_id,evidence_id,source_url,row_number,official_link_id,link_revision)
  select distinct on (x.job_id,x.evidence_id,x.row_number)
    x.batch_id,x.provider_id,x.course_id,x.field,x.reporting_year,x.job_id,x.evidence_id,e.source_url,x.row_number,l.id,
    security.d74_official_link_revision_v1(l.id,l.evidence_id)
  from (
    select distinct on (b.job_id,d.evidence_id,d.row_number,b.field) d.batch_id,d.evidence_id,d.row_number,d.course_id,d.reason,
      b.provider_id,b.job_id,b.reporting_year,b.field
    from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id
    where d.evidence_id = p_evidence
    order by b.job_id,d.evidence_id,d.row_number,b.field,b.created_at desc,b.id
  ) x
  join pipeline.evidence_artifacts e on e.id=x.evidence_id
  join catalogue.course_links l on l.course_id=x.course_id and l.url=e.source_url and l.status='active'
    and l.link_type in ('official_course','official')
  where x.reason='QUOTE_NOT_ON_PAGE'
  order by x.job_id,x.evidence_id,x.row_number,l.updated_at desc nulls last,l.id
  on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $function$
