-- CF-247 s1430 (S2-RM-Design; PC-20261130-0201-OUTCOME, DW05; S1-Build request on admin #1293 comment 7281816733, 1 Dec 2026 01:45 AEDT:
-- "name the owner and the rule for excluding location or campus pages from title-search binding").
-- Found: title search binds a provider's location and contact pages as course pages. The read then refuses each one, and the binder
--   moves to the next search result, which is often another location page. Each step costs a paid render. Measured live (read only),
--   1 Dec 2026 02:05 AEDT:
--   - Academy of Diving 3887 / 2235 went location.php?id=1 -> location.php?id=22, and location.php?id=26 -> p-locat.php?id=18;
--     one Firecrawl render each since 13:00 UTC, with no evidence, identity or link from either;
--   - 10 earlier location or contact bindings at 9 providers ended as identity_mismatch after a read;
--   - 5 such pages are bound now (Academy of Diving 2, Xceed Training 2, WCE 1), all needs_render, with no identity, no lock and no
--     active official link.
-- Rule: the existing central rule, the setting pages.not_course_patterns ("Never a course page", Settings > Pipeline settings >
--   Course pages), read by security.not_course_page_v1 in the trigger coverage_page_refused_host on pipeline.coverage_course_pages.
--   That trigger already covers every binding lane (title search, CRICOS search, find-and-bind, search pass, relink, re-find), so no
--   binder code changes. Three patterns are added:
--   - a location page script: /location.php, /p-locat.php, /locations.php (with or without a query);
--   - a locations page as the last path part: /locations, /our-locations, /campus-locations, /find-locations;
--   - a contact page as the last path part: /contact, /contact-us, /contact-<anything>, /find-us.
--   A campus inside a course address (e.g. sit.ac.nz/programme/course/<title>/campus/Queenstown) is not matched, nor is a contact path
--   with more parts after it (e.g. trinity.sa.edu.au/contact/enrolments/international-students, read by CRICOS code).
--   Measured against every row of pipeline.coverage_course_pages: 0 matches on a page that is read with an identity, set by hand or locked.
-- The pages bound now that match are marked as on 21 Oct 2026 (20261021235000): blocked for their course (pipeline.course_page_blocks),
--   status 'mismatch' / 'not_course_page', next read cleared. None has an active official link, so nothing reaches the consumer and no
--   search refresh is needed. A page read with an identity, set by hand or locked is never changed (guarded).
-- G1: no job. G2: an existing setting, changed with its reason and an audit event; no number in code. G3: no consumer object touched
--   (checked). Locks, cron, protected departures and human decisions untouched. No spend: it stops paid renders of these pages.
-- Replaces: the 21 Oct 2026 pattern list of pages.not_course_patterns (four patterns kept, three added).
-- Retires: nothing
-- Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the setting and page updates

create temp table s1430_guard on commit drop as
select (select count(*) from cron.job where active) as cron_before, (select count(*) from pipeline.manual_locks) as locks_before;

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'pages.not_course_patterns'
                  and jsonb_typeof(value) = 'array') then
    raise exception 'guard: setting pipeline.pages.not_course_patterns is missing or not a list';
  end if;
  if to_regprocedure('security.not_course_page_v1(text)') is null
     or not exists (select 1 from pg_trigger where tgname = 'coverage_page_refused_host' and tgrelid = 'pipeline.coverage_course_pages'::regclass and tgenabled <> 'D') then
    raise exception 'guard: the never-a-course-page rule (security.not_course_page_v1 in trigger coverage_page_refused_host) is not live';
  end if;
end $g$;

create temp table s1430_patterns(p text primary key) on commit drop;
insert into s1430_patterns(p) values
  ('/(p-)?locat(e|ion|ions)?\.php(\?|$)'),
  ('/(our-|find-|campus-)?locations?/?(\?.*)?$'),
  ('/(find-us|contact(-us)?(-[a-z0-9-]+)?)/?(\?.*)?$');

do $a$
declare
  v_reason constant text := 'CF-247 s1430 (S2-RM-Design, PC-20261130-0201-OUTCOME; S1-Build #1293 7281816733): location and contact pages are never a course page; title search kept binding them and each read cost a render';
  v_before jsonb; v_after jsonb;
begin
  select value into v_before from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'pages.not_course_patterns';
  v_after := v_before || coalesce((select jsonb_agg(p order by p) from s1430_patterns where not (v_before ? p)), '[]'::jsonb);
  if v_after <> v_before then
    update pipeline.platform_toolset_settings
       set value = v_after,
           help = 'Address patterns (regular expressions, case ignored) that are never a course page: library and research guides, thesis and journal repositories, archived handbooks, and a provider''s location or contact pages. A page matching one is not bound to a course by any job, unless a person entered that course''s official link.',
           reason = v_reason, updated_at = now()
     where toolset_key = 'pipeline' and key = 'pages.not_course_patterns';
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('toolsets', 'setting', 'pipeline.pages.not_course_patterns',
            jsonb_build_object('before', v_before, 'after', v_after, 'reason', v_reason, 'via', 'CF-247 s1430 migration'), null);
  end if;
end $a$;

-- Pages bound now that the rule refuses (a page read with an identity, set by hand or locked is never taken)
create temp table s1430_now on commit drop as
select cp.course_id, cp.url, cp.provider_id
  from pipeline.coverage_course_pages cp
 where cp.status in ('bound', 'ambiguous') and security.not_course_page_v1(cp.url)
   and coalesce(cp.basis, '') <> 'manual'
   and not (cp.read_status = 'read' and cp.identity_basis is not null)
   and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = cp.course_id and k.field in ('official_url', 'course_url'));

do $c$
begin
  if exists (select 1 from s1430_now n join catalogue.course_links l on l.course_id = n.course_id and l.url = n.url
              where l.link_type = 'official_course' and l.status = 'active') then
    raise exception 'guard: a page to be refused is an active official link; that needs a person, not this migration';
  end if;
end $c$;

insert into pipeline.course_page_blocks(course_id, url, reason)
select course_id, url, 'not a course page (pages.not_course_patterns: location or contact page), CF-247 s1430' from s1430_now
on conflict (course_id, url) do nothing;

update pipeline.coverage_course_pages cp set status = 'mismatch', read_status = 'not_course_page', identity_basis = null, next_read_at = null
  from s1430_now n where cp.course_id = n.course_id and cp.url = n.url;

insert into pipeline.admin_control_events(area, action, target, detail, actor)
select 'coverage', 'not_course_pages', 'course pages',
       jsonb_build_object('pages', count(*), 'providers', count(distinct provider_id),
                          'reason', 'CF-247 s1430: location and contact pages are never a course page (pages.not_course_patterns)'), null
  from s1430_now;

do $z$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (select cron_before from s1430_guard) <> (select count(*) from cron.job where active) then raise exception 'guard: active cron jobs changed'; end if;
  if (select locks_before from s1430_guard) <> (select count(*) from pipeline.manual_locks) then raise exception 'guard: manual locks changed'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API changed: %', v;
  end if;
  if exists (select 1 from pipeline.coverage_course_pages cp where cp.status in ('bound', 'ambiguous') and coalesce(cp.basis, '') <> 'manual'
              and security.not_course_page_v1(cp.url) and not (cp.read_status = 'read' and cp.identity_basis is not null)
              and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = cp.course_id and k.field in ('official_url', 'course_url'))) then
    raise exception 'guard: a location or contact page is still bound';
  end if;
end $z$;
