-- CF-247 s1486 (2 Dec 2026, S2-Build; Platform Admin 17:55 AEDT on feedback FB-7.C05-05, UTS 084256C Master of Information Technology: the course link
-- "shows domestic"). UTS course pages open in their domestic view unless the address carries ?student=international&type=international, UTS's own
-- international view (the course-page sweep admitted 3 UTS links in that form, 8 to 29 Oct 2026). Live at 2 Dec 2026 17:55 AEDT, 345 active
-- international official links of 345 UTS courses are the bare /courses/ address, so every one of them opens the domestic page (domestic fees, ATAR
-- entry, domestic intakes) for an international student.
-- The stored link stays the page's identity: writers and checkers match catalogue.course_links.url exactly (coverage_apply_course_v1,
-- cf245_admit_official_url_record_v1, binding_remediation_apply_v1, l4_rule6_apply_v1, coverage_course_pages), so rewriting the 345 rows would make a
-- re-found bare address look like a new page. The international view is applied where a link is served instead:
--   * security.course_link_international_view_v1(url) adds the view to an address whose host and path match a row of the new setting
--     course_link.international_views ("host|path prefix|query"), unless the address already carries that parameter. Seeded with UTS only;
--     another provider with the same kind of view is a setting row, not a code change (G2, S1-Dynamic-Lookups).
--   * The search projection (search.refresh_course_enrichment_core_v1 and its scoped twin) stores official_course_url through it. The Website
--     (api.website_v2_course_item, website_edge_course_search_v1), Zoho and the Portal search detail (portal.course_detail_v1) serve that column, so
--     they serve the international view with no change to any frozen object.
--   * public.ui_course_detail (the Portal course drawer's "Provider course page", admin_read course_detail) serves course_url through it.
-- Both edits are exact one-place text replacements of the live definitions, each md5-guarded. The affected courses are re-projected in this change
-- (live on deploy) and a full projection refresh is requested; the post-check reads the Website answer for 084256C.
-- Platform Admin 18:24 AEDT: other providers open the domestic page too. Each provider's own international view is seeded only where the provider's
-- own site publishes it in links the sweep admitted (live 2 Dec 2026 18:25 AEDT): Wollongong ?students=international (5 admitted, 249 bare),
-- Melbourne ?residency=international (6 admitted, 171 bare), Wellington ?international=true (18 admitted, 133 bare), ACU ?type=International (1 admitted,
-- 107 bare). Monash already stores ?international=true on all 333 links. Swinburne (235 links) publishes no such form in any admitted link; it is not
-- guessed and is added as a setting row once its international view is read from its site.
-- Not changed: the 12 UTS official links that are not /courses/ pages (handbook, info-pack forms, a current-student page, Study Online), the one UTS
-- link with no audience, any stored URL, any lock. G1: no job. G2: the views are a setting. G3: 75/48 with no drift, checked after. No spend.
-- Replaces: nothing
-- Retires: nothing

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'CF-247 s1486: consumer API is not 75/48 with no drift: %', v; end if;
  if md5(pg_get_functiondef('search.refresh_course_enrichment_core_v1(boolean)'::regprocedure)) <> '04fa25d82c373de08767d5573d4caabc'
     or md5(pg_get_functiondef('search.refresh_course_enrichment_core_scoped_v1(uuid[],boolean)'::regprocedure)) <> 'a5fcde5f7574d21fe118b03c82599ca6'
     or md5(pg_get_functiondef('public.ui_course_detail(uuid)'::regprocedure)) <> '85d01089792c4df7010002ffc7b87df0' then
    raise exception 'CF-247 s1486: a function is not the live definition this change was written against';
  end if;
end $pre$;

create temp table s1486_before on commit drop as
  select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron,
         (select md5(string_agg(l.id::text || l.url || coalesce(l.status, ''), '|' order by l.id)) from catalogue.course_links l) links;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'course_link.international_views', 'Official link: provider international page views',
   'One row per provider site whose course pages open in a domestic view by default: "host|path prefix|query". A served official link on that host and path gets the query added (the provider''s own international view), unless it already carries it. The stored link is not changed.',
   'list', '["www.uts.edu.au|/courses/|student=international&type=international", "www.uow.edu.au|/study/courses/|students=international", "study.unimelb.edu.au|/find/courses/|residency=international", "www.wgtn.ac.nz|/explore/|international=true", "www.acu.edu.au|/course/|type=International"]'::jsonb,
   null, null, 'rows', 608, 'Official link', 'security.course_link_international_view_v1 (search projection official_course_url; Portal course drawer)', 'CF-247 s1486 FB-7.C05-05 UTS link shows domestic; Platform Admin 18:24 other providers')
