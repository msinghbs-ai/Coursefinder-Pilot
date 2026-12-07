-- CF-247 s1770 (S2-Build, 7 Dec 2026; engine defect 7, COORD-20261207-345): the plan stage also plans the international view a mapping declares.
--   Live (11:05): security.mapping_qualify_pages_v2(Melbourne, v12) returned 2 pages although s1762 attached 181 Melbourne crawl pages and v12's
--   url_pattern matches 569 stored crawl pages. v12 declares its international view as page_view.query "residency=international" (the default course
--   page is the domestic view and prints only the provider's footer CRICOS). Every crawled page is the default domestic view, so the qualification page
--   set, which keeps only addresses carrying the declared view, is right to leave them out; nothing planned or fetched the declared view's address.
--   security.university_run_plan_links_v1 (s1771) now also plans, for each own-host course plan of the university, the same address with the query
--   pair its mapping declares as the international view (page_view type query; the latest version that is not retired, and any active or qualified
--   version), at the same course, when the address fits that version's url_pattern. A stored copy of that exact address makes the plan stored; otherwise the fetch stage captures it. An existing plan is
--   never changed. mapping_qualify_pages_v2 then finds the international pages without any change to it.
-- Also: every address lookup in these two functions uses the lower(source_url) index, then the exact address (the only other index on the address
--   leads with source_id, so an exact-address lookup scanned it: 536 Melbourne lookups took 17 s and timed the rehearsal out).
-- Replaces: security.university_run_plan_links_v1 (49d116da…) and security.fetch_plan_attach_crawl_v1 (694ab54f…), whole functions.
-- Retires: nothing.
-- One helper (security.pg_regex_valid_v1). No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.university_run_plan_links_v1(uuid)'::regprocedure)) not like '49d116da%' then raise exception 's1770 pre-check: plan links'; end if;
  if md5(pg_get_functiondef('security.fetch_plan_attach_crawl_v1(uuid)'::regprocedure)) not like '694ab54f%' then raise exception 's1770 pre-check: attach'; end if;
end $pre$;

create or replace function security.pg_regex_valid_v1(p_pattern text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
-- s1770: true when the pattern compiles as a PostgreSQL regular expression, so one bad mapping pattern never stops a plan stage
begin
  if p_pattern is null then return false; end if;
  perform '' ~* p_pattern;
  return true;
exception when others then return false;
end $function$;
comment on function security.pg_regex_valid_v1(text) is 'CF-247 s1770: true when the pattern compiles as a PostgreSQL regular expression';
revoke all on function security.pg_regex_valid_v1(text) from public, anon, authenticated, service_role;

-- s1770: address lookups use the lower(source_url) index (the only index on the address leads with source_id), then the exact address
create or replace function security.fetch_plan_attach_crawl_v1(p_provider uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1762: a planned row takes the stored crawl page of its own address (trailing slash set aside); no course is bound here
-- s1770: the address is found through the lower(source_url) index, then compared exactly
declare n integer;
begin
  with pick as (
    select distinct on (f.id) f.id plan_id, e.id evidence_id, e.content_hash sha
      from pipeline.university_fetch_plans f
      join pipeline.evidence_artifacts e
        on lower(e.source_url) in (lower(f.url), lower(rtrim(f.url, '/')), lower(rtrim(f.url, '/')) || '/')
       and e.source_url in (f.url, rtrim(f.url, '/'), rtrim(f.url, '/') || '/')
       and e.metadata->>'kind' = 'ondemand_crawl_page' and e.metadata->>'provider_id' = p_provider::text
       and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and (e.valid_to is null or e.valid_to > now())
     where f.provider_id = p_provider and f.state = 'planned' and f.evidence_id is null
       and security.provider_page_host_v1(p_provider, f.url) = 'own'
     order by f.id, e.captured_at desc nulls last, e.id
  )
  update pipeline.university_fetch_plans f
     set state = 'fetched', evidence_id = pick.evidence_id, last_sha256 = pick.sha, last_fetched_at = now(), updated_at = now()
    from pick where f.id = pick.plan_id and f.state = 'planned' and f.evidence_id is null;
  get diagnostics n = row_count;
  return n;
end $function$;
comment on function security.fetch_plan_attach_crawl_v1(uuid) is 'CF-247 s1762, s1770: planned fetch rows take the stored crawl page of their own address (own host, sha256; found through the lower(source_url) index); binds no course';
revoke all on function security.fetch_plan_attach_crawl_v1(uuid) from public, anon, authenticated, service_role;

create or replace function security.university_run_plan_links_v1(p_provider uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1771: the university's active official course links and bound course pages become course fetch plans (exact address, own host)
-- s1770: each own-host course plan is also planned at the international view the university's mapping declares (page_view query)
declare v_planned int; v_views int; v_attached int;
begin
  with u as (
    select distinct on (x.url) x.course_id, x.url from (
      select l.course_id, regexp_replace(l.url, '#.*$', '') url, 1 pri
        from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
       where c.provider_id = p_provider and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')
      union all
      select g.course_id, regexp_replace(e.source_url, '#.*$', ''), 2
        from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id join catalogue.courses c on c.id = g.course_id
       where c.provider_id = p_provider and c.lifecycle_status = 'active' and g.status = 'bound'
    ) x
    where x.url ~ '^https?://' and security.provider_page_host_v1(p_provider, x.url) = 'own'
    order by x.url, x.pri, x.course_id
  ), ins as (
    insert into pipeline.university_fetch_plans (provider_id, url, kind, course_id, evidence_id, last_sha256, state)
    select p_provider, u.url, 'course', u.course_id, e.id, e.content_hash, case when e.id is null then 'planned' else 'stored' end
      from u left join lateral (select ea.id, ea.content_hash from pipeline.evidence_artifacts ea
                                 where lower(ea.source_url) = lower(u.url) and ea.source_url = u.url and ea.storage_path is not null and ea.content_hash ~ '^[0-9a-f]{64}$'
                                   and (ea.valid_to is null or ea.valid_to > now())
                                 order by ea.captured_at desc nulls last, ea.id limit 1) e on true
    on conflict (provider_id, url) do update set course_id = excluded.course_id, updated_at = now()
      where pipeline.university_fetch_plans.kind = 'course' and pipeline.university_fetch_plans.course_id is null
    returning 1
  ) select count(*) into v_planned from ins;
  -- s1770: the declared international view of each own-host course plan (the query pair added; an address that already carries it is skipped)
  with q as (
    select distinct btrim(ltrim(v.mapping#>>'{page_view,query}', '?')) q, v.mapping->>'url_pattern' pat
      from pipeline.uni_adapter_mapping_versions v
     where v.provider_id = p_provider and v.mapping#>>'{page_view,type}' = 'query' and nullif(btrim(v.mapping#>>'{page_view,query}'), '') is not null
       and security.pg_regex_valid_v1(nullif(v.mapping->>'url_pattern', '')) and v.state <> 'retired'
       and (v.state in ('active', 'qualified')
            or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version)
            or v.version = (select max(w.version) from pipeline.uni_adapter_mapping_versions w where w.provider_id = v.provider_id and w.state <> 'retired'))
  ), views as (
    select distinct on (vu.url) vu.course_id, vu.url from (
      select f.course_id, regexp_replace(f.url, '#.*$', '') || case when position('?' in f.url) > 0 then '&' else '?' end || q.q url
        from pipeline.university_fetch_plans f cross join q
       where f.provider_id = p_provider and f.kind = 'course' and f.course_id is not null and q.q ~* '^[a-z0-9_.-]+=[a-z0-9_.-]+$'
         and position(lower(q.q) in lower(f.url)) = 0 and regexp_replace(f.url, '#.*$', '') ~* q.pat
         and security.provider_page_host_v1(p_provider, f.url) = 'own'
    ) vu order by vu.url, vu.course_id
  ), vins as (
    insert into pipeline.university_fetch_plans (provider_id, url, kind, course_id, evidence_id, last_sha256, state)
    select p_provider, views.url, 'course', views.course_id, e.id, e.content_hash, case when e.id is null then 'planned' else 'stored' end
      from views left join lateral (select ea.id, ea.content_hash from pipeline.evidence_artifacts ea
                                     where lower(ea.source_url) = lower(views.url) and ea.source_url = views.url and ea.storage_path is not null and ea.content_hash ~ '^[0-9a-f]{64}$'
                                       and (ea.valid_to is null or ea.valid_to > now())
                                     order by ea.captured_at desc nulls last, ea.id limit 1) e on true
    on conflict (provider_id, url) do nothing
    returning 1
  ) select count(*) into v_views from vins;
  v_attached := security.fetch_plan_attach_crawl_v1(p_provider);
  return jsonb_build_object('planned_from_links', v_planned, 'planned_international_views', v_views, 'attached_crawl_pages', v_attached);
end $function$;
comment on function security.university_run_plan_links_v1(uuid) is 'CF-247 s1771, s1770: active official course links and bound course pages become course fetch plans (exact address, own host), each also at the international view its mapping declares; then stored crawl pages attach (s1762)';
revoke all on function security.university_run_plan_links_v1(uuid) from public, anon, authenticated, service_role;
