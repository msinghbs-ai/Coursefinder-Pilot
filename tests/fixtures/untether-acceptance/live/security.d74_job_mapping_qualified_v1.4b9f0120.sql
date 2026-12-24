CREATE OR REPLACE FUNCTION security.d74_job_mapping_qualified_v1(p_provider uuid, p_job uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1959: writable only when, for every module with an explicitly active version, the job read the same configuration (state never decides)
  select exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider)
     and not exists (select 1 from pipeline.mapping_module_state s
                      where s.provider_id = p_provider and not security.d74_job_mapping_active_v1(p_provider, p_job, s.module))
$function$
