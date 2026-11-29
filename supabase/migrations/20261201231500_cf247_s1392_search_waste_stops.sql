-- CF-247 s1392 (30 Nov 2026, S1-Build; PC-20261130-0804-S1-REVIEW "identify ineffective search patterns and prevent wasted credits"): two more
-- stops in the existing course page search stop (security.fc_search_stopped_for_v1, read by the search picker, and security.fc_search_stopped_v1,
-- read by the reports), each released by Search again or the existing search_stop_window_days window, as the current stops are:
--   1. zero results in a row: the provider's latest search.zero_results_in_row_stop (3) title searches returned no result at all (its site is not
--      in the search index for these titles); in the 24 h to 30 Nov 08:10 AEDT, 266 of 697 searches returned nothing.
--   2. unreadable pages in a row: the provider's latest search.unreadable_in_row_stop (5) title-search pages are all unreadable (blocked, fetch
--      failed, or still needing a render after a read attempt) and none was read; for example University of Tasmania, 23 pages on
--      figshare.utas.edu.au (a repository, Forbidden) for 456 search credits in 7 days.
-- The existing stops (search_stop_after with no page read; search.wrong_in_row_stop wrong pages; a Platform Admin hold) are unchanged.
-- Measured 7-day funnel (2,070 searches, 8,146 credits): 221 found, 136 bound, 57 read with evidence, 36 courses with a field admitted.
-- Replaces: security.fc_search_stopped_for_v1, security.fc_search_stopped_v1 (two more stop conditions)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('security.fc_search_stopped_for_v1(uuid)'::regprocedure)) <> 'ac23aea3ccab05fc62069dfb02fc26f6'
     or md5(pg_get_functiondef('security.fc_search_stopped_v1()'::regprocedure)) <> '16dbaa394f9e566f24009b61c365b7f6' then
    raise exception 'CF-247 s1392: a course search stop function is not the expected live definition';
  end if;
end $g$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'search.zero_results_in_row_stop', 'Course-page search: stop after searches with no result in a row',
   'A provider''s course page search stops (until Search again, or the search stop window) when its latest this many title searches returned no result at all: its site is not in the search index for these titles, so more searches cost credits and find nothing.',
   'number', to_jsonb(3), 2, 50, 'searches', 1188, 'Course search', 'security.fc_search_stopped_for_v1, security.fc_search_stopped_v1', 'CF-247 s1392 (PC-20261130-0804-S1-REVIEW)'),
  ('pipeline', 'search.unreadable_in_row_stop', 'Course-page search: stop after unreadable pages in a row',
   'A provider''s course page search stops (until Search again, or the search stop window) when its latest this many title-search pages are all unreadable (blocked, fetch failed, or still needing a render after a read attempt) and none was read.',
   'number', to_jsonb(5), 2, 50, 'pages', 1189, 'Course search', 'security.fc_search_stopped_for_v1, security.fc_search_stopped_v1', 'CF-247 s1392 (PC-20261130-0804-S1-REVIEW)')
on conflict do nothing;

