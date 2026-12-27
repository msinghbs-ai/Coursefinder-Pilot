-- CF-247 s2224 Identity-EveryCountry (COORD-S1 releases 337, 338 §2, 339 §4, 340 §3, 341 §1; engine name approved by COORD-S1 under item 2 of the
-- Platform Admin's 26 Dec list, recorded in V743-DECISION-AUTHORITY.md 28 Dec 2026 08:52; architecture README "Course identity in every country",
-- Platform Admin 28 Dec 2026 06:09 and 06:48). DRAFT: does not merge before step 1 of the cutover is live (#2579).
-- Stage 1 of the pull request: one identity function for every country, and every caller of stored_copy_identity_v1 moved to it.
--   * security.course_identity_v2(provider, evidence) -> (course_id, basis, step, scheme): identity steps 1 to 3 on a stored copy. It differs
--     from stored_copy_identity_v1 in exactly five ways (S1-Build 08:31 scoping, release 341 §1):
--     (1) step 1 reads the provider country's active course_registration schemes from ref.registration_schemes (CRICOS join gone);
--     (2) a register code shared by several active courses goes on to steps 2 and 3, among those courses only;
--     (3) a page that states the course has no register code (new rule key all.register_code_absent_patterns, no value) stops step 3 (A14);
--     (4) step 2 takes only identifiers of a printed, non-register scheme of ref.course_code_schemes, printed on the page or in its address
--         (catalogue.courses.course_code of no named scheme is no longer read);
--     (5) titles compare by security.course_identity_title_key_v1 ("&" and "and" ignored) and the breadcrumb's last item is read.
--     Basis names are the scheme's own code ("<scheme>_code", so Australia's stays cricos_code), own_code and exact_title; step says which.
--   * Callers (12 live functions name stored_copy_identity_v1, read 28 Dec 2026 09:2x AEDT): 11 move to v2 here, unchanged otherwise except
--     security.d74_deadline_companion_bound_v1, whose printed-code-only test reads step = 1 instead of basis = 'cricos_code'.
--     security.course_page_rebind_v2 names v1 only in its comments and calls security.course_page_bind_copy_v1, which moves: not redefined.
--   * Stage 2 (next commit of this pull request): the remaining CRICOS and 'AU' joins inside callers (d74_candidate_pages_v1,
--     d74_candidate_rows_pages_v1, d74_container_rows_pages_v1, intake_fill_gate_v2, course_page_bind_copy_v1, course_page_rebind_v1) and
--     security.reader_job_admit_fees_v1, so no route keeps a CRICOS-only join (RULE 0 §7).
--   * stored_copy_identity_v1 is marked retiring (replaced_by v2); it is not dropped (paste file after hygiene.retire_after_days).
-- Live definitions replaced or read (the migration stops if any differs):
--   security.stored_copy_identity_v1(uuid,uuid)  definition md5 a233d9175f70873026846bd378ab384c
--   security.case_evidence_in_scope_v1(uuid,text,uuid)  definition md5 52fbc657ec9125c4caefbbe09646a3ad
--   security.course_page_bind_copy_v1(uuid,uuid,text,text)  definition md5 e2627100b093d81fff7e64a6054e9dc3
--   security.course_page_rebind_v1(uuid,text,text,text)  definition md5 d6a411435394069449d21bba9c4f079e
--   security.course_page_rebind_v2(uuid,text,text,text)  definition md5 4302b280d2827c7ce7c6b85b0f0250ec
--   security.d74_candidate_pages_v1(uuid,uuid,text,integer)  definition md5 5a1a7c371ab8c660073f98353b257d51
--   security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)  definition md5 69536d9e59ae147b5af7cd178fd8eebb
--   security.d74_container_rows_pages_v1(uuid,uuid,text,integer)  definition md5 5e0ebbb649fb8bdccbf3d7dd82418512
--   security.d74_deadline_companion_bound_v1(uuid,uuid,text,uuid)  definition md5 0c0af36bf1d805f0594c91fbcab93b27
--   security.d74_fee_companion_bound_v1(uuid,uuid,text,uuid)  definition md5 f70faf704786e00e8a00c07540477885
--   security.d74_intake_proofs_v1(uuid,uuid,integer)  definition md5 9025bf9d6c6f5c940f4936081c1a34fb
--   security.d74_intake_title_identity_v1(uuid,uuid,text,text)  definition md5 e9cd01e46ff39610abc0a68d0a0cf760
--   security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)  definition md5 603b0e66b6fd9c9c74a4201a96a4c90e
-- No catalogue value: no country, register, university, code, word or title is written here. The rule key is registered with no value.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No row of catalogue data written. No job, schedule, table or setting.
-- No temporary objects. Spend: none.
-- Replaces: security.stored_copy_identity_v1(uuid,uuid) in its 11 callers (in place); the basis test of security.d74_deadline_companion_bound_v1
-- Retires: security.stored_copy_identity_v1(uuid,uuid) (marked retiring; drop by paste file after the retention window)
-- Guards: tests/uat/cf-247-s2224-identity-every-country-contract.spec.mjs; rolled-back database test supabase/tests/s2224_identity_every_country.sql
set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.stored_copy_identity_v1(uuid,uuid)'::regprocedure)) <> 'a233d9175f70873026846bd378ab384c' then
    raise exception 's2224 pre-flight: security.stored_copy_identity_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure)) <> '52fbc657ec9125c4caefbbe09646a3ad' then raise exception 's2224 pre-flight: security.case_evidence_in_scope_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure)) <> 'e2627100b093d81fff7e64a6054e9dc3' then raise exception 's2224 pre-flight: security.course_page_bind_copy_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)) <> 'd6a411435394069449d21bba9c4f079e' then raise exception 's2224 pre-flight: security.course_page_rebind_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure)) <> '4302b280d2827c7ce7c6b85b0f0250ec' then raise exception 's2224 pre-flight: security.course_page_rebind_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_candidate_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '5a1a7c371ab8c660073f98353b257d51' then raise exception 's2224 pre-flight: security.d74_candidate_pages_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '69536d9e59ae147b5af7cd178fd8eebb' then raise exception 's2224 pre-flight: security.d74_candidate_rows_pages_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_container_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '5e0ebbb649fb8bdccbf3d7dd82418512' then raise exception 's2224 pre-flight: security.d74_container_rows_pages_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_deadline_companion_bound_v1(uuid,uuid,text,uuid)'::regprocedure)) <> '0c0af36bf1d805f0594c91fbcab93b27' then raise exception 's2224 pre-flight: security.d74_deadline_companion_bound_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_fee_companion_bound_v1(uuid,uuid,text,uuid)'::regprocedure)) <> 'f70faf704786e00e8a00c07540477885' then raise exception 's2224 pre-flight: security.d74_fee_companion_bound_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> '9025bf9d6c6f5c940f4936081c1a34fb' then raise exception 's2224 pre-flight: security.d74_intake_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_title_identity_v1(uuid,uuid,text,text)'::regprocedure)) <> 'e9cd01e46ff39610abc0a68d0a0cf760' then raise exception 's2224 pre-flight: security.d74_intake_title_identity_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure)) <> '603b0e66b6fd9c9c74a4201a96a4c90e' then raise exception 's2224 pre-flight: security.intake_fill_gate_v2 differs from the definition read'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'register_code_absent_patterns', 'Course identity: page states the course has no register code',
        'Regular expressions (case ignored) over the stored page text for wording that states the course has no code on its country''s register (for example a code column that says the course has none). A page that matches is a contradiction for course identity: the exact-name step does not match it (A14). A code that is simply not printed is not a contradiction. Set per university or per country; no value means no page is read this way.',
        'regex_list', null, 0, 'patterns', 'security.course_identity_v2 (s2224)', true, 53, 'CF-247 s2224 Identity-EveryCountry (COORD-S1 releases 339, 341)')
on conflict do nothing;

create or replace function security.course_identity_title_key_v1(p_title text)
returns text language sql immutable set search_path to ''
as $function$
  -- CF-247 s2224 (Identity-EveryCountry, step 3): the comparison form of a title. Capitals, punctuation, "&" and the word "and" are ignored
  -- (Platform Admin 28 Dec 2026 06:09). Letters and digits of every script are kept.
  select lower(regexp_replace(regexp_replace(lower(coalesce(p_title, '')), '&|\mand\M', ' ', 'g'), '[^[:alnum:]]', '', 'g'))
