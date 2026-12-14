CREATE OR REPLACE FUNCTION security.d74_receipt_payload_active_v1(p_payload jsonb, p_course uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with target as (select case when pg_input_is_valid(p_payload->>'row_id','uuid')
    then (p_payload->>'row_id')::uuid end id)
  select case p_payload->>'table'
    when 'catalogue.course_links' then exists(select from catalogue.course_links r
      where r.id=target.id and r.course_id=p_course and r.status='active'
        and r.link_type in ('official_course','official') and r.url=p_payload#>>'{after,url}')
    when 'catalogue.course_intakes' then exists(select from catalogue.course_intakes r
      where r.id=target.id and r.course_id=p_course and r.status='active')
    when 'catalogue.course_fees' then exists(select from catalogue.course_fees r
      where r.id=target.id and r.course_id=p_course and r.status='active')
    when 'catalogue.course_english_requirements' then exists(select from catalogue.course_english_requirements r
      where r.id=target.id and r.course_id=p_course and r.status='active')
    else false end from target
$function$
