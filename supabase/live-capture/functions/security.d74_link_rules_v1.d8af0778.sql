CREATE OR REPLACE FUNCTION security.d74_link_rules_v1(p_provider uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'not_found', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'link_not_found_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'link_not_found_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'refuse', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'link_refuse_url_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'link_refuse_url_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'year', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'link_year_url_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'link_year_url_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'query', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'link_query_allowed_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'link_query_allowed_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'pref', (select coalesce(jsonb_agg(replace(x, '{year}', p_year::text)), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'course_page_preference', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'course_page_preference', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(replace(x, '{year}', p_year::text))),
    'domestic', (select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null)) = 'array'
                    then security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '' and security.regex_ok_v1(x)),
    'views', (select coalesce(jsonb_agg(distinct lower(btrim(ltrim(v.mapping #>> '{page_view,query}', '?')))), '[]'::jsonb)
                from pipeline.uni_adapter_mapping_versions v
               where v.provider_id = p_provider and v.mapping #>> '{page_view,type}' = 'query'
                 and nullif(btrim(ltrim(v.mapping #>> '{page_view,query}', '?')), '') is not null
                 and (v.state in ('active', 'qualified')
                      or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))),
    'hosts', to_jsonb(security.provider_hosts_v1(p_provider)),
    'max_codes', security.pipeline_num_v1('d74.link_max_codes_on_page', 3),
    'head_chars', security.pipeline_num_v1('d74.link_not_found_chars', 1500))
$function$
