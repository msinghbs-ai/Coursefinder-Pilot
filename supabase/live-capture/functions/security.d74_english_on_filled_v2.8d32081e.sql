CREATE OR REPLACE FUNCTION security.d74_english_on_filled_v2(p_mode text, p_course uuid, p_overall numeric, p_components jsonb)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1843: security.d74_english_on_filled_v1 comparing the live IELTS row's four bands with the proven bands, not with the lowest band
  select case
    when not exists (select from catalogue.course_english_requirements r where r.course_id = p_course and r.status = 'active') then null
    when coalesce(p_mode, 'hold') <> 'supersede_if_differs' then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id and t.code = 'IELTS'
                  where r.course_id = p_course and r.status = 'active' and r.overall_score = p_overall and r.component_scores = p_components) then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id and t.code = 'IELTS'
                  where r.course_id = p_course and r.status = 'active') then 'ROW_SUPERSEDES'
    else 'FIELD_ALREADY_FILLED'
  end
$function$