$function$;

comment on function security.course_identity_title_key_v1(text) is
  'CF-247 s2224 Identity-EveryCountry: the comparison form of a course title or page title for identity step 3 (capitals, punctuation, "&" and "and" ignored).';

create or replace function security.course_identity_v2(p_provider uuid, p_evidence uuid)
returns table(course_id uuid, basis text, step integer, scheme text)
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2224 Identity-EveryCountry (COORD-S1 releases 337, 338 §2, 339 §4, 340 §3, 341 §1; architecture "Course identity in every country").
-- One stored copy (signed, fenced fields_v1 and page_text_v1 reads of the copy's own bytes, as stored_copy_identity_v1) and one university: the
-- one active course the copy proves, by the first step that proves one. Nothing about a country, a register, a university or a course is
-- written here: the register schemes are the provider country's active course_registration rows of ref.registration_schemes, the own-code
-- schemes the printed rows of ref.course_code_schemes, and the "no register code" wording the reader rule all.register_code_absent_patterns.
--   1 register code: a printed code of the country's scheme names one active course here (basis <scheme>_code). A code shared by several
--     courses proves nothing alone: steps 2 and 3 are tried among those courses only. A printed code on no active course here, or codes
--     naming different courses, is a contradiction: nothing is returned.
--   2 own code: the university's own code (a printed, non-register scheme) on the page or in its address names one course (basis own_code).
--   3 exact name: the title, the title before " | ", a level-1 heading or the breadcrumb's last item equals one course's name, compared by
--     security.course_identity_title_key_v1, unique at the university (basis exact_title). A page that states the course has no register
--     code (all.register_code_absent_patterns) stops this step (A14).
--   4 (several attributes) is never decided here: it is a COORD-S1 decision.
declare
  e record; v_f jsonb; v_t jsonb; v_country text; v_schemes text[]; v_codes text[]; v_text text; v_ids uuid[]; v_pool uuid[];
  v_tokens text[]; v_titles text[]; v_absent boolean := false; v_scheme text;
begin
  select x.id, x.content_hash, x.entity_id, x.metadata, x.source_url into e from pipeline.evidence_artifacts x
   where x.id = p_evidence and x.storage_path is not null and x.content_hash is not null;
  if e.id is null or pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider then return; end if;
  if e.entity_id is not null and e.entity_id <> p_provider
     and not exists (select 1 from catalogue.courses c where c.id = e.entity_id and c.provider_id = p_provider) then return; end if;
  select r.output into v_f from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  select r.output into v_t from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  if v_f is null and v_t is null then return; end if;
  v_text := coalesce(v_t->>'text', '');

  -- step 1: the provider country's register schemes, from configuration
  select c.iso_alpha2 into v_country from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider;
  v_schemes := array(select distinct lower(s.scheme) from ref.registration_schemes s
                      where s.kind = 'course_registration' and s.status = 'active' and s.country_code = v_country);
  -- printed register codes: the read's codes of those schemes (fields_v1 keys "<scheme>_codes" and "<scheme>", page_text_v1 codes of that kind)
  v_codes := array(select distinct upper(btrim(k)) from (
      select jsonb_array_elements_text(case when jsonb_typeof(v_f->(s || '_codes')) = 'array' then v_f->(s || '_codes') else '[]'::jsonb end) k from unnest(v_schemes) s
      union all select v_f->>s from unnest(v_schemes) s
      union all select x->>'code' from jsonb_array_elements(case when jsonb_typeof(v_t->'codes') = 'array' then v_t->'codes' else '[]'::jsonb end) x
       where lower(x->>'kind') = any (v_schemes)) z where nullif(btrim(k), '') is not null);
  v_ids := array(select distinct c.id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
                  where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                    and upper(btrim(cr.registration_code)) = any (v_codes));
  if cardinality(v_ids) = 1 then
    select lower(cr.scheme) into v_scheme from catalogue.course_registrations cr
     where cr.course_id = v_ids[1] and lower(cr.scheme) = any (v_schemes) and cr.status = 'active' and upper(btrim(cr.registration_code)) = any (v_codes)
     order by 1 limit 1;
    return query select v_ids[1], v_scheme || '_code', 1, v_scheme; return;
  end if;
  if cardinality(v_ids) > 1 then
    -- shared only when every printed code is registered to every one of these courses; otherwise the codes name different courses
    if exists (select 1 from unnest(v_codes) k
                where (select count(distinct cr.course_id) from catalogue.course_registrations cr
                        where cr.course_id = any (v_ids) and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                          and upper(btrim(cr.registration_code)) = k) <> cardinality(v_ids)) then return; end if;
    v_pool := v_ids;
  elsif cardinality(v_codes) > 0 then
    return;  -- s1994: codes printed, none an active course here
  end if;

  -- step 2: the university's own code, printed on the page or in its address (4 or more letters, digits or hyphens: a fixed token floor)
  v_tokens := array(select distinct t from (
      select regexp_split_to_table(upper(v_text), '[^A-Z0-9-]+') t
      union all select regexp_split_to_table(upper(coalesce(e.source_url, '')), '[^A-Z0-9-]+')
      union all select regexp_split_to_table(upper(coalesce(e.source_url, '')), '[^A-Z0-9]+')) z where length(t) >= 4);
  if cardinality(v_tokens) > 0 then
    v_ids := array(select distinct c.id from catalogue.course_identifiers ci join catalogue.courses c on c.id = ci.course_id
                    where ci.provider_id = p_provider and c.provider_id = p_provider and c.lifecycle_status = 'active'
                      and ci.scheme in (select cs.scheme from ref.course_code_schemes cs where cs.printed)
                      and not exists (select 1 from ref.registration_schemes rs where rs.kind = 'course_registration' and lower(rs.scheme) = lower(ci.scheme))
                      and length(btrim(ci.identifier)) >= 4 and btrim(ci.identifier) ~ '^[A-Za-z0-9-]+$'
                      and upper(btrim(ci.identifier)) = any (v_tokens)
                      and (v_pool is null or c.id = any (v_pool)));
    if cardinality(v_ids) = 1 then
      select ci.scheme into v_scheme from catalogue.course_identifiers ci
       where ci.course_id = v_ids[1] and ci.provider_id = p_provider and upper(btrim(ci.identifier)) = any (v_tokens)
         and ci.scheme in (select cs.scheme from ref.course_code_schemes cs where cs.printed) order by 1 limit 1;
      return query select v_ids[1], 'own_code'::text, 2, v_scheme; return;
    end if;
    if cardinality(v_ids) > 1 then return; end if;
  end if;

  -- A14: a page that states the course has no register code stops step 3
  select exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'register_code_absent_patterns', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'all', 'register_code_absent_patterns', '[]'::jsonb) else '[]'::jsonb end) pat
                  where nullif(btrim(pat), '') is not null and v_text ~* pat) into v_absent;
  if v_absent then return; end if;

  -- step 3: exact name, unique at the university
  v_titles := array(select distinct security.course_identity_title_key_v1(t) from (
      select v_t->>'title' t union all select split_part(v_t->>'title', ' | ', 1)
      union all select x->>'text' from jsonb_array_elements(case when jsonb_typeof(v_t->'headings') = 'array' then v_t->'headings' else '[]'::jsonb end) x
       where coalesce((x->>'level')::int, 1) = 1
      union all select jsonb_path_query_first(b, 'lax $.itemListElement[last].name') #>> '{}'
        from jsonb_path_query(coalesce(v_t->'json_ld', 'null'::jsonb), 'lax $.** ? (@."@type" == "BreadcrumbList")') b) z
    where length(security.course_identity_title_key_v1(t)) >= 6);
  if cardinality(v_titles) = 0 then return; end if;
  v_ids := array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'
                    and security.course_identity_title_key_v1(c.canonical_title) = any (v_titles)
                    and (v_pool is null or c.id = any (v_pool)));
  if cardinality(v_ids) = 1 then return query select v_ids[1], 'exact_title'::text, 3, null::text; end if;
end $function$;

comment on function security.course_identity_v2(uuid, uuid) is
  'CF-247 s2224 Identity-EveryCountry: identity steps 1 to 3 of a stored copy in every country (register code of the provider country''s scheme, own code, exact name); replaces security.stored_copy_identity_v1.';

