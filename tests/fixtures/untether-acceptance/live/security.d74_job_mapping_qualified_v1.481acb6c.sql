CREATE OR REPLACE FUNCTION security.d74_job_mapping_qualified_v1(p_provider uuid, p_job uuid, p_module text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case
    when p_module is null then security.d74_job_mapping_qualified_v1(p_provider, p_job)
    else exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = p_module)
         and security.d74_job_mapping_active_v1(p_provider, p_job, p_module)
  end
$function$