CREATE OR REPLACE FUNCTION security.fc_search_stopped_for_v1(p_provider uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with w as (select greatest(now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int),
                             coalesce((select max(r.resumed_at) from pipeline.firecrawl_search_resumes r where r.provider_id = p_provider), '-infinity'::timestamptz)) since)
  select
    -- too many searches with no page read since (search_stop_after in search_stop_window_days)
    (select count(*) from pipeline.coverage_vendor_usage x, w
      where x.provider_id = p_provider and x.purpose = 'course_link_search' and x.at > w.since and x.at < now() - interval '1 hour')  -- fixed: searches still in flight are not counted
      >= security.fc_setting_num_v1('search_stop_after', 30)
    and not exists (select 1 from pipeline.coverage_course_pages pg, w where pg.provider_id = p_provider and pg.read_at > w.since and pg.status = 'bound' and pg.read_status = 'read')
  or
    -- the latest search.wrong_in_row_stop title-search pages that were read were all the wrong page
    coalesce((select count(*) >= security.pipeline_num_v1('search.wrong_in_row_stop', 20)::int and count(*) filter (where y.status = 'bound' and y.read_status = 'read') = 0
                from (select pg.status, pg.read_status from pipeline.coverage_course_pages pg, w
                       where pg.provider_id = p_provider and pg.basis = 'title_search' and pg.read_at is not null and pg.bound_at > w.since
                       order by pg.bound_at desc limit security.pipeline_num_v1('search.wrong_in_row_stop', 20)::int) y), false)
  or
    -- s1392: the latest search.zero_results_in_row_stop title searches returned no result at all
    coalesce((select count(*) >= security.pipeline_num_v1('search.zero_results_in_row_stop', 3)::int
                     and count(*) filter (where y.state in ('found', 'verified') or jsonb_array_length(coalesce(y.results, '[]'::jsonb)) > 0) = 0
                from (select s.state, s.results from pipeline.course_link_search s, w
                       where s.provider_id = p_provider and s.stage = 'title' and s.state in ('none', 'found', 'verified') and s.done_at > w.since
                       order by s.done_at desc limit security.pipeline_num_v1('search.zero_results_in_row_stop', 3)::int) y), false)
  or
    -- s1392: the latest search.unreadable_in_row_stop title-search pages are all unreadable and none was read
    coalesce((select count(*) >= security.pipeline_num_v1('search.unreadable_in_row_stop', 5)::int
                     and count(*) filter (where not (y.read_status in ('blocked', 'fetch_failed') or (y.read_status = 'needs_render' and coalesce(y.read_attempts, 0) >= 1))) = 0
                from (select pg.read_status, pg.read_attempts from pipeline.coverage_course_pages pg, w
                       where pg.provider_id = p_provider and pg.basis = 'title_search' and pg.bound_at > w.since and pg.read_status is not null
                       order by pg.bound_at desc limit security.pipeline_num_v1('search.unreadable_in_row_stop', 5)::int) y), false)
  or
    -- held by the Platform Admin for an adapter check
    exists (select 1 from pipeline.firecrawl_search_holds h where h.provider_id = p_provider
             and not exists (select 1 from pipeline.firecrawl_search_resumes r where r.provider_id = h.provider_id and r.resumed_at > h.held_at))
$function$;

