-- CF-247 s2351 English-CompanionPages (approved by name: COORD-S1 release 597 section 1, 31 Dec 2026 08:23, under the Platform Admin's delegation of 26 December for general engine fixes; every test of
-- the page, not IELTS alone: release 598 section 2). Database only. Generic engine: no university, country, course, address, score or word is written here.
--   The fault: some universities print a course's English scores on a second page of the course (its entry requirements page), not on the page the course is bound to. Admit now reads the bound page only,
--   so a first score is never found (NO_ENGLISH_ON_PAGE) and a wrong live score never replaced.
--   The change:
--   (1) security.admit_now_english_page_proofs_v1(courses, page) is today's proof of security.admit_now_english_proofs_v1, line for line, with one more argument. No page: the bound page, as today. A page:
--       that copy, only when security.entry_companion_basis_v1 (s2331) proves it to be this course's own; every other check stays (open copy, own host, refused page, shared page, audience, fresh signed
--       reading under the active mapping, international view, four parts, quote on the page).
--   (2) security.admit_now_english_proofs_v1 answers for the bound page first. Only when that page prints no score, or shows no proved international view, it asks the companion pages of the course
--       (security.entry_companion_copies_v1, rule key aer.companion_pages, the newest open copy of each address). A companion page without a score or without the international view is passed over; two
--       that give different answers hold the course (COMPANION_PAGES_DIFFER). No rule row: every answer is as before. The first fill and the replacement both read this function, so both take it.
--   (3) The page functions of the proofs (security.d74_course_pages_v1, security.d74_candidate_pages_v1 for English) name a companion page's course only for the one course and copy being asked, and ask
--       the proof of (1) themselves (security.english_companion_course_v1). Every other caller gets the rows it gets today.
--   (4) security.admit_now_replace_guard_v2 (s2350) accepts a proved companion page as the course's own page. And its hold OWN_PAGE_OF_A_PAST_EDITION is asked of every new page, the same course page
--       under another year's address included (asked by S1-Acceptance, 31 Dec 2026 08:23).
--   Binding, fees, starts, entry wording and the bulk writers are untouched.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule key or rule row. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: security.admit_now_english_proofs_v1 (md5 31aa6b8d), security.admit_now_replace_guard_v2 (s2350), and in place security.d74_course_pages_v1 (two places) and security.d74_candidate_pages_v1 (three places)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2351-english-companion-pages-contract.spec.mjs; rolled-back database test supabase/tests/s2351_english_companion_pages.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  if to_regprocedure('security.admit_now_replace_guard_v2(uuid,uuid,uuid)') is null then raise exception 's2351 pre-flight: s2350 is not live'; end if;
  for r in select * from (values
      ('security.admit_now_english_proofs_v1(uuid[])', '31aa6b8d5b0da5f724bbdb37f754084c'),
      ('security.d74_course_pages_v1(uuid,uuid)', '231589c0b2186cec2081acfc1dbd7438'),
      ('security.d74_candidate_pages_v1(uuid,uuid,text,integer)', '53c3acb76e01babd58a9b46c2dfc4580')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2351 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  perform set_config('s2351.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

create function security.english_companion_course_v1(p_provider uuid, p_evidence uuid)
returns uuid
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2351: the course a companion page is read for. Only the pair the English proof names in this transaction (cf.english_companion, course and copy), and only when the page proves that course itself
declare v_pair text := coalesce(current_setting('cf.english_companion', true), ''); v_course uuid;
begin
  if v_pair = '' or split_part(v_pair, ':', 2) is distinct from p_evidence::text then return null; end if;
  v_course := split_part(v_pair, ':', 1)::uuid;
  return case when security.entry_companion_basis_v1(p_provider, v_course, p_evidence) is not null then v_course end;
end $function$;
comment on function security.english_companion_course_v1(uuid, uuid) is 'CF-247 s2351: the course of a companion page the English proof is asking about, proved by security.entry_companion_basis_v1; null for every other page. Reads only.';

create function security.english_page_ielts_v1(p_provider uuid, p_job uuid, p_year integer, p_companion boolean)
returns table(evidence_id uuid, overall numeric, components jsonb, quote text, reason text, course_id uuid, sha256 text)
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2351: the IELTS proofs of a job as today; for a companion page never from proofs stored earlier, which were made without knowing its course
begin
  if p_companion and security.d74_proof_source_v1(p_provider, p_job, 'english', p_year) <> 'candidates' and cardinality(security.d74_container_pages_v1(p_provider, p_job, 'english', p_year)) = 0 then
    return query select p.evidence_id, p.overall, p.components, p.quote, p.reason, p.course_id, p.sha256 from security.d74_english_proofs_v2(p_provider, p_job, p_year) p;
  else
    return query select p.evidence_id, p.overall, p.components, p.quote, p.reason, p.course_id, p.sha256 from security.d74_english_proofs_pick_v1(p_provider, p_job, p_year) p;
  end if;
end $function$;
comment on function security.english_page_ielts_v1(uuid, uuid, integer, boolean) is 'CF-247 s2351: the IELTS proofs Admit now reads for one page; for a companion page not from stored proofs. Reads only.';

create function security.english_page_tests_v1(p_provider uuid, p_job uuid, p_year integer, p_companion boolean)
returns table(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2351: the same for the tests beside IELTS
begin
  if p_companion and security.d74_proof_ready_v1(p_provider, p_job, 'english', p_year) then return query select * from security.d74_english_test_proofs_v1(p_provider, p_job, p_year);
  else return query select * from security.d74_english_test_proofs_ck_v1(p_provider, p_job, p_year); end if;
end $function$;
comment on function security.english_page_tests_v1(uuid, uuid, integer, boolean) is 'CF-247 s2351: the proofs of the tests beside IELTS Admit now reads for one page; for a companion page not from stored proofs. Reads only.';

do $edit$
declare d text; r record; v_fn regprocedure; v_new text;
begin
  for r in select * from (values
    -- (1) the proof of today, with the page as one more argument
    (1, 'FUNCTION security.admit_now_english_proofs_v1(p_courses uuid[])', 'FUNCTION security.admit_now_english_page_proofs_v1(p_courses uuid[], p_page uuid)'),
    (1, 'c.lifecycle_status, g.evidence_id ev,', 'c.lifecycle_status, coalesce(p_page, g.evidence_id) ev,'),
    (1, 'left join pipeline.evidence_artifacts e on e.id = g.evidence_id order by', 'left join pipeline.evidence_artifacts e on e.id = coalesce(p_page, g.evidence_id) order by'),
    (1, $a$    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this',$a$, $b$    -- CF-247 s2351: a companion page is this course's by its heading and its own code, or by nothing
    if v_reason is null and p_page is not null and security.entry_companion_basis_v1(r.pid, r.id, p_page) is null then v_reason := 'COMPANION_NOT_PROVED'; end if;
    if v_reason is null and p_page is null then
      select jsonb_build_object('n', count(*), 'this',$b$),
    (1, $a$    perform set_config('cf.d74_proof_pages', r.ev::text, true);$a$, $b$    perform set_config('cf.english_companion', case when p_page is null then '' else r.id || ':' || p_page end, true);  -- s2351
    perform set_config('cf.d74_proof_pages', r.ev::text, true);$b$),
    (1, 'from security.d74_english_proofs_pick_v1(r.pid, j.id, v_year) p', 'from security.english_page_ielts_v1(r.pid, j.id, v_year, p_page is not null) p'),
    (1, 'from security.d74_english_test_proofs_ck_v1(r.pid, j.id, v_year) p', 'from security.english_page_tests_v1(r.pid, j.id, v_year, p_page is not null) p'),
    (1, $a$    perform set_config('cf.d74_proof_pages', v_pages, true);$a$, $b$    perform set_config('cf.english_companion', '', true);
    perform set_config('cf.d74_proof_pages', v_pages, true);$b$),
    -- (3) the page functions: a companion page's course, for the one pair being asked
    (2, $a$      result.evidence_sha256,retained.printed,identity.course_id,
      security.provider_page_host_v1(p_provider,e.source_url)='own' and (
$a$, $b$      result.evidence_sha256,retained.printed,coalesce(companion.course_id,identity.course_id),
      security.provider_page_host_v1(p_provider,e.source_url)='own' and (companion.course_id is not null or  -- CF-247 s2351: a proved companion page, for the English proof that asks about it
$b$),
    (2, $a$    ) identity on true
$a$, $b$    ) identity on true
    left join lateral (select security.english_companion_course_v1(p_provider,e.id) course_id) companion on true  -- CF-247 s2351
$b$),
    (3, $a$      identity.course_id,
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
$a$, $b$      coalesce(companion.course_id, identity.course_id),
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (companion.course_id is not null or  -- CF-247 s2351: a proved companion page, for the English proof that asks about it
$b$),
    (3, $a$    ) identity on true
$a$, $b$    ) identity on true
    left join lateral (select security.english_companion_course_v1(p_provider, e.id) course_id where p_field = 'english') companion on true  -- CF-247 s2351
$b$)) v(n, a, b) order by v.n loop
    if v_fn is distinct from (array['security.admit_now_english_proofs_v1(uuid[])', 'security.d74_course_pages_v1(uuid,uuid)', 'security.d74_candidate_pages_v1(uuid,uuid,text,integer)'])[r.n]::regprocedure then
      if d is not null then execute d; end if;
      v_fn := (array['security.admit_now_english_proofs_v1(uuid[])', 'security.d74_course_pages_v1(uuid,uuid)', 'security.d74_candidate_pages_v1(uuid,uuid,text,integer)'])[r.n]::regprocedure;
      d := pg_get_functiondef(v_fn);
    end if;
    if (length(d) - length(replace(d, r.a, ''))) <> length(r.a) then raise exception 's2351: a statement to change is not found exactly once in %: %', v_fn, left(r.a, 80); end if;  -- fixed: display width
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
end $edit$;
comment on function security.admit_now_english_page_proofs_v1(uuid[], uuid) is 'CF-247 s2351: the English proof of named courses on their bound page, or on one companion page proved to be the course''s own. Reads only.';

create or replace function security.admit_now_english_proofs_v1(p_courses uuid[])
 returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text, detail jsonb)
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2294, s2351: what Admit now can prove for each named course: the bound page first, and only when it prints no score or no proved international view, the course's companion pages
declare
  v_course uuid; v_own jsonb; v_try jsonb; v_got jsonb; v_page uuid; v_basis text; v_provider uuid; v_differ boolean;
  v_silent constant text[] := string_to_array('NO_ENGLISH_ON_PAGE INTERNATIONAL_VIEW_UNPROVED DOMESTIC_VIEW_SELECTED', ' ');  -- fixed: the answers that say the page gives an international student no score
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  for v_course in select x.u from (select distinct u from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses c on c.id = x.u order by c.provider_id, x.u loop
    select jsonb_agg(to_jsonb(p)) into v_own from security.admit_now_english_page_proofs_v1(array[v_course], null) p;
    v_got := null; v_differ := false; v_provider := (v_own #>> '{0,provider_id}')::uuid;
    if not exists (select 1 from jsonb_array_elements(v_own) z where not (z.value->>'reason' = any (v_silent) or z.value->>'reason' = 'IELTS_NOT_PROVED' and z.value #>> '{detail,ielts}' = any (v_silent))) then
      for v_page in select k from security.entry_companion_copies_v1(v_provider, v_course) k order by k loop
        continue when v_page = (v_own #>> '{0,evidence_id}')::uuid;
        v_basis := security.entry_companion_basis_v1(v_provider, v_course, v_page);
        continue when v_basis is null;
        select jsonb_agg(to_jsonb(p) || jsonb_build_object('detail', coalesce(p.detail, '{}'::jsonb) || jsonb_build_object('companion', v_basis))) into v_try from security.admit_now_english_page_proofs_v1(array[v_course], v_page) p;
        continue when not exists (select 1 from jsonb_array_elements(v_try) z where z.value->>'reason' <> all (v_silent));
        if v_got is null then v_got := v_try;
        elsif (select jsonb_agg(jsonb_build_array(z.value->'test_code', z.value->'overall', z.value->'components', z.value->'reason') order by z.value->>'test_code') from jsonb_array_elements(v_got) z)
              is distinct from (select jsonb_agg(jsonb_build_array(z.value->'test_code', z.value->'overall', z.value->'components', z.value->'reason') order by z.value->>'test_code') from jsonb_array_elements(v_try) z) then v_differ := true; end if;
      end loop;
    end if;
    if v_differ then
      v_got := jsonb_build_array((v_got->0) || '{"test_code": null, "overall": null, "components": null, "quote": null, "reason": "COMPANION_PAGES_DIFFER"}'::jsonb); end if;
    return query select z.course_id, z.provider_id, z.evidence_id, z.job_id, z.url, z.test_code, z.overall, z.components, z.quote, z.sha256, z.reason, z.detail
                   from jsonb_array_elements(coalesce(v_got, v_own)) with ordinality y(value, n)
                  cross join lateral jsonb_to_record(y.value) z(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text, detail jsonb) order by y.n;
  end loop;
end $function$;

create or replace function security.admit_now_replace_guard_v2(p_live_evidence uuid, p_new_evidence uuid, p_course uuid)
returns text
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2350, s2351: why a live value does not give way to one read from the course's own page; null when it does
declare
  v_why text := security.admit_now_replace_guard_v1(p_live_evidence, p_new_evidence); v_provider uuid; o record; n record; v_ident jsonb;
begin
  if v_why is distinct from 'LIVE_FROM_ANOTHER_DOCUMENT' then return v_why; end if;
  select c.provider_id into v_provider from catalogue.courses c where c.id = p_course;
  select e.source_url, e.captured_at into o from pipeline.evidence_artifacts e where e.id = p_live_evidence;
  select e.source_url, e.captured_at into n from pipeline.evidence_artifacts e where e.id = p_new_evidence;
  if v_provider is null then return v_why; end if;
  if security.d74_same_course_page_v2(v_provider, o.source_url, n.source_url) is not true
     -- s2351: a companion page of the course, named by the university's own rule and proved by its heading and code
     and not (exists (select 1 from security.entry_companion_copies_v1(v_provider, p_course) k where k = p_new_evidence) and security.entry_companion_basis_v1(v_provider, p_course, p_new_evidence) is not null) then
    if not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = p_course and g.status = 'bound' and g.evidence_id = p_new_evidence)
       or exists (select 1 from pipeline.coverage_course_pages g where g.course_id <> p_course and g.status = 'bound' and g.evidence_id = p_new_evidence) then return v_why; end if;
    select jsonb_build_object('n', count(*), 'code', coalesce(bool_and(i.course_id = p_course and i.step in (1, 2)), false)) into v_ident from security.course_identity_v2(v_provider, p_new_evidence) i;  -- fixed: identity steps 1 (register code) and 2 (own code)
    if (v_ident->>'n')::integer <> 1 or not (v_ident->>'code')::boolean then return 'OWN_PAGE_NOT_PROVED_BY_CODE'; end if;
  end if;
  -- s2351: asked of every new page; the same course page under last year's address is a past edition too
  if (select max(m[1]::integer) from regexp_matches(split_part(n.source_url, '?', 1), '(?<![0-9])(20[0-9]{2})(?![0-9])', 'g') m) < security.d74_reporting_year_v1() - 1 then return 'OWN_PAGE_OF_A_PAST_EDITION'; end if;  -- fixed: a year is four digits
  if o.captured_at < n.captured_at then return null; end if;
  return 'LIVE_FROM_NEWER_COPY';
end $function$;

revoke all on function security.english_companion_course_v1(uuid, uuid), security.english_page_ielts_v1(uuid, uuid, integer, boolean), security.english_page_tests_v1(uuid, uuid, integer, boolean),
  security.admit_now_english_page_proofs_v1(uuid[], uuid) from public, anon, authenticated, service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note)
values ('function', 'security.admit_now_english_page_proofs_v1', 'L4 admit', 'Admission', 'The English proof of a course on its bound page or on one proved companion page', 'active', '{}'::text[], 's2351', 'COORD-S1 release 597'),
       ('function', 'security.english_companion_course_v1', 'L4 admit', 'Admission', 'The course of the companion page an English proof is asking about', 'active', '{}'::text[], 's2351', 'COORD-S1 release 597')
on conflict do nothing;

do $post$
declare f text;
begin
  foreach f in array string_to_array('security.english_companion_course_v1(uuid,uuid) security.english_page_ielts_v1(uuid,uuid,integer,boolean) security.english_page_tests_v1(uuid,uuid,integer,boolean) security.admit_now_english_page_proofs_v1(uuid[],uuid) security.admit_now_english_proofs_v1(uuid[]) security.admit_now_replace_guard_v2(uuid,uuid,uuid) security.d74_course_pages_v1(uuid,uuid) security.d74_candidate_pages_v1(uuid,uuid,text,integer)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2351 read-back: % is open', f; end if;
  end loop;
  if pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure) not like '%english_companion_course_v1(p_provider,e.id)%' or pg_get_functiondef('security.d74_candidate_pages_v1(uuid,uuid,text,integer)'::regprocedure) not like '%english_companion_course_v1(p_provider, e.id)%'
     or pg_get_functiondef('security.admit_now_english_page_proofs_v1(uuid[],uuid)'::regprocedure) not like '%COMPANION_NOT_PROVED%' then raise exception 's2351 read-back: an edit is not live'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2351.cron') then raise exception 's2351 read-back: the active jobs changed'; end if;
end $post$;