-- caller moved to v2: security.case_evidence_in_scope_v1
CREATE OR REPLACE FUNCTION security.case_evidence_in_scope_v1(p_provider uuid, p_field text, p_evidence uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2104 (release 93 §1): a qualification case's evidence is in scope when it is a page the read path uses for one course of this
-- university and this field: the university's own page, bound to one of its courses, or tied to exactly one of its active courses by the stored
-- copy's identity (GOLD2 order) or, with no identity, by its address. Another field's companion page alone is not this field's page.
-- CF-247 s2106 (QA-9): a binding counts only for an active course; the stored copy's identity must agree with it, and with no identity the page
-- must be bound to exactly one active course.
-- CF-247 s2110 (release 94 §4(a)): for entry, the university's registered entry source (its exact stored copy, read) is in scope unbound.
-- CF-247 s2114 (releases 96 §2 and 97 §3(a), §6): strict. Raw bindings of this copy are counted first, whatever the course's state, and take
-- precedence: the copy must be bound to exactly one course, that course active and of this university, and any stored identity must name it
-- (an inactive sole binding, two bindings, or an identity that disagrees all refuse, with no fall-through). With no raw binding: the registered
-- entry source (entry only); else a stored identity naming exactly one active course, with no binding of the same address (fragment ignored,
-- so the refusal is the wider one) to another course; else, with no identity, the exact address bound to exactly one course, that course active,
-- or with no such binding one active official link to the same course page.
declare v_url text; v_ident uuid[]; v_tied uuid[]; v_bound uuid[]; v_raw uuid[];  -- CF-247 s2114: v_raw
begin
  select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = p_evidence;
  if v_url is null or security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return false; end if;
  -- another field's configured companion page, and not this field's
  if exists (select 1 from (select distinct s.module from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module <> p_field) f
              cross join lateral jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
              where v_url ~ cp)
     and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                      where v_url ~ cp) then
    return false;
  end if;
  -- GOLD2 order: the stored copy's identity (CRICOS, own code, exact title) must name at most one active course of this university
  v_ident := array(select distinct s.course_id from security.course_identity_v2(p_provider, p_evidence) s
                     join catalogue.courses co on co.id = s.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active');
  if cardinality(v_ident) > 1 then return false; end if;
  -- CF-247 s2114 (96 §2, 97 §6): raw bindings first; any binding takes precedence
  v_raw := array(select distinct g.course_id from pipeline.coverage_course_pages g where g.evidence_id = p_evidence and g.status = 'bound');
  if cardinality(v_raw) > 0 then
    if cardinality(v_raw) <> 1 then return false; end if;
    if not exists (select 1 from catalogue.courses co where co.id = v_raw[1] and co.provider_id = p_provider and co.lifecycle_status = 'active') then return false; end if;
    return cardinality(v_ident) = 0 or v_ident[1] = v_raw[1];
  end if;
  -- no raw binding: for entry, the university's registered entry source (genuinely unbound evidence only)
  if p_field = 'entry' and exists (select 1 from pipeline.entry_matrix_sources s where s.provider_id = p_provider and s.evidence_id = p_evidence and s.status = 'read') then
    return true;
  end if;
  -- GOLD2 path: the identity names exactly one active course, and the same address (fragment ignored) is bound to no other course
  if cardinality(v_ident) = 1 then
    return not exists (select 1 from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                        where g.status = 'bound' and g.course_id <> v_ident[1] and split_part(e2.source_url, '#', 1) = split_part(v_url, '#', 1));
  end if;
  -- no identity: the exact address bound to exactly one course, and that course active; with no such binding, one active official link
  v_tied := array(select distinct g.course_id from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                   where g.status = 'bound' and e2.source_url = v_url);
  if cardinality(v_tied) > 0 then
    return cardinality(v_tied) = 1
           and exists (select 1 from catalogue.courses co where co.id = v_tied[1] and co.provider_id = p_provider and co.lifecycle_status = 'active');
  end if;
  v_tied := array(select distinct l.course_id from catalogue.course_links l
                    join catalogue.courses co on co.id = l.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'
                   where l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, v_url));
  return cardinality(v_tied) = 1;
end $function$;

