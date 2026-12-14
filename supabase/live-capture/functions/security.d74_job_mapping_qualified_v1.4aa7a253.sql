CREATE OR REPLACE FUNCTION security.d74_job_mapping_qualified_v1(p_provider uuid, p_job uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from pipeline.reader_job_manifests m
     cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) map
     where m.job_id = p_job and map->>'provider_id' = p_provider::text
       and pg_input_is_valid(map->>'mapping_version', 'integer')
       and (exists (select 1 from pipeline.uni_adapter_mapping_versions v
                     where v.provider_id = p_provider and v.version = (map->>'mapping_version')::integer and v.state in ('qualified', 'active'))
            or exists (select 1 from pipeline.mapping_module_state s
                        where s.provider_id = p_provider and s.active_version = (map->>'mapping_version')::integer)))
$function$
