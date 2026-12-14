CREATE OR REPLACE FUNCTION security.d74_job_mapping_fp_v1(p_job uuid, p_provider uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(md5(string_agg(coalesce(m->>'mapping_version', '') || ':' || coalesce(m->>'mapping_sha256', ''), ',' order by m->>'mapping_version')), '-')
    from pipeline.reader_job_manifests mf
    cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
   where mf.job_id = p_job and m->>'provider_id' = p_provider::text
$function$
