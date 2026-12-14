CREATE OR REPLACE FUNCTION security.d74_official_link_recheck_settle_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update pipeline.d74_official_link_rechecks q set rechecked_batch_id=new.batch_id,reason=new.reason,receipt_id=new.receipt_id
  from pipeline.d74_field_batches b,catalogue.course_links l
  where b.id=new.batch_id and q.source_batch_id<>new.batch_id and q.rechecked_batch_id is null
    and (q.provider_id,q.job_id,q.field,q.reporting_year,q.evidence_id,q.row_number)=
        (b.provider_id,b.job_id,b.field,b.reporting_year,new.evidence_id,new.row_number)
    and (new.course_id is null or new.course_id=q.course_id)
    and l.id=q.official_link_id and l.status='active' and l.url=q.source_url and l.course_id=q.course_id
    and q.link_revision=security.d74_official_link_revision_v1(l.id,l.evidence_id);
  return new;
end $function$
