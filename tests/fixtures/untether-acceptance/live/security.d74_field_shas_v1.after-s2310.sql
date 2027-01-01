CREATE OR REPLACE FUNCTION security.d74_field_shas_v1(p_snapshot jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  with c as (
    select jsonb_build_object('v', p_snapshot->'v', 'year', p_snapshot->'year', 'domestic', p_snapshot->'domestic_view_patterns') common
  ), f(field, own, sources) as (
    select 'fees', jsonb_build_object('fees', p_snapshot->'fees'), p_snapshot->'fees'->'year_sources'
    union all select 'english', jsonb_build_object('english', p_snapshot->'english', 'block', p_snapshot->'ielts_block'), p_snapshot->'english'->'year_sources'
    union all select 'intakes', jsonb_build_object('intakes', p_snapshot->'intakes'), p_snapshot->'intakes'->'year_sources'
    union all select 'deadline', jsonb_build_object('date_formats', p_snapshot->'intakes'->'date_formats')
                                 || case when p_snapshot ? 'deadline' then jsonb_build_object('scoped', p_snapshot->'deadline') else '{}'::jsonb end, '[]'::jsonb  -- s1996
    union all select 'duration', jsonb_build_object('duration', p_snapshot->'duration'), '[]'::jsonb
    union all select 'delivery', jsonb_build_object('delivery', p_snapshot->'delivery'), '[]'::jsonb  -- CF-247 s2033
    -- CF-247 s2310: the tests besides IELTS carry their own fingerprint, so no other field is judged again; absent where the snapshot has none
    union all select 'english_tests', jsonb_build_object('english', p_snapshot->'english', 'tests', p_snapshot->'english_tests'), p_snapshot->'english'->'year_sources' where p_snapshot ? 'english_tests'
  )
  -- the page heading length, the approved calendar of the year and the year context count only where the field may prove its year from them
  select jsonb_object_agg(f.field, encode(sha256(convert_to((c.common || f.own
           || case when coalesce(f.sources, '[]'::jsonb) ? 'page_heading' then jsonb_build_object('heading_chars', p_snapshot->'page_heading_chars') else '{}'::jsonb end
           || case when coalesce(f.sources, '[]'::jsonb) ? 'calendar_edition' then jsonb_build_object('edition', coalesce(p_snapshot->'calendar_editions', '[]'::jsonb) @> jsonb_build_array(p_snapshot->'year')) else '{}'::jsonb end
           || case when coalesce(f.sources, '[]'::jsonb) ? 'mapping_year_context' then jsonb_build_object('year_context', p_snapshot->'year_context') else '{}'::jsonb end)::text, 'UTF8')), 'hex'))
    from f cross join c
$function$