on conflict do nothing;

create or replace function security.course_link_international_view_v1(p_url text)
 returns text
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1486: the provider's international view of a served official link (setting course_link.international_views, "host|path prefix|query")
  select coalesce((
    select split_part(p_url, '#', 1) || case when strpos(split_part(p_url, '#', 1), '?') > 0 then '&' else '?' end || split_part(r, '|', 3)
           || case when strpos(p_url, '#') > 0 then '#' || substr(p_url, strpos(p_url, '#') + 1) else '' end
      from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'course_link.international_views'), '[]'::jsonb)) r
     where split_part(r, '|', 3) <> ''
       and lower(substring(p_url from '^https?://([^/?#]+)')) = lower(split_part(r, '|', 1))
       and coalesce(substring(p_url from '^https?://[^/?#]+(/[^?#]*)'), '/') like split_part(r, '|', 2) || '%'
       and strpos(lower(split_part(p_url, '#', 1)), lower(split_part(split_part(r, '|', 3), '=', 1)) || '=') = 0
     limit 1), p_url)
$function$;
comment on function security.course_link_international_view_v1(text) is 'CF-247 s1486: a served official course link in the provider''s international view (setting course_link.international_views); the stored link is unchanged';

do $edit$
declare v_def text; v_new text; f regprocedure;
begin
  foreach f in array array['search.refresh_course_enrichment_core_v1(boolean)'::regprocedure, 'search.refresh_course_enrichment_core_scoped_v1(uuid[],boolean)'::regprocedure] loop
    v_def := pg_get_functiondef(f);
    if (select count(*) from regexp_matches(v_def, 'then lk\.url end as official_course_url', 'g')) <> 1 then raise exception 'CF-247 s1486: % does not hold the official_course_url line once', f; end if;
    v_new := replace(v_def, 'then lk.url end as official_course_url', 'then security.course_link_international_view_v1(lk.url) end as official_course_url');
    execute v_new;
  end loop;
  v_def := pg_get_functiondef('public.ui_course_detail(uuid)'::regprocedure);
  if (select count(*) from regexp_matches(v_def, '''course_url'', coalesce\(', 'g')) <> 1
     or (select count(*) from regexp_matches(v_def, E'limit 1\\)\n    \\),\n    ''duration_value''', 'g')) <> 1 then
    raise exception 'CF-247 s1486: ui_course_detail does not hold the course_url block once';
  end if;
  v_new := replace(replace(v_def, '''course_url'', coalesce(', '''course_url'', security.course_link_international_view_v1(coalesce('),
                   E'limit 1)\n    ),\n    ''duration_value''', E'limit 1)\n    )),\n    ''duration_value''');
  execute v_new;
end $edit$;

insert into search.refresh_requests(requested_by) values ('s1486 official links in the provider international view (UTS)');
-- live on deploy (Immediate Live Activation): the courses on a listed site are re-projected now, not at the next refresh
select search.refresh_course_enrichment_core_scoped_v1(array(select l.course_id from catalogue.course_links l
         where l.link_type = 'official_course' and l.status = 'active' and security.course_link_international_view_v1(l.url) <> l.url), true);

do $p$
declare v jsonb := security.consumer_api_check_v1(); b record; u text := 'https://www.uts.edu.au/courses/master-of-information-technology';
begin
  select * into b from s1486_before;
  if security.course_link_international_view_v1(u) <> u || '?student=international&type=international' then raise exception 'post-check: UTS view not added'; end if;
  if security.course_link_international_view_v1(u || '?student=international&type=international') <> u || '?student=international&type=international' then raise exception 'post-check: view added twice'; end if;
  if security.course_link_international_view_v1(u || '#fees') <> u || '?student=international&type=international#fees' then raise exception 'post-check: fragment not kept'; end if;
  if security.course_link_international_view_v1('https://www.handbook.uts.edu.au/courses//c10243.html') <> 'https://www.handbook.uts.edu.au/courses//c10243.html'
     or security.course_link_international_view_v1('https://www.uts.edu.au/forms/x-info-pack') <> 'https://www.uts.edu.au/forms/x-info-pack'
     or security.course_link_international_view_v1('https://www.swinburne.edu.au/course/undergraduate/bachelor-of-business/') <> 'https://www.swinburne.edu.au/course/undergraduate/bachelor-of-business/'
     or security.course_link_international_view_v1(null) is not null then raise exception 'post-check: an address outside the setting changed'; end if;
  if (select count(*) from regexp_matches(pg_get_functiondef('search.refresh_course_enrichment_core_v1(boolean)'::regprocedure), 'course_link_international_view_v1\(lk\.url\)', 'g')) <> 1
     or (select count(*) from regexp_matches(pg_get_functiondef('search.refresh_course_enrichment_core_scoped_v1(uuid[],boolean)'::regprocedure), 'course_link_international_view_v1\(lk\.url\)', 'g')) <> 1
     or (select count(*) from regexp_matches(pg_get_functiondef('public.ui_course_detail(uuid)'::regprocedure), '''course_url'', security\.course_link_international_view_v1\(coalesce\(', 'g')) <> 1 then
    raise exception 'post-check: a served link is not read through the international view';  -- ui_course_detail is role-gated (null outside a signed-in session), so its text is checked
  end if;
  if (select official_course_url from search.course_documents where course_id = '61fe4af1-1f3a-41bd-a66b-566098e0dc3f') is distinct from u || '?student=international&type=international'
     or (public.website_v2_course('084256C')::jsonb->'item'->>'official_url') is distinct from u || '?student=international&type=international' then
    raise exception 'post-check: the Website does not serve the UTS international view: %', public.website_v2_course('084256C')::jsonb->'item'->>'official_url';
  end if;
  if (select count(*) from search.course_documents d where d.official_course_url like 'https://www.swinburne.edu.au/%' and d.official_course_url like '%?%') <> 0 then raise exception 'post-check: a site outside the setting changed'; end if;
  if security.course_link_international_view_v1('https://study.unimelb.edu.au/find/courses/graduate/master-of-design-and-production/') <> 'https://study.unimelb.edu.au/find/courses/graduate/master-of-design-and-production/?residency=international'
     or security.course_link_international_view_v1('https://www.wgtn.ac.nz/explore/x/about?programme=y') <> 'https://www.wgtn.ac.nz/explore/x/about?programme=y&international=true'
     or security.course_link_international_view_v1('https://www.acu.edu.au/course/master-of-philosophy?type=International') <> 'https://www.acu.edu.au/course/master-of-philosophy?type=International'
     or security.course_link_international_view_v1('https://www.monash.edu/study/course/0069?international=true') <> 'https://www.monash.edu/study/course/0069?international=true' then
    raise exception 'post-check: a provider view is not as seeded';
  end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: locks or cron changed'; end if;
  if (select md5(string_agg(l.id::text || l.url || coalesce(l.status, ''), '|' order by l.id)) from catalogue.course_links l) is distinct from b.links then raise exception 'post-check: a stored link changed'; end if;
end $p$;
