CREATE OR REPLACE FUNCTION security.d74_intake_on_filled_v1(p_mode text, p_course uuid, p_year integer, p_label text, p_campus uuid, p_start date, p_page_dated boolean)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1805: null when the course has no active dated intake for the year; else FIELD_ALREADY_FILLED, or ROW_SUPERSEDES when on_filled is supersede_if_differs, the
  -- row is dated on the course page, and the same intake (same campus, and the same label or the same start month) is live with a different start date
  select case
    when not exists (select from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year and i.start_date is not null) then null
    when coalesce(p_mode, 'hold') <> 'supersede_if_differs' or not coalesce(p_page_dated, false) or p_start is null then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year and i.campus_id is not distinct from p_campus
                   and i.start_date = p_start) then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.intake_year = p_year and i.campus_id is not distinct from p_campus
                   and i.start_date is not null and i.start_date <> p_start
                   and (lower(btrim(i.intake_label)) = lower(btrim(coalesce(p_label, ''))) or date_trunc('month', i.start_date) = date_trunc('month', p_start))) then 'ROW_SUPERSEDES'
    else 'FIELD_ALREADY_FILLED'
  end
$function$