CREATE OR REPLACE FUNCTION security.fc_search_stopped_v1()
 RETURNS TABLE(provider_id uuid, searches bigint, since timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with s as (
  with w as (select u.provider_id, greatest(now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int), coalesce(max(r.resumed_at), '-infinity'::timestamptz)) since
               from (select distinct x.provider_id from pipeline.coverage_vendor_usage x where x.purpose = 'course_link_search' and x.at > now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int)) u
               left join pipeline.firecrawl_search_resumes r on r.provider_id = u.provider_id group by u.provider_id)
  select w.provider_id, count(*) searches, w.since
    from w join pipeline.coverage_vendor_usage x on x.provider_id = w.provider_id and x.purpose = 'course_link_search' and x.at > w.since and x.at < now() - interval '1 hour' -- fixed: searches still in flight are not counted
   where not exists (select 1 from pipeline.coverage_course_pages pg where pg.provider_id = w.provider_id and pg.read_at > w.since and pg.status = 'bound' and pg.read_status = 'read')
   group by w.provider_id, w.since
  having count(*) >= security.fc_setting_num_v1('search_stop_after', 30)),
  -- s1392: providers stopped by no result in a row or by unreadable pages in a row (the same rules as security.fc_search_stopped_for_v1)
  s1392 as (
    select u.provider_id, u.n, u.since from (
      select x.provider_id, count(*) n, min(x.done_at) since
        from (select c.provider_id, c.state, c.results, c.done_at, row_number() over (partition by c.provider_id order by c.done_at desc) rn
                from pipeline.course_link_search c
               where c.stage = 'title' and c.state in ('none', 'found', 'verified')
                 and c.done_at > now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int)
                 and c.done_at > coalesce((select max(r.resumed_at) from pipeline.firecrawl_search_resumes r where r.provider_id = c.provider_id), '-infinity'::timestamptz)) x
       where x.rn <= security.pipeline_num_v1('search.zero_results_in_row_stop', 3)::int
       group by x.provider_id
      having count(*) >= security.pipeline_num_v1('search.zero_results_in_row_stop', 3)::int
         and count(*) filter (where x.state in ('found', 'verified') or jsonb_array_length(coalesce(x.results, '[]'::jsonb)) > 0) = 0
      union
      select y.provider_id, count(*) n, min(y.bound_at) since
        from (select pg.provider_id, pg.read_status, pg.read_attempts, pg.bound_at, row_number() over (partition by pg.provider_id order by pg.bound_at desc) rn
                from pipeline.coverage_course_pages pg
               where pg.basis = 'title_search' and pg.read_status is not null
                 and pg.bound_at > now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int)
                 and pg.bound_at > coalesce((select max(r.resumed_at) from pipeline.firecrawl_search_resumes r where r.provider_id = pg.provider_id), '-infinity'::timestamptz)) y
       where y.rn <= security.pipeline_num_v1('search.unreadable_in_row_stop', 5)::int
       group by y.provider_id
      having count(*) >= security.pipeline_num_v1('search.unreadable_in_row_stop', 5)::int
         and count(*) filter (where not (y.read_status in ('blocked', 'fetch_failed') or (y.read_status = 'needs_render' and coalesce(y.read_attempts, 0) >= 1))) = 0) u)
  select s.provider_id, s.searches, s.since from s
  union all
  -- 21 Oct 2026: the latest search.wrong_in_row_stop title-search pages that were read were all the wrong page (until Search again)
  select z.provider_id, z.n, z.since from (
    select y.provider_id, count(*) n, min(y.bound_at) since, count(*) filter (where y.status = 'bound' and y.read_status = 'read') good
      from (select pg.provider_id, pg.status, pg.read_status, pg.bound_at,
                   row_number() over (partition by pg.provider_id order by pg.bound_at desc) rn
              from pipeline.coverage_course_pages pg
             where pg.basis = 'title_search' and pg.read_at is not null
               and pg.bound_at > now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int)
               and pg.bound_at > coalesce((select max(r.resumed_at) from pipeline.firecrawl_search_resumes r where r.provider_id = pg.provider_id), '-infinity'::timestamptz)) y
     where y.rn <= security.pipeline_num_v1('search.wrong_in_row_stop', 20)::int
     group by y.provider_id) z
   where z.n >= security.pipeline_num_v1('search.wrong_in_row_stop', 20)::int and z.good = 0
     and z.provider_id not in (select s2.provider_id from s s2)
  union all
  select d.provider_id, d.n, d.since from (select distinct on (s1392.provider_id) s1392.* from s1392 order by s1392.provider_id, s1392.since) d
   where d.provider_id not in (select s2.provider_id from s s2)
     and d.provider_id not in (select z2.provider_id from (
           select y.provider_id, count(*) n, count(*) filter (where y.status = 'bound' and y.read_status = 'read') good
             from (select pg.provider_id, pg.status, pg.read_status, row_number() over (partition by pg.provider_id order by pg.bound_at desc) rn
                     from pipeline.coverage_course_pages pg
                    where pg.basis = 'title_search' and pg.read_at is not null
                      and pg.bound_at > now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int)
                      and pg.bound_at > coalesce((select max(r.resumed_at) from pipeline.firecrawl_search_resumes r where r.provider_id = pg.provider_id), '-infinity'::timestamptz)) y
            where y.rn <= security.pipeline_num_v1('search.wrong_in_row_stop', 20)::int group by y.provider_id) z2
          where z2.n >= security.pipeline_num_v1('search.wrong_in_row_stop', 20)::int and z2.good = 0)
  union all
  -- v2.15.265: held by the Platform Admin for an adapter check, until Search again
  select h.provider_id, 0::bigint, h.held_at from pipeline.firecrawl_search_holds h
   where not exists (select 1 from pipeline.firecrawl_search_resumes r where r.provider_id = h.provider_id and r.resumed_at > h.held_at)
     and h.provider_id not in (select s2.provider_id from s s2)
$function$;

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  -- the measured cases are stopped
  if not security.fc_search_stopped_for_v1((select id from catalogue.providers where canonical_name ilike 'University of Tasmania%' limit 1)) then
    raise exception 'post-check: University of Tasmania (23 unreadable repository pages) is not stopped';
  end if;
end $post$;
