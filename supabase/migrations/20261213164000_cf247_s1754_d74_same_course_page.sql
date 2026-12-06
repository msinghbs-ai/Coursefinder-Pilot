-- CF-247 s1754 (S2-Build, 7 Dec 2026; COORD-20261207-330, -329): D74's official-link test recognises the declared international view of the same page.
--   Live (06:30): OFFICIAL_COURSE_BINDING_MISSING held 100% of rows at UniSQ (438), CQU (150) and others with active modules and links. Compared
--   (held evidence address against the course's active official link): UniSQ 54 of 54 and CQU 28 of 30 differ only by the international-view query
--   their own mapping declares (page_view.query "studentType=international", "?audience=INTERNATIONAL"); ACU 44 of 45 only by "?type=International"
--   (no mapping declares it, so they stay held); SCU 42 differ by a "/2027/" path segment and Griffith 27 by a numeric short address: different
--   addresses, so they stay with B-2 relinking.
--   security.d74_same_course_page_v1(provider, link, source): the same page when the two addresses are equal after scheme, a leading www, a trailing
--   slash, the fragment, letter case and query order are set aside, and after the query pair the provider's own mapping declares as its
--   international view (page_view.query, active or qualified versions) is removed from the evidence address. The path must be identical.
--   security.d74_course_pages_v1 uses it for "bound" (one exact replacement); every other gate is unchanged.
-- Replaces: security.d74_course_pages_v1 (md5 073a3b4d…), one exact replacement.
-- Retires: the byte-exact address comparison for D74 binding.
-- One new function. No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure)) not like '073a3b4d%' then raise exception 's1754 pre-check: d74 course pages'; end if;
end $pre$;

create or replace function security.d74_same_course_page_v1(p_provider uuid, p_link text, p_source text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1754: the same official course page, or its declared international view; the path is never loosened
  with drops as (
    select coalesce(array_agg(distinct lower(btrim(ltrim(v.mapping#>>'{page_view,query}', '?')))), '{}'::text[]) d
      from pipeline.uni_adapter_mapping_versions v
     where v.provider_id = p_provider and v.mapping#>>'{page_view,type}' = 'query' and nullif(btrim(v.mapping#>>'{page_view,query}'), '') is not null
       and (v.state in ('active', 'qualified')
            or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))
  ), canon as (
    select x.which,
           regexp_replace(regexp_replace(lower(split_part(split_part(x.u, '#', 1), '?', 1)), '^https?://(www[.])?', 'https://'), '/+$', '') path,
           coalesce((select string_agg(lower(q), '&' order by lower(q)) from unnest(string_to_array(split_part(split_part(x.u, '#', 1), '?', 2), '&')) q
                      where q <> '' and (x.which = 'link' or lower(q) <> all (select x from drops, unnest(drops.d) x))), '') query
      from (values ('link', p_link), ('source', p_source)) x(which, u)
  )
  select p_link = p_source
      or (p_link is not null and p_source is not null
          and (select path from canon where which = 'link') = (select path from canon where which = 'source')
          and (select query from canon where which = 'link') = (select query from canon where which = 'source'))
$function$;
comment on function security.d74_same_course_page_v1(uuid, text, text) is 'CF-247 s1754: two addresses are the same official course page (scheme, www, slash, fragment, case, query order set aside; the provider''s declared international-view query removed from the evidence address)';
revoke all on function security.d74_same_course_page_v1(uuid, text, text) from public, anon, authenticated, service_role;

do $p$
declare d text := pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure);
  o text := $o$and l.status='active' and l.link_type in ('official_course','official') and l.url=e.source_url)) bound$o$;
  n text := $n$and l.status='active' and l.link_type in ('official_course','official') and security.d74_same_course_page_v1(p_provider,l.url,e.source_url))) bound$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1754: binding anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;
