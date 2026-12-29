-- CF-247 s2277 fixture: course_identity_outcome_v2 as live on 30 Dec 2026 (md5 8a4f3ef9). A scratch database only.
CREATE OR REPLACE FUNCTION security.course_identity_outcome_v2(p_provider uuid, p_evidence uuid)
 RETURNS TABLE(outcome text, reason text, course_id uuid, basis text, step integer, scheme text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2224 Identity-EveryCountry (COORD-S1 releases 337, 338 §2, 339 §4, 340 §3, 341 §1; architecture "Course identity in every country").
-- One stored copy (signed, fenced fields_v1 and page_text_v1 reads of the copy's own bytes, as stored_copy_identity_v1) and one university: exactly
-- one row, the outcome of identity steps 1 to 3 (stage 5, COORD-S1 release 347 §2: identity fails closed):
--   matched  the copy proves one active course (course_id, basis, step, scheme);
--   hold     a contradiction or an ambiguity: another active, inactive or unmatched register code beside the course's own (codes naming
--            different active courses are "another active"), a register code shared by several courses that steps 2 and 3 do not resolve, an own code or a name on several
--            courses, or a page that states the course has no register code (A14); reason names which;
--   refuse   nothing printed that binds (no signed read, no code and no name that names a course); reason names which.
-- An empty result is never "matched". Nothing about a country, a register, a university or a course is written here: the register schemes are
-- the provider country's active course_registration rows of ref.registration_schemes, the own-code schemes the printed rows of
-- ref.course_code_schemes, the "no register code" wording the reader rule all.register_code_absent_patterns, and the title parts set aside the
-- reader rule all.identity_title_ignore_patterns (release 348 §2).
--   1 register code: a printed code of the country's scheme names one active course here (basis <scheme>_code) only when every printed code is
--     that course's registration. A code shared by several courses proves nothing alone: steps 2 and 3 are tried among those courses only.
--   2 own code: the university's own code (a printed, non-register scheme) on the page or in its address names one course (basis own_code).
--   3 exact name: the title, the title before " | ", a level-1 heading or the breadcrumb's last item equals one course's name, compared by
--     security.course_identity_title_key_v1, unique at the university (basis exact_title). Only when no name is equal (stage 5, release 348 §2):
--     with all.identity_title_ignore_patterns set for the university or its country, the parts those patterns match are set aside on both sides
--     and the names compared again; it counts only when exactly one active course is left (basis exact_title_parts_ignored). When several of
--     the university's courses are left (the same name at two levels), the page decides only by printing the part set aside from exactly one of
--     them; when it prints none, there is no match.
--   4 (several attributes) is never decided here: it is a COORD-S1 decision.
declare
  e record; v_f jsonb; v_t jsonb; v_country text; v_schemes text[]; v_codes text[]; v_text text; v_ids uuid[]; v_pool uuid[];
  v_tokens text[]; v_titles text[]; v_absent boolean := false; v_scheme text; v_ign jsonb; v_raw text[]; v_tkeys text[]; v_ncand int := 0;
begin
  select x.id, x.content_hash, x.entity_id, x.metadata, x.source_url into e from pipeline.evidence_artifacts x
   where x.id = p_evidence and x.storage_path is not null and x.content_hash is not null;
  if e.id is null then return query select 'refuse'::text, 'no_stored_copy'::text, null::uuid, null::text, null::integer, null::text; return; end if;
  if pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider
     or (e.entity_id is not null and e.entity_id <> p_provider
         and not exists (select 1 from catalogue.courses c where c.id = e.entity_id and c.provider_id = p_provider)) then
    return query select 'refuse'::text, 'copy_of_another_university'::text, null::uuid, null::text, null::integer, null::text; return;
  end if;
  select r.output into v_f from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  select r.output into v_t from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  if v_f is null and v_t is null then return query select 'refuse'::text, 'no_signed_read'::text, null::uuid, null::text, null::integer, null::text; return; end if;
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
    -- stage 3 (release 344 §2), stage 5 (release 347 §2): one match only when every printed code is accounted for; a code that is not this
    -- course's registration is a contradiction (held with its kind), never a fall back to a single code
    if exists (select 1 from unnest(v_codes) k
                where not exists (select 1 from catalogue.course_registrations cr
                                   where cr.course_id = v_ids[1] and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                                     and upper(btrim(cr.registration_code)) = k)) then
      return query select 'hold'::text,
        case when exists (select 1 from unnest(v_codes) k join catalogue.course_registrations cr on upper(btrim(cr.registration_code)) = k and lower(cr.scheme) = any (v_schemes)
                            join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
                           where cr.course_id <> v_ids[1] and cr.status = 'active' and c.lifecycle_status = 'active') then 'contradiction_other_active_code'
             when exists (select 1 from unnest(v_codes) k join catalogue.course_registrations cr on upper(btrim(cr.registration_code)) = k and lower(cr.scheme) = any (v_schemes)
                            join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider
                           where not exists (select 1 from catalogue.course_registrations c2 where c2.course_id = v_ids[1] and lower(c2.scheme) = any (v_schemes)
                                               and c2.status = 'active' and upper(btrim(c2.registration_code)) = k)) then 'contradiction_inactive_code'
             else 'contradiction_unmatched_code' end, null::uuid, null::text, null::integer, null::text;
      return;
    end if;
    select lower(cr.scheme) into v_scheme from catalogue.course_registrations cr
     where cr.course_id = v_ids[1] and lower(cr.scheme) = any (v_schemes) and cr.status = 'active' and upper(btrim(cr.registration_code)) = any (v_codes)
     order by 1 limit 1;
    return query select 'matched'::text, null::text, v_ids[1], v_scheme || '_code', 1, v_scheme; return;
  end if;
  if cardinality(v_ids) > 1 then
    -- shared only when every printed code is registered to every one of these courses; otherwise the codes name different courses
    if exists (select 1 from unnest(v_codes) k
                where (select count(distinct cr.course_id) from catalogue.course_registrations cr
                        where cr.course_id = any (v_ids) and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                          and upper(btrim(cr.registration_code)) = k) <> cardinality(v_ids)) then
      -- the printed codes are registrations of different active courses here: another active course's code beside the own one
      return query select 'hold'::text, 'contradiction_other_active_code'::text, null::uuid, null::text, null::integer, null::text; return;
    end if;
    v_pool := v_ids;
  elsif cardinality(v_codes) > 0 then
    -- s1994: codes printed, none an active course here
    return query select 'hold'::text, 'contradiction_code_not_active_here'::text, null::uuid, null::text, null::integer, null::text; return;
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
      return query select 'matched'::text, null::text, v_ids[1], 'own_code'::text, 2, v_scheme; return;
    end if;
    if cardinality(v_ids) > 1 then
      return query select 'hold'::text, case when v_pool is null then 'ambiguous_own_code' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text; return;
    end if;
  end if;

  -- A14: a page that states the course has no register code stops step 3
  select exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'register_code_absent_patterns', '[]'::jsonb)) = 'array'
                                                          then security.reader_rule_v1(p_provider, 'all', 'register_code_absent_patterns', '[]'::jsonb) else '[]'::jsonb end) pat
                  where nullif(btrim(pat), '') is not null and v_text ~* pat) into v_absent;
  if v_absent then
    return query select 'hold'::text, 'register_code_absent_stated'::text, null::uuid, null::text, null::integer, null::text; return;
  end if;

  -- step 3: exact name, unique at the university
  v_raw := array(select distinct t from (
      select v_t->>'title' t union all select split_part(v_t->>'title', ' | ', 1)
      union all select x->>'text' from jsonb_array_elements(case when jsonb_typeof(v_t->'headings') = 'array' then v_t->'headings' else '[]'::jsonb end) x
       where coalesce((x->>'level')::int, 1) = 1
      union all select jsonb_path_query_first(b, 'lax $.itemListElement[last].name') #>> '{}'
        from jsonb_path_query(coalesce(v_t->'json_ld', 'null'::jsonb), 'lax $.** ? (@."@type" == "BreadcrumbList")') b) z
    where nullif(btrim(t), '') is not null);
  v_titles := array(select distinct security.course_identity_title_key_v1(t) from unnest(v_raw) t
                     where length(security.course_identity_title_key_v1(t)) >= 6);
  if cardinality(v_titles) = 0 then
    return query select case when v_pool is null then 'refuse' else 'hold' end::text,
                        case when v_pool is null then 'no_identity_printed' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text;
    return;
  end if;
  v_ids := array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'
                    and security.course_identity_title_key_v1(c.canonical_title) = any (v_titles)
                    and (v_pool is null or c.id = any (v_pool)));
  if cardinality(v_ids) = 1 then return query select 'matched'::text, null::text, v_ids[1], 'exact_title'::text, 3, null::text; return; end if;
  if cardinality(v_ids) > 1 then
    return query select 'hold'::text, case when v_pool is null then 'ambiguous_exact_title' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text;
    return;
  end if;

  -- step 3, parts set aside (stage 5, release 348 §2): only with all.identity_title_ignore_patterns set for the university or its country
  v_ign := security.reader_rule_v1(p_provider, 'all', 'identity_title_ignore_patterns', '[]'::jsonb);
  if jsonb_typeof(v_ign) = 'array' and exists (select 1 from jsonb_array_elements_text(v_ign) pat where nullif(btrim(pat), '') is not null) then
    begin
      v_tkeys := array(select distinct security.course_identity_title_key_v1(security.identity_title_strip_v1(t, v_ign)) from unnest(v_raw) t
                        where length(security.course_identity_title_key_v1(security.identity_title_strip_v1(t, v_ign))) >= 6);
      -- the courses whose name, its parts set aside, equals a page name with its parts set aside
      with cand as (
        select c.id, (select array_agg(security.course_identity_title_key_v1(m[1])) from regexp_matches(c.canonical_title,
                        '(' || (select string_agg('(?:' || btrim(pat) || ')', '|') from jsonb_array_elements_text(v_ign) pat where nullif(btrim(pat), '') is not null) || ')', 'gi') m
                       where length(security.course_identity_title_key_v1(m[1])) > 0) parts
          from catalogue.courses c
         where c.provider_id = p_provider and c.lifecycle_status = 'active'
           and security.course_identity_title_key_v1(security.identity_title_strip_v1(c.canonical_title, v_ign)) = any (v_tkeys)
           and (v_pool is null or c.id = any (v_pool)))
      select (select count(*) from cand)::int,
             array(select cand.id from cand
                    where (select count(*) from cand) = 1
                       or (cand.parts is not null
                           and exists (select 1 from unnest(cand.parts) pt, unnest(v_raw) t where strpos(security.course_identity_title_key_v1(t), pt) > 0)))
        into v_ncand, v_ids;
    exception when invalid_regular_expression then
      return query select 'hold'::text, 'invalid_title_ignore_pattern'::text, null::uuid, null::text, null::integer, null::text; return;
    end;
    if cardinality(v_ids) = 1 then return query select 'matched'::text, null::text, v_ids[1], 'exact_title_parts_ignored'::text, 3, null::text; return; end if;
    -- several courses left and the page prints the part of none, or of more than one: no match, held as an ambiguity
    if v_ncand > 1 then
      return query select 'hold'::text, case when v_pool is null then 'ambiguous_title_parts_ignored' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text;
      return;
    end if;
  end if;
  return query select case when v_pool is null then 'refuse' else 'hold' end::text,
                      case when v_pool is null then 'no_identity_proof' else 'ambiguous_shared_code' end::text, null::uuid, null::text, null::integer, null::text;
end $function$;
