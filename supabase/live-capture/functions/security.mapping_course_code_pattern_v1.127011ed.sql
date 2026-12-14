CREATE OR REPLACE FUNCTION security.mapping_course_code_pattern_v1(p_provider uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1804: the university's own course-code pattern (identity.course_code_pattern) of its active fees mapping, else its active intakes mapping
  -- s1818 (COORD-20261208-434): else the first of the provider's reader rule all.course_code_patterns
  select coalesce(nullif(btrim(security.d74_active_mapping_v1(p_provider, 'fees') #>> '{identity,course_code_pattern}'), ''),
                  nullif(btrim(security.d74_active_mapping_v1(p_provider, 'intakes') #>> '{identity,course_code_pattern}'), ''),
                  nullif(btrim(security.reader_rule_v1(p_provider, 'all', 'course_code_patterns', '[]'::jsonb) ->> 0), ''))
$function$
