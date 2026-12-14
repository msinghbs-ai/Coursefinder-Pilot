CREATE OR REPLACE FUNCTION security.d74_judgement_settings_fp_v1(p_field text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(md5(string_agg(s.key || '=' || s.value::text, ',' order by s.key)), '-')
    from pipeline.platform_toolset_settings s
   where s.toolset_key = 'pipeline' and s.key like 'd74.%'
     and not (coalesce(s.unit, '') = any (security.d74_operational_units_v1()))
     and (p_field = 'fees' or s.key not like 'd74.fee\_level.%')
$function$
