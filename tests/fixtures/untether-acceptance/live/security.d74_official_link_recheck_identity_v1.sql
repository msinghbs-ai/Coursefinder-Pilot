CREATE OR REPLACE FUNCTION security.d74_official_link_recheck_identity_v1(p_provider uuid, p_job uuid, p_evidence uuid, p_sha text, p_url text, p_text text)
 RETURNS TABLE(course_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select distinct c.id from pipeline.d74_official_link_rechecks q
  join catalogue.course_links l on l.id=q.official_link_id and l.course_id=q.course_id and l.url=p_url
    and l.status='active' and l.link_type in ('official_course','official')
    and q.link_revision=security.d74_official_link_revision_v1(l.id,l.evidence_id)
  join pipeline.evidence_artifacts e on e.id=l.evidence_id and e.source_url=p_url and e.content_hash=p_sha and e.storage_path is not null
  join catalogue.courses c on c.id=l.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
  join catalogue.course_registrations cr on cr.course_id=c.id and lower(cr.scheme)='cricos' and cr.status='active'
    and security.cricos_code_ok_v1(p_provider, cr.registration_code)  -- s1816: the CRICOS forms are a reader rule
    and p_text~* ('\m'||upper(btrim(cr.registration_code))||'\M')
  where (q.provider_id,q.job_id,q.evidence_id,q.source_url)=(p_provider,p_job,p_evidence,p_url)
    and q.rechecked_batch_id is null
    and not exists(select from catalogue.course_registrations other join catalogue.courses owner on owner.id=other.course_id
      and owner.lifecycle_status='active' and owner.provider_id=p_provider and owner.id<>c.id
      where lower(other.scheme)='cricos' and other.status='active'
        and upper(btrim(other.registration_code))=upper(btrim(cr.registration_code)))
$function$
