-- CF-247 s1558 (S1-Build, 3 Dec 2026). AU-ADMISSION-MAP (3): course link candidates "found" but never verified.
-- Replaces: security.course_link_bind_v1(uuid, uuid, text, text) (in-place edit; live md5 000a3c2813aa05928815d206a919c8c6).
-- Retires: nothing.
--
-- Platform Admin 3 Dec 2026 09:57 (AU-ADMISSION-MAP-20261203 item 3): 952 AU candidates are "found" but never verified; find the stuck step and clear it.
-- Stuck step: course_link_bind_v1 replaces a course's bound page only when that page is not bound, was itself bound by a search, or a re-find is open.
-- For most "found" rows the course already had a page bound by another route (a list, an adapter or a crawl) at a different address, so the search
-- candidate was never bound, never read and never verified:
--   - the other page reads and its identity is confirmed (AU 321 title + 101 CRICOS at 10:10): the course already has its verified page and the search is
--     stale. It is settled as verified on that page (bound_url = the page read), so it no longer counts as waiting;
--   - the other page has never read successfully (fetch failed, blocked, robots, not HTML, too thin; AU about 370 at 10:10): the candidate could
--     never take its place. The bind now also replaces a bound page that has never been read successfully (no evidence kept), and the stuck rows are
--     bound to their candidate now (logged in pipeline.page_link_repairs). A page that read before keeps its reading, as before.
-- Pages waiting for a browser read (needs render), pages not yet read, and refused candidates are left as they are (they move on their own route).
-- No new cron, no new setting. Nothing dropped or deleted.

do $ed$
declare d text := pg_get_functiondef('security.course_link_bind_v1(uuid, uuid, text, text)'::regprocedure);
        o text := $o$      or exists (select 1 from pipeline.page_refind r where r.course_id = pipeline.coverage_course_pages.course_id and r.state = 'open');$o$;
        n text := $n$      or exists (select 1 from pipeline.page_refind r where r.course_id = pipeline.coverage_course_pages.course_id and r.state = 'open')
      -- s1558: a bound page that has never been read successfully (no evidence kept) gives way to a found candidate
      or (pipeline.coverage_course_pages.evidence_id is null
          and pipeline.coverage_course_pages.read_status in ('fetch_failed', 'blocked', 'robots_disallowed', 'not_html', 'too_thin'));$n$;
begin
  if position('s1558' in d) > 0 then return; end if;
  if md5(d) <> '000a3c2813aa05928815d206a919c8c6' then raise exception 's1558 pre-check: course_link_bind_v1 is not the expected definition (md5 %)', md5(d); end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1558: the re-find fragment does not occur exactly once'; end if;
  execute replace(d, o, n);
end $ed$;

-- clear 1: the course already has a page that reads with its identity confirmed; the search candidate is stale
-- rows held by a running job (the re-capture is updating pages now) are skipped, never waited for: they stay "found" and are listed by the post-check
with pick as (
  select x.course_id, g.url from pipeline.course_link_search x join pipeline.coverage_course_pages g on g.course_id = x.course_id
   where x.state = 'found' and g.status = 'bound' and g.read_status = 'read'
     and g.identity_basis is not null and g.evidence_id is not null and g.url is distinct from x.bound_url
   for update of x skip locked),
s as (
  update pipeline.course_link_search x set state = 'verified', bound_url = pick.url, done_at = now()
    from pick where x.course_id = pick.course_id
  returning x.course_id)
select count(*) from s;

-- clear 2: the bound page never read successfully; the found candidate takes its place now (same bind, same refusal checks), logged
create temporary table s1558_rebind as
select x.course_id, x.provider_id, g.url old_url, x.bound_url new_url, x.stage
  from pipeline.course_link_search x join pipeline.coverage_course_pages g on g.course_id = x.course_id
 where x.state = 'found' and x.bound_url is not null and g.url is distinct from x.bound_url and g.status = 'bound'
   and g.evidence_id is null and g.read_status in ('fetch_failed', 'blocked', 'robots_disallowed', 'not_html', 'too_thin')
   and not security.page_refused_v1(x.course_id, x.bound_url)
 for update of g skip locked;

select security.course_link_bind_v1(r.course_id, r.provider_id, r.new_url, r.stage || '_search') from s1558_rebind r;

insert into pipeline.page_link_repairs(course_id, provider_id, old_url, new_url, reason)
select r.course_id, r.provider_id, r.old_url, r.new_url,
       'CF-247 s1558 (Platform Admin 3 Dec 2026 09:57): the bound page never read successfully; the ' || r.stage || ' search candidate found for the course takes its place'
  from s1558_rebind r join pipeline.coverage_course_pages g on g.course_id = r.course_id and g.url = r.new_url;

do $post$
begin
  if position('s1558' in pg_get_functiondef('security.course_link_bind_v1(uuid, uuid, text, text)'::regprocedure)) = 0 then
    raise exception 's1558 post-check: the bind edit is missing';
  end if;
  raise notice 's1558 post-check: rebound %, still found %, bind md5 %',
    (select count(*) from s1558_rebind r join pipeline.coverage_course_pages g on g.course_id = r.course_id and g.url = r.new_url),
    (select count(*) from pipeline.course_link_search where state = 'found'),
    md5(pg_get_functiondef('security.course_link_bind_v1(uuid, uuid, text, text)'::regprocedure));
end $post$;
