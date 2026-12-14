CREATE OR REPLACE FUNCTION security.d74_queue_downstream_v1(p_course uuid, p_evidence uuid, p_receipt bigint, p_key text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  insert into pipeline.d74_downstream_requests(provider_id,course_id,domain,evidence_id,receipt_event_id,input_key)
  select c.provider_id,c.id,d.domain,p_evidence,p_receipt,p_key
  from catalogue.courses c cross join (values ('description'),('academic_entry'),('intakes'),('scholarships')) d(domain)
  where c.id=p_course and c.lifecycle_status='active'
  on conflict(course_id,domain,input_key) do nothing
$function$
