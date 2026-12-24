CREATE OR REPLACE FUNCTION security.mapping_module_activate_service_v1(p_provider uuid, p_module text, p_version integer, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select security.mapping_module_activate_service_v1(p_provider,p_module,p_version,p_reason,'coordination')
$function$
