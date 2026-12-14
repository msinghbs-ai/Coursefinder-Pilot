CREATE OR REPLACE FUNCTION security.d74_value_from_copy_v1(p_course uuid, p_field text, p_year integer, p_sha text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(p_sha, '') <> '' and case p_field
    when 'fees' then exists (select from catalogue.course_fees f join pipeline.evidence_artifacts e on e.id = f.evidence_id and e.content_hash = p_sha
                              where f.course_id = p_course and f.status = 'active' and f.audience = 'international'
                                and f.fee_type = 'provider_current_tuition' and f.fee_year = p_year)
    when 'intakes' then exists (select from catalogue.course_intakes i join pipeline.evidence_artifacts e on e.id = i.evidence_id and e.content_hash = p_sha
                                 where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year)
    when 'english' then exists (select from catalogue.course_english_requirements r join pipeline.evidence_artifacts e on e.id = r.evidence_id and e.content_hash = p_sha
                                 where r.course_id = p_course and r.status = 'active')
    else false end
$function$
