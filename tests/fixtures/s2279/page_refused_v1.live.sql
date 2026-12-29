CREATE OR REPLACE FUNCTION security.page_refused_v1(p_course uuid, p_url text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from pipeline.page_rejections r where r.course_id = p_course and r.url = p_url)
      or exists (select 1 from pipeline.course_page_blocks b where b.course_id = p_course and b.url = p_url)
$function$
