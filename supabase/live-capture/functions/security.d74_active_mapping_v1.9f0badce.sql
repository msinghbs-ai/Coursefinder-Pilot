CREATE OR REPLACE FUNCTION security.d74_active_mapping_v1(p_provider uuid, p_module text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select v.mapping from pipeline.mapping_module_state s
    join pipeline.uni_adapter_mapping_versions v on (v.provider_id, v.version) = (s.provider_id, s.active_version)
   where s.provider_id = p_provider and s.module = p_module
$function$
