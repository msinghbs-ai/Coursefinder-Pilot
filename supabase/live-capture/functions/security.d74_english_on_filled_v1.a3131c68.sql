CREATE OR REPLACE FUNCTION security.d74_english_on_filled_v1(p_mode text, p_course uuid, p_overall numeric, p_minimum numeric)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1805: null when the course has no active English requirement; else FIELD_ALREADY_FILLED, or ROW_SUPERSEDES when on_filled is supersede_if_differs and the
  -- live IELTS row differs from the proven overall and lowest band
  select case
    when not exists (select from catalogue.course_english_requirements r where r.course_id = p_course and r.status = 'active') then null
    when coalesce(p_mode, 'hold') <> 'supersede_if_differs' then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id and t.code = 'IELTS'
                  where r.course_id = p_course and r.status = 'active' and r.overall_score = p_overall
                    and r.component_scores = jsonb_build_object('listening', p_minimum, 'reading', p_minimum, 'writing', p_minimum, 'speaking', p_minimum)) then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id and t.code = 'IELTS'
                  where r.course_id = p_course and r.status = 'active') then 'ROW_SUPERSEDES'
    else 'FIELD_ALREADY_FILLED'
  end
$function$
