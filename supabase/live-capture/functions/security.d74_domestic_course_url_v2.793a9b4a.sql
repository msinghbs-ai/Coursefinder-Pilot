CREATE OR REPLACE FUNCTION security.d74_domestic_course_url_v2(p_provider uuid, p_url text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (R6): a domestic view by the provider's (or the global) domestic page address patterns
  select coalesce(exists (select 1 from jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null)) x
                           where btrim(x) <> '' and split_part(p_url, '#', 1) ~* x), false)
$function$
