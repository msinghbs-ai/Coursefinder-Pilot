CREATE OR REPLACE FUNCTION security.d74_english_on_filled_test_v1(p_mode text, p_course uuid, p_test text, p_overall numeric, p_components jsonb)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1844: null when the course holds no active row for this test (a row for the test is added, nothing is overwritten); else
  -- FIELD_ALREADY_FILLED, or ROW_SUPERSEDES when on_filled is supersede_if_differs and the live row differs in its overall or bands
  select case
    when not exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id
                      where r.course_id = p_course and r.status = 'active' and t.code = p_test) then null
    when coalesce(p_mode, 'hold') <> 'supersede_if_differs' then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id
                  where r.course_id = p_course and r.status = 'active' and t.code = p_test
                    and r.overall_score is not distinct from p_overall and r.component_scores = p_components) then 'FIELD_ALREADY_FILLED'
    else 'ROW_SUPERSEDES'
  end
$function$