-- caller moved to v2: security.course_page_bind_copy_v1
CREATE OR REPLACE FUNCTION security.course_page_bind_copy_v1(p_course uuid, p_evidence uuid, p_reason text, p_lane text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2122 (release 107 P0-b, Engine-EvidenceRefresh): bind a course to one verified stored copy of the address it is already bound to.
-- s2124 (release 114 §2, release 113 addendum §3): the view a switched-on module declares, whether a marker, a query or none; an earlier version
-- with the same field block and page view counts.
-- s2128 (release 115 §2, release 116 item 2): none only with a marker; JSON true from the read on every path; none reads under the switched-on
-- version's own digest only.
declare c catalogue.courses; g pipeline.coverage_course_pages; e pipeline.evidence_artifacts; o jsonb; v_job uuid; v_build text; v_at timestamptz;
        v_code text; v_basis text; v_chk jsonb; v_mod text; v_pv jsonb; v_ver int; v_bld text; v_why text; v_detail jsonb := '{}'::jsonb;
        v_event bigint; v_mfst boolean; v_kind text; v_q text; v_qurl text; v_addr text := 'same'; v_mp jsonb;
        v_act_dig text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null or nullif(btrim(p_lane), '') is null then
    raise exception 'INVALID_INPUT: a reason and the lane are required' using errcode = '22023';
  end if;
  loop  -- one pass; each check leaves with its reason
    select * into c from catalogue.courses where id = p_course;
    if c.id is null then v_why := 'unknown_course'; exit; end if;
    select * into g from pipeline.coverage_course_pages where course_id = p_course for update;
    -- CF-247 s2143 (release 116 §5(b)): a mismatch row (an older copy did not prove the course) is recovered by the same checks as a bound one
    if g.course_id is null or g.status not in ('bound', 'mismatch') or nullif(btrim(g.url), '') is null then v_why := 'not_bound'; exit; end if;
    if g.evidence_id is not distinct from p_evidence then v_why := 'already_bound'; exit; end if;
    -- locks, blocks and Layer 4 are respected, never changed
    if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('official_url', 'course_url', 'all')) then
      v_why := 'locked'; exit; end if;
    if exists (select 1 from pipeline.course_page_blocks b where b.course_id = c.id and b.url = g.url) then v_why := 'blocked'; exit; end if;
    if exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c.id and i.status = 'pending'
                  and i.field_code in ('official_course_link', 'official_course_url', 'course_link')) then
      v_why := 'layer4_pending'; exit; end if;
    select * into e from pipeline.evidence_artifacts where id = p_evidence;
    if e.id is null or e.storage_path is null or e.content_hash is null then v_why := 'no_stored_copy'; exit; end if;
    -- the switched-on module's declared view (s2124: a marker-proved view first, then a declared query, then none; not_found is no view;
    -- s2128: none only with a non-blank marker, release 115 §2)
    select s.module, s.active_version, v.mapping -> 'page_view',
           security.page_view_kind_v1(v.mapping -> 'page_view')  -- CF-247 s2130: by type first; a marker or query only as a non-blank string
      into v_mod, v_ver, v_pv, v_kind
      from pipeline.mapping_module_state s
      join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
     where s.provider_id = c.provider_id and s.active_version is not null and s.module in ('intakes', 'fees', 'english')
       and jsonb_typeof(v.mapping -> 'page_view') = 'object'
       and security.page_view_kind_v1(v.mapping -> 'page_view') is not null
     order by array_position(array['marker', 'query', 'none'], security.page_view_kind_v1(v.mapping -> 'page_view')),
              array_position(array['intakes', 'fees', 'english'], s.module)
     limit 1;
    if v_pv is null then v_why := 'no_declared_view'; exit; end if;
    -- the copy: the bound address, or (a declared query) the bound address plus exactly that query; open, owned by the course or its university,
    -- stored (QA HOLD 15:31: ownership by IS TRUE, never a NULL that slips past; an explicit university entity counts, as in s1988)
    if v_kind = 'query' then
      v_q := btrim(v_pv ->> 'query');
      v_qurl := g.url || case when position('?' in g.url) > 0 then '&' else '?' end || v_q;
    end if;
    if e.source_url is not distinct from g.url then v_addr := 'same';
    elsif v_qurl is not null and e.source_url = v_qurl then v_addr := 'declared_query';
    else v_why := 'other_address'; v_detail := jsonb_build_object('copy_url', e.source_url, 'bound_url', g.url, 'declared_query', v_q); exit; end if;
    if e.valid_to is not null and e.valid_to <= now() then v_why := 'closed_copy'; v_detail := jsonb_build_object('valid_to', e.valid_to); exit; end if;
    if (e.entity_id = c.id or e.entity_id = c.provider_id
        or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = c.provider_id)) is not true then
      v_why := 'other_owner'; exit; end if;
    -- the newest signed (fenced) fields_v1 read of these bytes, over every reader version of the bytes (s1574), is selected first; it must then be
    -- on the intended reader build, and its job must have sent a stored version of the university with that version's own digest, which is the
    -- switched-on version or carries the same field block of the module and the same page view (s2121's equivalence; s2124). An older matching
    -- read never stands in for it (QA HOLD 16:22). For none the job must have sent the switched-on version itself (s2128, QA HOLD 3 on #2462)
    v_bld := security.reader_build_intended_v1() ->> 'build';
    select r.output, r.job_id, r.reader_build, r.recorded_at,
           (select a from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
             where a ->> 'provider_id' = c.provider_id::text limit 1)
      into o, v_job, v_build, v_at, v_mp
      from pipeline.reader_job_results r
      left join pipeline.reader_job_manifests m on m.job_id = r.job_id
     where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
       and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route
                     and i.result_reader_version = r.reader_version and i.fenced
                     and i.job_id = r.job_id)  -- QA HOLD 16:50: fenced by the job that stored this result, never by another job's reused item
     order by r.recorded_at desc limit 1;
    v_act_dig := case when security.workflow_requalify_block_v1(
                             (select v.mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = c.provider_id and v.version = v_ver), v_mod) is not null
                      then security.mapping_module_digest_v1(c.provider_id, v_ver, v_mod) end;
    select exists (select 1 from pipeline.uni_adapter_mapping_versions mv
                    where mv.provider_id = c.provider_id and pg_input_is_valid(v_mp ->> 'mapping_version', 'integer')
                      and mv.version = (v_mp ->> 'mapping_version')::int
                      and nullif(v_mp ->> 'mapping_sha256', '') is not null
                      and v_mp ->> 'mapping_sha256' = encode(sha256(convert_to(mv.mapping::text, 'UTF8')), 'hex')
                      and (mv.version = v_ver
                           -- CF-247 s2141 (release 122): or the read's version carries the switched-on version's own full digest (a qualify's saved copy)
                           or v_mp ->> 'mapping_sha256' = (select encode(sha256(convert_to(av.mapping::text, 'UTF8')), 'hex')
                                                             from pipeline.uni_adapter_mapping_versions av
                                                            where av.provider_id = c.provider_id and av.version = v_ver)
                           or (v_kind <> 'none' and v_act_dig is not null and security.workflow_requalify_block_v1(mv.mapping, v_mod) is not null
                               and security.mapping_module_digest_v1(c.provider_id, mv.version, v_mod) = v_act_dig
                               and mv.mapping -> 'page_view' is not distinct from v_pv)))
      into v_mfst;
    if o is null or v_build is distinct from v_bld or not coalesce(v_mfst, false) then
      v_why := 'no_read_under_declared_view';
      v_detail := jsonb_build_object('module', v_mod, 'version', v_ver, 'view', v_kind, 'build', v_bld, 'newest_read',
                                     jsonb_build_object('job', v_job, 'build', v_build, 'at', v_at, 'read_version', v_mp ->> 'mapping_version',
                                                        'declared_view_version', coalesce(v_mfst, false))); exit; end if;
    v_detail := jsonb_build_object('read', jsonb_build_object('job', v_job, 'build', v_build, 'at', v_at, 'read_version', v_mp ->> 'mapping_version'),
                                   'module', v_mod, 'version', v_ver, 'view', v_kind, 'address', v_addr);
    -- identity (GOLD2) on the copy
    v_code := upper(nullif(btrim(c.course_code), ''));
    if v_code is not null and security.cricos_code_ok_v1(c.provider_id, v_code)
       and ((jsonb_typeof(o -> 'cricos_codes') = 'array' and (o -> 'cricos_codes') ? v_code) or upper(coalesce(o ->> 'cricos', '')) = v_code) then
      v_basis := 'cricos_code';
    else
      select i.basis into v_basis from security.course_identity_v2(c.provider_id, e.id) i where i.course_id = c.id limit 1;
    end if;
    if v_basis is distinct from 'cricos_code'
       and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(o -> 'cricos_codes') = 'array' then o -> 'cricos_codes' else '[]'::jsonb end) x
                    where upper(x) is distinct from v_code) then
      v_why := 'other_code'; v_detail := v_detail || jsonb_build_object('printed', o -> 'cricos_codes'); exit; end if;
    -- CF-247 s2130 (QA HOLD #2466 22:21, release 115 §2): for a none view the newest signed read itself prints the course's own code; a
    -- stored-copy fallback (page text title or own code) never stands in for it
    -- CF-247 s2137 (QA HOLD #2474 01:24:33): refused unless the own-code proof on the read is explicitly true (both code keys absent is NULL)
    if v_kind = 'none'
       and (v_code is not null
                and ((jsonb_typeof(o -> 'cricos_codes') = 'array' and (o -> 'cricos_codes') ? v_code) or upper(coalesce(o ->> 'cricos', '')) = v_code)) is not true then
      v_why := 'identity_not_on_read'; v_detail := v_detail || jsonb_build_object('fallback_basis', v_basis); exit; end if;
    if v_basis is null then v_why := 'identity_unproven'; exit; end if;
    v_chk := security.course_page_check_v1(c.id, g.url, null, v_basis);
    if v_chk ->> 'verdict' is distinct from 'pass' then v_why := 'page_check'; v_detail := v_detail || jsonb_build_object('check', v_chk); exit; end if;
    -- the read found the international view (JSON boolean true), on every path (s2128: no audience-neutral exemption, QA HOLD 2 on #2462)
    if o -> 'international_view' is distinct from 'true'::jsonb then
      v_why := 'not_international_view'; v_detail := v_detail || jsonb_build_object('international_view', o -> 'international_view'); exit; end if;
    exit;
  end loop;

  if v_why is not null then
    insert into pipeline.admin_control_events (area, action, target, detail)
    values ('coverage', 'bind_copy_refused', 'course: ' || p_course,
            jsonb_build_object('course_id', p_course, 'evidence_id', p_evidence, 'refused', v_why, 'reason', p_reason, 'lane', p_lane) || v_detail)
    returning id into v_event;
    return jsonb_build_object('bound', false, 'refused', v_why, 'event', v_event, 'course_id', p_course, 'evidence_id', p_evidence) || v_detail;
  end if;

  update pipeline.coverage_course_pages set evidence_id = e.id, identity_basis = v_basis, read_status = 'read', read_at = now(), status = 'bound'
   where course_id = c.id;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('coverage', 'bind_copy', 'course: ' || c.id,
          jsonb_build_object('course_id', c.id, 'url', g.url, 'evidence_id', e.id, 'identity_basis', v_basis, 'check_rule', v_chk ->> 'rule', 'module', v_mod,
                             'old', jsonb_build_object('evidence_id', g.evidence_id, 'identity_basis', g.identity_basis, 'read_status', g.read_status, 'read_at', g.read_at,
                                                       'status', g.status),
                             'reason', p_reason, 'lane', p_lane) || v_detail)
  returning id into v_event;
  return jsonb_build_object('bound', true, 'event', v_event, 'course_id', c.id, 'url', g.url, 'evidence_id', e.id, 'old_evidence_id', g.evidence_id,
                            'identity_basis', v_basis, 'module', v_mod) || v_detail;
end $function$;

-- caller moved to v2: security.course_page_rebind_v1
CREATE OR REPLACE FUNCTION security.course_page_rebind_v1(p_course_id uuid, p_url text, p_basis text, p_reason text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_old text; v_pid uuid; v_code text; v_ev uuid; v_out jsonb; v_res text; v_id record;  -- s1988
        v_at timestamptz; v_any uuid;  -- s2164
begin
  -- CF-247 s2134 (release 120 §2): a NULL or blank address is never bound
  if p_url is null or p_url !~ '\S' then
    raise exception 'INVALID_INPUT: a course page address is required (none or a blank one was given)' using errcode = '22023';
  end if;
  select provider_id, upper(course_code) into v_pid, v_code from catalogue.courses where id = p_course_id;
  if v_pid is null then return 'unknown course'; end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p_course_id and l.field in ('official_url', 'course_url')) then return 'locked'; end if;
  if exists (select 1 from pipeline.course_page_blocks b where b.course_id = p_course_id and b.url = p_url) then return 'blocked'; end if;
  select url into v_old from pipeline.coverage_course_pages where course_id = p_course_id;
  -- s1597 (WP0.6): no page read waits on coverage-read (retired by D22); next_read_at stays empty
  insert into pipeline.coverage_course_pages(course_id, provider_id, url, basis, status, bound_at, next_read_at, read_attempts)
  values (p_course_id, v_pid, p_url, p_basis, 'bound', now(), null, 0)
  on conflict (course_id) do update set url = excluded.url, basis = excluded.basis, status = 'bound', bound_at = now(),
         score = null, runner_up = null, read_status = null, read_at = null, http_status = null, fetched_via = null,
         identity_basis = null, evidence_id = null, candidates = null, leased_until = null, read_attempts = 0, next_read_at = null;
  -- identity from stored evidence: a stored copy of this address with a container reading that prints the course's own CRICOS code (D29).
  -- CF-247 s2164 (release 144 (a)): the university's copies of the address are those filed under the course, under its university (on-demand
  -- captures) or unfiled with the university in their metadata; of those, the newest capture whose latest reading prints the own code is bound
  if security.cricos_code_ok_v1(v_pid, v_code) then  -- s1816: the CRICOS forms are a reader rule (seven digits too)
    select e.id, r.output, coalesce(e.captured_at, e.created_at) into v_ev, v_out, v_at
      from pipeline.evidence_artifacts e
      join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok'
                     order by x.recorded_at desc limit 1) r on true
     where e.source_url = p_url and e.storage_path is not null and e.valid_to is null /* CF-247 s2177: open copies only */
       and (e.entity_id = p_course_id or e.entity_id = v_pid or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)
       and (coalesce(r.output->'cricos_codes', '[]'::jsonb) ? v_code or upper(coalesce(r.output->>'cricos', '')) = v_code)
     order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
  end if;
  if v_ev is not null then
    update pipeline.coverage_course_pages set identity_basis = 'cricos_code', evidence_id = v_ev, read_status = 'read', read_at = now()
     where course_id = p_course_id;
    v_res := 'identity cricos_code from stored evidence (copy ' || v_ev || ', captured '
             || to_char(v_at at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI') || ' Melbourne)';
  elsif (select true from (select x.id from pipeline.evidence_artifacts x where x.source_url = p_url and x.storage_path is not null and x.valid_to is null /* CF-247 s2177: open copies only */
                                     order by x.created_at desc limit 5) z
                    cross join lateral security.course_identity_v2(v_pid, z.id) i where i.course_id = p_course_id limit 1) then
    -- s1988: the university's stored copy of this address proves this one course (signed reading, same bytes)
    select z.id, z.at, i.basis into v_id from (select x.id, x.created_at, coalesce(x.captured_at, x.created_at) at from pipeline.evidence_artifacts x
                                                where x.source_url = p_url and x.storage_path is not null and x.valid_to is null /* CF-247 s2177: open copies only */
                                                order by x.created_at desc limit 5) z
      cross join lateral security.course_identity_v2(v_pid, z.id) i where i.course_id = p_course_id order by z.created_at desc limit 1;
    update pipeline.coverage_course_pages set identity_basis = v_id.basis, evidence_id = v_id.id, read_status = 'read', read_at = now()
     where course_id = p_course_id;
    v_ev := v_id.id; v_at := v_id.at;
    v_res := 'identity ' || v_id.basis || ' from the university''s stored copy (copy ' || v_ev || ', captured '
             || to_char(v_at at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI') || ' Melbourne)';
  else
    -- the newest of the university's copies of the address with a container reading (none of them prints the own code)
    select e.id into v_any
      from pipeline.evidence_artifacts e
     where e.source_url = p_url and e.storage_path is not null and e.valid_to is null /* CF-247 s2177: open copies only */
       and (e.entity_id = p_course_id or e.entity_id = v_pid or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)
       and exists (select 1 from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok')
     order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
    if v_any is not null then
      v_ev := v_any;
      v_res := 'identity not proven: the stored copy (' || v_ev || ') does not print the course''s own code; identity left empty';
    else
      v_res := 'identity waits for a container read of a stored copy of this address';
    end if;
  end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('coverage', 'rebind', 'course: ' || p_course_id, jsonb_build_object('course_id', p_course_id, 'old_url', v_old, 'new_url', p_url, 'basis', p_basis,
          'reason', p_reason, 'identity', v_res, 'evidence_id', v_ev, 'captured_at', v_at), null);
  return case when v_old is not distinct from p_url then 'read again: ' else 'relinked: ' end || v_res;
end $function$;

-- caller moved to v2: security.d74_candidate_pages_v1
CREATE OR REPLACE FUNCTION security.d74_candidate_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS TABLE(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_proved_candidates)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id, e.content_hash, e.source_url, e.storage_path, result.evidence_sha256,
      exists (select from pipeline.reader_job_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
                and t.status = 'ok' and nullif(t.output->>'text', '') is not null) printed_exists,
      identity.course_id,
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
        -- CF-247 s1997: the course's own international fee page, configured as a companion, proving the same one course
        or (p_field = 'fees' and identity.course_id is not null
            and exists (select from catalogue.course_links l2 where l2.course_id = identity.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.course_identity_v2(p_provider, e.id) s where s.course_id = identity.course_id))
        -- CF-247 s2035: an English companion page of a course in the current authorised English scope, proving the same one course
        or (p_field = 'english' and identity.course_id is not null
            and identity.course_id = any (coalesce((select a.keys from security.d74_authorised_scope_v1(p_provider, 'english') a limit 1), '{}'::uuid[]))
            and exists (select from catalogue.course_links l3 where l3.course_id = identity.course_id and l3.status = 'active' and l3.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'english', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.course_identity_v2(p_provider, e.id) s where s.course_id = identity.course_id))) bound,
      cand
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id = job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope
    join catalogue.providers provider on provider.id = p_provider and provider.lifecycle_status = 'active'
    join ref.countries country on country.id = provider.country_id and country.iso_alpha2 = 'AU'
    join ref.provider_types provider_type on provider_type.id = provider.provider_type_id and provider_type.code in ('university', 'university_college')
    join pipeline.reader_job_item_results result on result.job_id = job.id and result.status = 'ok'
    join pipeline.evidence_artifacts e on e.id = result.evidence_id
    join pipeline.d74_proved_candidates cand on cand.evidence_id = result.evidence_id and cand.route = result.route and cand.reader_version = result.reader_version
      and cand.field = p_field and cand.reporting_year = p_year
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
        where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(result.output->>'cricos')
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider, p_job, e.id, e.content_hash, e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t
           where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
            and t.status = 'ok' and nullif(btrim(t.output->>'text'), '') is not null
            and exists (select from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route
                         and i.result_reader_version = t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists (select from printed_code)
        union all
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id = l.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists (select from printed_code) and cc.re is not null
           and l.status = 'active' and l.link_type in ('official_course', 'official')
           and exists (select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider and pg_input_is_valid(mm->>'mapping_version', 'integer')
                          and mv.version = (mm->>'mapping_version')::integer
                       where mm->>'provider_id' = p_provider::text and mv.mapping #>> '{identity,rule}' = 'course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id) = 1
    ) identity on true
    where job.id = p_job and job.route = 'fields_v1' and job.state = 'done'
      and coalesce(job.finished_at, job.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
      and exists (select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id' = p_provider::text)
      and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
      and (not security.d74_host_in_v1(e.source_url, scope.hosts) or security.d74_url_in_mapping_v1(p_provider, manifest.mappings, e.source_url))
$function$;

-- caller moved to v2: security.d74_candidate_rows_pages_v1
CREATE OR REPLACE FUNCTION security.d74_candidate_rows_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS TABLE(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_proved_rows)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id, e.content_hash, e.source_url, e.storage_path, result.evidence_sha256,
      -- D74 proves against the stored page text; here only whether it exists (the container proved on the same text)
      exists (select from pipeline.reader_job_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
                and t.status = 'ok' and nullif(t.output->>'text', '') is not null) printed_exists,
      identity.course_id,
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
        -- s1988 (#3452): intakes only, a companion copy the university owns that proves this one course from the same signed bytes
        or (p_field = 'intakes' and identity.course_id is not null
            -- s1994 (#3460): the course keeps its active official link, and the copy is one of the university's configured companion pages
            and exists (select from catalogue.course_links l2 where l2.course_id = identity.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.course_identity_v2(p_provider, e.id) s where s.course_id = identity.course_id))) bound,
      cand
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id = job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope
    join catalogue.providers provider on provider.id = p_provider and provider.lifecycle_status = 'active'
    join ref.countries country on country.id = provider.country_id and country.iso_alpha2 = 'AU'
    join ref.provider_types provider_type on provider_type.id = provider.provider_type_id and provider_type.code in ('university', 'university_college')
    join pipeline.reader_job_item_results result on result.job_id = job.id and result.status = 'ok'
    join pipeline.evidence_artifacts e on e.id = result.evidence_id
    join pipeline.d74_proved_rows cand on cand.evidence_id = result.evidence_id and cand.route = result.route and cand.reader_version = result.reader_version
      and cand.field = p_field and cand.reporting_year = p_year and cand.ordinal > 0
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
        where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(result.output->>'cricos')
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider, p_job, e.id, e.content_hash, e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t
           where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
            and t.status = 'ok' and nullif(btrim(t.output->>'text'), '') is not null
            and exists (select from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route
                         and i.result_reader_version = t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists (select from printed_code)
        union all
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id = l.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists (select from printed_code) and cc.re is not null
           and l.status = 'active' and l.link_type in ('official_course', 'official')
           and exists (select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider and pg_input_is_valid(mm->>'mapping_version', 'integer')
                          and mv.version = (mm->>'mapping_version')::integer
                       where mm->>'provider_id' = p_provider::text and mv.mapping #>> '{identity,rule}' = 'course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
        union all
        -- s1989: intakes only, no CRICOS printed: the stored copy's exact unique title or main heading (signed reading of the same bytes, one course)
        -- CF-247 s2056: the same intakes title rule as the protected D74 proof (no printed CRICOS; profile permits title; one exact title; code agrees)
        select tt.course_id from (select security.d74_intake_title_identity_v1(p_provider, e.id, result.output->>'cricos', e.source_url) course_id) tt
         where p_field = 'intakes' and not exists (select from printed_code) and tt.course_id is not null
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id) = 1
    ) identity on true
    where job.id = p_job and job.route = 'fields_v1' and job.state = 'done'
      and coalesce(job.finished_at, job.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
      and exists (select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id' = p_provider::text)
      and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
      and (not security.d74_host_in_v1(e.source_url, scope.hosts) or security.d74_url_in_mapping_v1(p_provider, manifest.mappings, e.source_url))
$function$;

-- caller moved to v2: security.d74_container_rows_pages_v1
CREATE OR REPLACE FUNCTION security.d74_container_rows_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS TABLE(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_container_rows)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id, e.content_hash, e.source_url, e.storage_path, result.evidence_sha256,
      -- D74 proves against the stored page text; here only whether it exists (the container proved on the same text)
      exists (select from pipeline.reader_job_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
                and t.status = 'ok' and nullif(t.output->>'text', '') is not null) printed_exists,
      identity.course_id,
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
        -- s1988 (#3452): intakes only, a companion copy the university owns that proves this one course from the same signed bytes
        or (p_field = 'intakes' and identity.course_id is not null
            -- s1994 (#3460): the course keeps its active official link, and the copy is one of the university's configured companion pages
            and exists (select from catalogue.course_links l2 where l2.course_id = identity.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
            and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                         where e.source_url ~ cp)
            and exists (select from security.course_identity_v2(p_provider, e.id) s where s.course_id = identity.course_id))) bound,
      cand
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id = job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope
    join catalogue.providers provider on provider.id = p_provider and provider.lifecycle_status = 'active'
    join ref.countries country on country.id = provider.country_id and country.iso_alpha2 = 'AU'
    join ref.provider_types provider_type on provider_type.id = provider.provider_type_id and provider_type.code in ('university', 'university_college')
    join pipeline.reader_job_item_results result on result.job_id = job.id and result.status = 'ok'
    join pipeline.evidence_artifacts e on e.id = result.evidence_id
    join pipeline.d74_container_rows cand on cand.evidence_id = result.evidence_id and cand.route = result.route and cand.reader_version = result.reader_version
      and cand.field = p_field and cand.reporting_year = p_year and cand.ordinal > 0
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
        where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(result.output->>'cricos')
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider, p_job, e.id, e.content_hash, e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t
           where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
            and t.status = 'ok' and nullif(btrim(t.output->>'text'), '') is not null
            and exists (select from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route
                         and i.result_reader_version = t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists (select from printed_code)
        union all
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id = l.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists (select from printed_code) and cc.re is not null
           and l.status = 'active' and l.link_type in ('official_course', 'official')
           and exists (select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider and pg_input_is_valid(mm->>'mapping_version', 'integer')
                          and mv.version = (mm->>'mapping_version')::integer
                       where mm->>'provider_id' = p_provider::text and mv.mapping #>> '{identity,rule}' = 'course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
        union all
        -- s1989: intakes only, no CRICOS printed: the stored copy's exact unique title or main heading (signed reading of the same bytes, one course)
        select t.course_id from security.course_identity_v2(p_provider, e.id) t
         where p_field = 'intakes' and not exists (select from printed_code) and t.basis = 'exact_title'
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id) = 1
    ) identity on true
    where job.id = p_job and job.route = 'fields_v1' and job.state = 'done'
      and coalesce(job.finished_at, job.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
      and exists (select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id' = p_provider::text)
      and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
      and (not security.d74_host_in_v1(e.source_url, scope.hosts) or security.d74_url_in_mapping_v1(p_provider, manifest.mappings, e.source_url))
$function$;

-- caller moved to v2: security.d74_deadline_companion_bound_v1
CREATE OR REPLACE FUNCTION security.d74_deadline_companion_bound_v1(p_provider uuid, p_evidence uuid, p_source_url text, p_course uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 s2011: the candidate route's companion binding (s1994) for D74's own deadline proof, printed code only
  select p_course is not null and p_evidence is not null and coalesce(p_source_url, '') <> ''
     and exists (select from catalogue.course_links l where l.course_id = p_course and l.status = 'active' and l.link_type in ('official_course', 'official'))
     and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                  where p_source_url ~ cp)
     and exists (select from security.course_identity_v2(p_provider, p_evidence) s where s.course_id = p_course and s.step = 1)
$function$;

-- caller moved to v2: security.d74_fee_companion_bound_v1
CREATE OR REPLACE FUNCTION security.d74_fee_companion_bound_v1(p_provider uuid, p_evidence uuid, p_source_url text, p_course uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 s2006: s1997's fee companion binding (the candidate proof's rule) for D74's own proof
  select p_course is not null and p_evidence is not null and coalesce(p_source_url, '') <> ''
     and exists (select from catalogue.course_links l where l.course_id = p_course and l.status = 'active' and l.link_type in ('official_course', 'official'))
     and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                  where p_source_url ~ cp)
     and exists (select from security.course_identity_v2(p_provider, p_evidence) s where s.course_id = p_course)
$function$;

-- caller moved to v2: security.d74_intake_proofs_v1
CREATE OR REPLACE FUNCTION security.d74_intake_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (R5 year sources, R6 domestic addresses, R7 date formats, R8 campus
  -- aliases, R10 on_filled); the proof checks themselves stay fixed
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) date_formats,
      security.reader_rule_v1(p_provider, 'intakes', 'year_sources', null) year_sources,
      coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) campus_aliases,
      security.reader_rule_v1(p_provider, 'intakes', 'on_filled', null) #>> '{}' on_filled
  ), pages0 as (select * from security.d74_course_pages_v1(p_provider,p_job)), pages as (
    -- CF-247 s2056 Engine-IntakeTitleIdentityParity: where the shared page resolver found no course, the intakes title identity (same rule as the
    -- candidate path); binding as the candidate path binds (own host; active official link of the same page, or a configured companion page)
    select p0.evidence_id, p0.output, p0.content_hash, p0.source_url, p0.storage_path, p0.evidence_sha256, p0.printed,
      coalesce(p0.course_id, tt.course_id) course_id,
      case when p0.course_id is not null or tt.course_id is null then p0.bound
           else security.provider_page_host_v1(p_provider, p0.source_url) = 'own' and (
             exists (select from catalogue.course_links l where l.course_id = tt.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                       and security.d74_same_course_page_v1(p_provider, l.url, p0.source_url))
             or (exists (select from catalogue.course_links l2 where l2.course_id = tt.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
                 and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                                     then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                              where p0.source_url ~ cp)
                 and exists (select from security.course_identity_v2(p_provider, p0.evidence_id) s where s.course_id = tt.course_id))) end bound
      from pages0 p0
      left join lateral (select security.d74_intake_title_identity_v1(p_provider, p0.evidence_id, p0.output->>'cricos', p0.source_url) course_id
                          where p0.course_id is null) tt on true
  ), reads as (
    select p.*,r.fact,r.ordinal,
      case when pg_input_is_valid(r.fact->>'date','date') then (r.fact->>'date')::date end read_date
    from pages p cross join lateral jsonb_array_elements(  -- s1767 (D80): calendar-default rows when the page prints none
      security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,p.output)) with ordinality r(fact,ordinal)
  ), scoped as (
    select r.*,location.id campus_id
    from reads r cross join cfg left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id=p_provider and c.status='active' and nullif(btrim(r.fact->>'campus'),'') is not null
        and (lower(btrim(c.name))=lower(btrim(r.fact->>'campus')) or
          c.id::text = cfg.campus_aliases->>lower(btrim(r.fact->>'campus')) or  -- s1801 (R8): the provider's printed campus names
          regexp_replace(c.name,'^[^-]+ - ','') is distinct from c.name and  -- fixed: a register name "University - Campus" keeps the campus words
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name,'^[^-]+ - ','')),'[^[:alnum:]]+') t
            where t<>'' order by t)=array(select t from regexp_split_to_table(lower(r.fact->>'campus'),'[^[:alnum:]]+') t
            where t<>'' order by t))
      having count(*)=1
    ) location on true
  )
  select r.evidence_id,r.ordinal,r.course_id,r.campus_id,r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),r.fact->>'quote',r.content_hash,
    case
      when (select security.provider_country_currency_v1(p_provider)) is null then 'COUNTRY_NOT_CONFIGURED'  -- s2185 T20: the country's active row of pipeline.coverage_admission_countries
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,r.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then coalesce(case when r.course_id is null then security.d74_inactive_course_reason_v1(p_provider, r.evidence_id, r.output->>'cricos') end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when r.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when r.read_date is null or extract(year from r.read_date)<>p_year or r.fact->>'year' is distinct from p_year::text
        then 'TARGET_YEAR_UNPROVED'
      when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80): proven on the stored calendar evidence
        security.d74_calendar_default_v1(p_provider,p_year,r.fact)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes
      when r.printed is null or not coalesce(security.gdam_printed_v1(r.printed,r.fact->>'quote'),false) then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'),'') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then coalesce(  -- s1760 (Charter 4): the approved calendar proves the named period or month
        security.d74_rule_b_v1(p_provider,p_year,r.fact->>'kind',r.fact->>'period',r.fact->>'quote',r.read_date)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes
      -- s1801 (R7, R5): the start printed in one of the date formats; a start printed without its year passes only when another listed source proves the year
      when not (exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                        where coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,fmt)),false))
             or (not security.d74_quote_other_year_only_v1(r.fact->>'quote',p_year)  -- s1959 F: a quote printing another year never borrows the target year
                 and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed) is not null
                 and exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                             where coalesce(security.gdam_printed_v1(r.fact->>'quote',
                               to_char(r.read_date,btrim(regexp_replace(fmt,'[[:space:],]*YYYY','','g')))),false))))
        then 'DATE_NOT_IN_QUOTE'
      -- s1805 (COORD-20261208-426 item 6): a start dated on the course page supersedes the same intake with a different date (supersede_if_differs)
      when security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
        r.campus_id,r.read_date,true) is not null
        then security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,true)
      else 'ROW_VERIFIED'
    end
  from scoped r cross join cfg order by r.evidence_id,r.ordinal
