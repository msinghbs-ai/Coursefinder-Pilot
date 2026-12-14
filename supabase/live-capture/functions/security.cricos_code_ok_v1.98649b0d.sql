CREATE OR REPLACE FUNCTION security.cricos_code_ok_v1(p_provider uuid, p_code text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(btrim(p_code), '') <> '' and exists (
    select 1 from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'all', 'cricos_code_patterns', null), '[]'::jsonb)) x
     where upper(btrim(p_code)) ~ x)
$function$
