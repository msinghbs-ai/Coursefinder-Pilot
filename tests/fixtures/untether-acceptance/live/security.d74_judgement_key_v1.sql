CREATE OR REPLACE FUNCTION security.d74_judgement_key_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint, p_course uuid, p_quote text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select md5(concat_ws('|', p_field, p_year::text,
    (select e.content_hash from pipeline.evidence_artifacts e where e.id=p_evidence),
    p_row::text, md5(coalesce(p_quote,'')), coalesce(p_course::text,'-'),
    case when p_course is null then '-' else security.d74_course_field_state_v1(p_course,p_field,p_year) end,
    case when p_course is null then '-' else (select md5(coalesce(string_agg(security.d74_official_link_revision_v1(l.id,l.evidence_id)||':'||coalesce(l.status,'')||':'||coalesce(l.url,''),',' order by l.id),''))
      from catalogue.course_links l where l.course_id=p_course and l.link_type in ('official_course','official')) end,
    (select md5(coalesce(string_agg(r.id::text||':'||coalesce(r.state,'')||':'||coalesce(r.retired_at::text,''),',' order by r.id),''))
      from pipeline.reader_rules r where r.field in (p_field,'all') and (r.provider_id is null or r.provider_id=p_provider))
      || security.reader_rules_country_fp_v1(p_provider, array[p_field,'all']),  -- v7.2 close item 5
    -- the mapping version the reader job used, and the year_context it carried (PR-A A4)
    (select md5(coalesce(string_agg(coalesce(map->>'mapping_version','')||':'||coalesce(map->>'mapping_sha256',''),',' order by map->>'mapping_version'),'')
       ||':'||coalesce(max((m.year_context->p_provider::text)::text),''))
      from pipeline.reader_job_manifests m
      cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings)='array' then m.mappings else '[]'::jsonb end) map
      where m.job_id=p_job and map->>'provider_id'=p_provider::text),
    -- for fees, the level band settings (PR-A A5)
    case when p_field='fees' then (select md5(coalesce(string_agg(s.key||'='||s.value::text,',' order by s.key),'')) from pipeline.platform_toolset_settings s
      where s.toolset_key='pipeline' and s.key like 'd74.fee\_level.%') else '-' end,
    case when p_field='intakes' then (select coalesce(max(c.decided_at)::text,'-') from pipeline.calendar_qualify_decisions c where c.provider_id=p_provider) else '-' end,
    -- D74 retry after a hold clears (11 Dec 2026): the write-side state that can refuse the row and later clear
    security.d74_write_block_fp_v1(p_provider,p_field,p_course)))
$function$
