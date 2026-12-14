CREATE OR REPLACE FUNCTION security.d74_domestic_course_url_v1(p_url text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  -- s1801 (R6): the global domestic page address patterns (pipeline.reader_rules)
  select security.d74_domestic_course_url_v2(null, p_url)
$function$
