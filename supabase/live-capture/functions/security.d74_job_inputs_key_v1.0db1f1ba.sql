CREATE OR REPLACE FUNCTION security.d74_job_inputs_key_v1(p_provider uuid, p_field text, p_year integer, p_build text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select md5(concat_ws('|', p_field, p_year::text,
    (select coalesce(string_agg(s.module || ':' || coalesce(s.active_version::text, '-') || ':' || coalesce(s.updated_at::text, '-'), ',' order by s.module), '-')
       from pipeline.mapping_module_state s where s.provider_id = p_provider),
    (select coalesce(string_agg(v.version::text || ':' || v.state || ':' || coalesce(v.qualified_at::text, '-'), ',' order by v.version), '-')
       from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.state in ('qualified', 'active')),
    (select count(*)::text || ':' || coalesce(max(c.decided_at)::text, '-') || ':' || coalesce(max(c.approved_at)::text, '-') || ':' || coalesce(max(c.withdrawn_at)::text, '-')
       from pipeline.calendar_qualify_decisions c where c.provider_id = p_provider),
    (select md5(coalesce(string_agg(r.id::text || ':' || coalesce(r.state, '') || ':' || coalesce(r.retired_at::text, ''), ',' order by r.id), ''))
       from pipeline.reader_rules r where r.field in (p_field, 'all') and (r.provider_id is null or r.provider_id = p_provider))
      || security.reader_rules_country_fp_v1(p_provider, array[p_field, 'all']),  -- v7.2 close item 5
    security.d74_judgement_settings_fp_v1(p_field),  -- D74 retry (11 Dec 2026): the values of the settings a judgement reads, not every d74.* change
    coalesce(p_build, security.d74_build_key_v1())))
$function$
