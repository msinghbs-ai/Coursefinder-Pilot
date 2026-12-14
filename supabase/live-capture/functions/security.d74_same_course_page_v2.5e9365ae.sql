CREATE OR REPLACE FUNCTION security.d74_same_course_page_v2(p_provider uuid, p_link text, p_source text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1754: the same official course page, or its declared international view; the path is never loosened
  -- reader fix (b), Platform Admin approval 10 Dec 2026 06:00 AEDT: or the university's own course data address its mapping declares
  -- (page_view data_path): the same own host as the link, and a path that matches the template built from the link's last path segment
  with views as (
    select v.mapping#>>'{page_view,type}' t, v.mapping#>>'{page_view,query}' q, v.mapping#>>'{page_view,template}' tpl
      from pipeline.uni_adapter_mapping_versions v
     where v.provider_id = p_provider and v.mapping#>>'{page_view,type}' in ('query', 'data_path')
       and (v.state in ('active', 'qualified')
            or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))
  ), drops as (
    select coalesce(array_agg(distinct lower(btrim(ltrim(views.q, '?')))), '{}'::text[]) d
      from views where views.t = 'query' and nullif(btrim(views.q), '') is not null
  ), yr as (
    -- s1814 (item 13): the reader rule all.path_year_segment (exact, or ignored for a year-at-a-time handbook)
    select coalesce(security.reader_rule_v1(p_provider, 'all', 'path_year_segment', to_jsonb('exact'::text)) #>> '{}', 'exact') y
  ), canon as (
    select x.which,
           (select case when yr.y = 'ignored' then regexp_replace(b.p, '/20[0-9]{2}$', '') else b.p end  -- fixed: a year path segment is four digits
              from yr, (select regexp_replace(regexp_replace(lower(split_part(split_part(x.u, '#', 1), '?', 1)), '^https?://(www[.])?', 'https://'), '/+$', '') p) b) path,
           coalesce((select string_agg(lower(q), '&' order by lower(q)) from unnest(string_to_array(split_part(split_part(x.u, '#', 1), '?', 2), '&')) q
                      where q <> '' and (x.which = 'link' or lower(q) <> all (select x from drops, unnest(drops.d) x))), '') query,
           lower(regexp_replace(coalesce(substring(x.u from '^https?://([^/?#:]+)'), ''), '^www[.]', '', 'i')) host,
           regexp_replace(lower(coalesce(substring(split_part(x.u, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '')), '/+$', '') upath
      from (values ('link', p_link), ('source', p_source)) x(which, u)
  ), slug as (
    select substring((select case when yr.y = 'ignored' then regexp_replace(c.upath, '/20[0-9]{2}$', '') else c.upath end from yr)  -- fixed: a year path segment is four digits
                     from '/([^/]+)$') s
      from canon c where c.which = 'link'
  )
  select p_link = p_source
      or (p_link is not null and p_source is not null
          and (select path from canon where which = 'link') = (select path from canon where which = 'source')
          and (select query from canon where which = 'link') = (select query from canon where which = 'source'))
      or (p_link is not null and p_source is not null
          and (select host from canon where which = 'link') <> ''
          and (select host from canon where which = 'link') = (select host from canon where which = 'source')
          and security.provider_page_host_v1(p_provider, p_source) = 'own'
          and exists (select 1 from views, slug
                       where views.t = 'data_path'
                         and (select upath from canon where which = 'source') ~ security.page_view_data_path_rx_v1(views.tpl, slug.s)))
$function$