$function$;

-- caller moved to v2: security.d74_intake_title_identity_v1
CREATE OR REPLACE FUNCTION security.d74_intake_title_identity_v1(p_provider uuid, p_evidence uuid, p_printed_cricos text, p_source_url text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 s2056: the one course a stored page's exact title identifies for intakes, under the approved conditions; null otherwise
  with t as materialized (select s.course_id, s.basis from security.course_identity_v2(p_provider, p_evidence) s),
       one as (select (array_agg(distinct t.course_id))[1] course_id from t where t.basis = 'exact_title'
                having count(distinct t.course_id) = 1 and not exists (select from t where t.basis is distinct from 'exact_title')),
       cc as (select security.mapping_course_code_pattern_v1(p_provider) re)
  select one.course_id from one cross join cc
   where nullif(btrim(coalesce(p_printed_cricos, '')), '') is null
     and coalesce(security.d74_active_mapping_v1(p_provider, 'intakes') #>> '{identity,rule}', '') = 'cricos_or_title'
     and (cc.re is null or substring(p_source_url from cc.re) is null
          or ((select count(distinct l.course_id) from catalogue.course_links l
                 join catalogue.courses c on c.id = l.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
                where l.status = 'active' and l.link_type in ('official_course', 'official')
                  and upper(substring(l.url from cc.re)) = upper(substring(p_source_url from cc.re))) = 1
              and exists (select from catalogue.course_links l where l.course_id = one.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                            and upper(substring(l.url from cc.re)) = upper(substring(p_source_url from cc.re)))))
$function$;

-- caller moved to v2: security.intake_fill_gate_v2
CREATE OR REPLACE FUNCTION security.intake_fill_gate_v2(p_intake uuid, p_periods text[], p_page_text text, p_deadline_quote text, p_takes_deadline boolean, p_families text[], p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2100: the reader path's gates for one planned calendar fill. Returns {} to apply, {"hold": reason} to hold the row, or
-- {"deadline_hold": reason} to apply the start but hold the closing date. p_families: the period family words the approved calendars use.
-- p_year: the year the fill would write (null: the row's own year, else the container's target year).
declare i record; v_out jsonb; v_code text; v_url text; v_hash text; v_named text[]; v_plan text[]; v_hedge jsonb; v_res jsonb := '{}'::jsonb;
        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb;
        v_facts jsonb; v_proof jsonb;  -- CF-247 s2111
begin
  select x.course_id, x.evidence_id, x.intake_year, c.course_code, c.provider_id into i
    from catalogue.course_intakes x join catalogue.courses c on c.id = x.course_id where x.id = p_intake;
  if i.course_id is null then return jsonb_build_object('hold', 'INTAKE_ROW_NOT_FOUND'); end if;
  -- CF-247 s2127 (release 115 item 1(a)): a calendar date only for a course whose study level the declared calendar scope names
  if security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id)) is not null then
    return jsonb_build_object('hold', upper(security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id))));
  end if;
  -- 1. the row's own evidence was read by the container
  select r.output into v_out from pipeline.reader_job_item_results r
   where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1;
  if v_out is null then return jsonb_build_object('hold', 'INTAKE_EVIDENCE_NOT_READ'); end if;
  -- 2. GOLD2: the printed registry code is the course's own
  v_code := nullif(btrim(v_out->>'cricos'), '');
  if v_code is null or upper(v_code) <> upper(coalesce(i.course_code, '')) then return jsonb_build_object('hold', 'COURSE_IDENTITY_UNRESOLVED'); end if;
  -- 2a. variant (s2100): the printed code resolves to exactly one active course of the university, and it is this one (the reader's resolver)
  if (select array_agg(distinct cr.course_id) from catalogue.course_registrations cr
        join catalogue.courses c2 on c2.id = cr.course_id and c2.provider_id = i.provider_id and c2.lifecycle_status = 'active'
       where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(v_code)) is distinct from array[i.course_id] then
    return jsonb_build_object('hold', 'VARIANT_MISMATCH');
  end if;
  select e.source_url, e.content_hash into v_url, v_hash from pipeline.evidence_artifacts e where e.id = i.evidence_id;
  -- 2b. binding (s2100): the course's own active official page, or a configured companion page whose stored copy is this course (as the reader path)
  v_cp := security.reader_rule_v1(i.provider_id, 'intakes', 'companion_pages', '[]'::jsonb);
  if v_url is null or not (
       exists (select from catalogue.course_links l where l.course_id = i.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                 and security.d74_same_course_page_v1(i.provider_id, l.url, v_url))
       or (exists (select from catalogue.course_links l2 where l2.course_id = i.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
           and exists (select from jsonb_array_elements_text(case when jsonb_typeof(v_cp) = 'array' then v_cp else '[]'::jsonb end) cp where v_url ~ cp)
           and exists (select from security.course_identity_v2(i.provider_id, i.evidence_id) s where s.course_id = i.course_id))) then
    return jsonb_build_object('hold', 'OFFICIAL_COURSE_BINDING_MISSING');
  end if;
  -- 3. audience: not a domestic view (rule key all.domestic_view_patterns)
  if security.d74_domestic_course_url_v2(i.provider_id, v_url) then return jsonb_build_object('hold', 'AUDIENCE_DOMESTIC_VIEW'); end if;
  -- 3a. audience (s2100): the container proved the international view, as the reader path requires
  if v_out->'international_view' is distinct from 'true'::jsonb then return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;
  -- 3b. audience (s2100): the page does not exclude international students (rule key all.capture_domestic_patterns; no row: no words)
  v_excl := security.mapping_autobuild_alt_v1(security.reader_rule_v1(i.provider_id, 'all', 'capture_domestic_patterns', '[]'::jsonb));
  v_years := v_out->'year_presence'->'intake_years';
  if v_excl is not null or jsonb_typeof(v_years) is distinct from 'array' then
    -- the retained page reading (on the primary key: evidence and route), only when a check needs the page text
    select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_text from pipeline.reader_job_results t
     where t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
    v_text := coalesce(v_text, p_page_text);
  end if;
  if v_excl is not null and coalesce(v_text, '') ~* v_excl then return jsonb_build_object('hold', 'AUDIENCE_INTERNATIONAL_EXCLUDED'); end if;
  -- 3c. target year (s2100): the year being dated is one the page prints; a page that prints no year keeps the calendar's year
  v_year := coalesce(p_year, i.intake_year,
                     case when pg_input_is_valid(v_out->'year_presence'->>'target_year', 'integer') then (v_out->'year_presence'->>'target_year')::int end);
  if v_year is null then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;
  -- CF-247 s2111 (release 96 item 1(a); QA-10): the commencement year is proved only by the container's signed match for this course's
  -- commencement block and term (the d74_proof intakes rows of the evidence's own latest fields_v1 read on the confirmed intended reader build,
  -- quote on page; the fact's own quote, never its year_quote, so a fee or other heading never proves a dated term). The matched wording can only
  -- refuse: an explicit other year, or more than one year, next to the planned term holds the row. Whole-page year inference is gone (no
  -- search of the retained page text for a dated term). A term no signed match dates keeps the approved calendar rule below (s2100 3c).
  select coalesce(jsonb_agg(rw->'fact'), '[]'::jsonb) into v_facts
    from (select r.output from pipeline.reader_job_item_results r
           where r.evidence_id = i.evidence_id and r.status = 'ok' and r.route = 'fields_v1'
             and r.reader_build = (select b->>'build' from (select security.reader_build_intended_v1() b) z where b->>'state' = 'confirmed')
           order by r.recorded_at desc limit 1) o
    cross join lateral jsonb_array_elements(case when jsonb_typeof(o.output->'d74_proof'->'rows') = 'array' then o.output->'d74_proof'->'rows' else '[]'::jsonb end) x
    cross join lateral jsonb_array_elements(case when x->>'field' = 'intakes' and jsonb_typeof(x->'rows') = 'array' then x->'rows' else '[]'::jsonb end) rw
   where rw->'checks'->'quote_on_page' = 'true'::jsonb and jsonb_typeof(rw->'fact') = 'object';
  v_proof := security.intake_commencement_year_proof_v1(v_facts, p_page_text, p_periods, v_year);
  if v_proof ? 'hold' then return jsonb_build_object('hold', v_proof->>'hold'); end if;
  if v_proof->>'basis' is distinct from 'signed_match' then
    -- the approved calendar rule for a term the page does not date: page-wide years only ever refuse, never prove (s2100 3c)
    if jsonb_typeof(v_years) = 'array' then
      if jsonb_array_length(v_years) > 0 and not (v_years @> to_jsonb(v_year)) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;
    elsif security.d74_quote_other_year_only_v1(v_text, v_year) then
      return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED');
    end if;
  end if;
  -- 4. term family: when the page names any calendar family, the planned period's family must be one of them
  v_named := array(select f from unnest(coalesce(p_families, '{}'::text[])) f
                    where btrim(f) <> '' and coalesce(p_page_text, '') ~* ('\m' || regexp_replace(f, '[ _-]+', '[ _-]*', 'g') || 's?\M'));
  v_plan := array(select distinct regexp_replace(lower(btrim(p)), '[ _-]*[0-9]+$', '') from unnest(coalesce(p_periods, '{}'::text[])) p where btrim(p) <> '');
  if cardinality(v_named) > 0 and cardinality(v_plan) > 0 and not (v_plan <@ array(select lower(x) from unnest(v_named) x)) then
    return jsonb_build_object('hold', 'TERM_FAMILY_NOT_BOUND');
  end if;
  -- 5. a calendar closing date: never from a hedged sentence (rule key intakes.deadline_hedge_patterns); no rule set holds it
  if coalesce(p_takes_deadline, false) then
    v_hedge := security.reader_rule_v1(i.provider_id, 'intakes', 'deadline_hedge_patterns', null);
    if v_hedge is null or jsonb_typeof(v_hedge) <> 'array' or not exists (select 1 from jsonb_array_elements_text(v_hedge) h where btrim(h) <> '') then
      v_res := jsonb_build_object('deadline_hold', 'DEADLINE_HEDGE_RULE_NOT_SET');
    elsif exists (select 1 from jsonb_array_elements_text(v_hedge) h where btrim(h) <> '' and coalesce(p_deadline_quote, '') ~* h) then
      v_res := jsonb_build_object('deadline_hold', 'DEADLINE_NOT_PROVED_FOR_COURSE');
    end if;
  end if;
  return v_res;
end $function$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.course_identity_v2', 'L2 check', 'Identity',
   'Course identity steps 1 to 3 on a stored copy in every country: register code of the provider country''s scheme, own code, exact name (s2224)',
   'active', array['security.stored_copy_identity_v1'], 's2224', 'Identity-EveryCountry, COORD-S1 release 341'),
  ('function', 'security.course_identity_title_key_v1', 'L2 check', 'Identity',
   'Comparison form of a title for identity step 3 (s2224)', 'active', '{}'::text[], 's2224', 'Identity-EveryCountry, COORD-S1 release 341')
on conflict do nothing;

update pipeline.component_register
   set status = 'retiring', replaced_by = 'security.course_identity_v2 (s2224 Identity-EveryCountry)',
       retire_after = current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int, updated_at = now(),
       note = coalesce(nullif(note, ''), 'identity on a stored copy') || ' | retiring (s2224, release 341 §1)'
 where kind = 'function' and name = 'security.stored_copy_identity_v1' and status is distinct from 'retiring';
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, note)
select 'function', 'security.stored_copy_identity_v1', 'L2 check', 'Identity', 'Course identity on a stored copy (CRICOS only)', 'retiring', '{}'::text[],
       'security.course_identity_v2 (s2224 Identity-EveryCountry)', 's1988', current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,
       'retiring (s2224, release 341 §1)'
 where not exists (select 1 from pipeline.component_register where kind = 'function' and name = 'security.stored_copy_identity_v1');

-- read-back
do $rb$
declare v_left text;
begin
  select string_agg(p.oid::regprocedure::text, ', ') into v_left from pg_proc p
   where p.prosrc ~ 'security\.stored_copy_identity_v1\(' and p.proname not in ('stored_copy_identity_v1');
  if v_left is not null then raise exception 's2224 read-back: still calling stored_copy_identity_v1: %', v_left; end if;
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'register_code_absent_patterns') then
    raise exception 's2224 read-back: rule key missing'; end if;
  if not exists (select 1 from pipeline.component_register where kind = 'function' and name = 'security.stored_copy_identity_v1' and status = 'retiring') then
    raise exception 's2224 read-back: v1 not retiring'; end if;
end $rb$;
