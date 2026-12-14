CREATE OR REPLACE FUNCTION security.d74_same_course_page_v1(p_provider uuid, p_link text, p_source text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- reader fix (b), Platform Admin approval 10 Dec 2026 06:00 AEDT: the test is security.d74_same_course_page_v2 (s1754 and s1814 unchanged there,
  -- plus the course data address a mapping declares as page_view data_path)
  select security.d74_same_course_page_v2(p_provider, p_link, p_source)
$function$
