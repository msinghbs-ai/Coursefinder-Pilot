-- CF-247 s2347 EnglishReplace-SameCoursePage (approved by name: COORD-S1 releases 591 sections 2 and 5 and 593 section 1, 31 Dec 2026, under the Platform Admin's delegation of 26 December for general
-- engine fixes). Database only. Generic engine: no university, country, course, address, score or word is written here.
--   The fault: security.admit_now_english_replace_v1 (s2321) replaces a live English score only when the new copy has the very address of the old one. The same course page under this year's address, its
--   international view, or a score once taken from the university's general English page is therefore "another document", and the wrong score stays (LIVE_FROM_ANOTHER_DOCUMENT).
--   The change: security.admit_now_replace_guard_v2(live copy, new copy, course). It asks the guard of s2321 first; every other answer of it stands. Only LIVE_FROM_ANOTHER_DOCUMENT is looked at again:
--     (1) the platform's own check says that both are the same course page, or the new one its declared international view (security.d74_same_course_page_v2); or
--     (2) the new copy is the course's own bound page of record, bound to no other course, and proves this course by its register code or the university's own code (security.course_identity_v2,
--         steps 1 and 2). A page proved by its title alone: OWN_PAGE_NOT_PROVED_BY_CODE. A page whose address names an edition more than a year before the reporting year: OWN_PAGE_OF_A_PAST_EDITION
--         (an old handbook page captured lately must not replace a current general rule).
--     Anything else stays LIVE_FROM_ANOTHER_DOCUMENT, so a page of another course is refused as before, and a live copy that is not older than the new one stays LIVE_FROM_NEWER_COPY.
--   Everything around it is as before: the proof of the new score, the whole-course rule, the lock, the person's value, the two receipts, both feeds read back, and the way back by receipt.
--   security.admit_now_entry_replace_v1 keeps the old guard: entry wording was not named.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row, screen or access. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: in place, security.admit_now_english_replace_v1(uuid[],text,boolean), one call
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2347-english-replace-same-course-page-contract.spec.mjs; rolled-back database test supabase/tests/s2347_english_replace_same_course_page.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

create function security.admit_now_replace_guard_v2(p_live_evidence uuid, p_new_evidence uuid, p_course uuid)
returns text
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2347: why a live value does not give way to one read from the course's own page; null when it does
declare
  v_why text := security.admit_now_replace_guard_v1(p_live_evidence, p_new_evidence); v_provider uuid; o record; n record; v_ident jsonb;
begin
  if v_why is distinct from 'LIVE_FROM_ANOTHER_DOCUMENT' then return v_why; end if;
  select c.provider_id into v_provider from catalogue.courses c where c.id = p_course;
  select e.source_url, e.captured_at into o from pipeline.evidence_artifacts e where e.id = p_live_evidence;
  select e.source_url, e.captured_at into n from pipeline.evidence_artifacts e where e.id = p_new_evidence;
  if v_provider is null then return v_why; end if;
  if security.d74_same_course_page_v2(v_provider, o.source_url, n.source_url) is not true then
    if not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = p_course and g.status = 'bound' and g.evidence_id = p_new_evidence)
       or exists (select 1 from pipeline.coverage_course_pages g where g.course_id <> p_course and g.status = 'bound' and g.evidence_id = p_new_evidence) then return v_why; end if;
    select jsonb_build_object('n', count(*), 'code', coalesce(bool_and(i.course_id = p_course and i.step in (1, 2)), false)) into v_ident from security.course_identity_v2(v_provider, p_new_evidence) i;  -- fixed: identity steps 1 (register code) and 2 (own code)
    if (v_ident->>'n')::integer <> 1 or not (v_ident->>'code')::boolean then return 'OWN_PAGE_NOT_PROVED_BY_CODE'; end if;
    if (select max(m[1]::integer) from regexp_matches(split_part(n.source_url, '?', 1), '(?<![0-9])(20[0-9]{2})(?![0-9])', 'g') m) < security.d74_reporting_year_v1() - 1 then return 'OWN_PAGE_OF_A_PAST_EDITION'; end if;  -- fixed: a year is four digits
  end if;
  if o.captured_at < n.captured_at then return null; end if;
  return 'LIVE_FROM_NEWER_COPY';
end $function$;
comment on function security.admit_now_replace_guard_v2(uuid, uuid, uuid) is 'CF-247 s2347: the guard of s2321, and the same course page under another address or the course''s own bound page of record proved by code; null when the live value gives way. Service only.';
revoke all on function security.admit_now_replace_guard_v2(uuid, uuid, uuid) from public, anon, authenticated, service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note)
values ('function', 'security.admit_now_replace_guard_v2', 'L4 admit', 'Admission', 'Whether a live English score gives way to the one on the course''s own page', 'active', '{}'::text[], 's2347', 'COORD-S1 releases 591 and 593')
on conflict do nothing;

do $edit$
declare v_fn constant regprocedure := 'security.admit_now_english_replace_v1(uuid[],text,boolean)'::regprocedure; d text := pg_get_functiondef(v_fn);
        a constant text := $a$security.admit_now_replace_guard_v1((z.value #>> '{live,evidence_id}')::uuid, (z.value #>> '{new,evidence_id}')::uuid)$a$;
        b constant text := $b$security.admit_now_replace_guard_v2((z.value #>> '{live,evidence_id}')::uuid, (z.value #>> '{new,evidence_id}')::uuid, v_course)$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2347 pre-flight: the call to change is not found exactly once'; end if;
  execute replace(d, a, b);
end $edit$;

do $post$
begin
  if pg_get_functiondef('security.admit_now_english_replace_v1(uuid[],text,boolean)'::regprocedure) not like '%admit_now_replace_guard_v2(%' then raise exception 's2347 read-back: the route does not ask the new guard'; end if;
  if has_function_privilege('anon', 'security.admit_now_replace_guard_v2(uuid,uuid,uuid)', 'execute') or has_function_privilege('authenticated', 'security.admit_now_replace_guard_v2(uuid,uuid,uuid)', 'execute')
     or has_function_privilege('anon', 'security.admit_now_english_replace_v1(uuid[],text,boolean)', 'execute') or has_function_privilege('authenticated', 'security.admit_now_english_replace_v1(uuid[],text,boolean)', 'execute') then
    raise exception 's2347 read-back: a function is open'; end if;
end $post$;
