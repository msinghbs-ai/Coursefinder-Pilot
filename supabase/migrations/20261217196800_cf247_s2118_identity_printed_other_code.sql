-- CF-247 s2118 Engine-ReaderGateMaintenance: a title proof does not pass a course page that prints another course's code (COORD (S2-COORD)
-- release 102 §3, release 104 §5; reported by S3-FieldConfig 21 Dec 10:56 and 11:00, S3-UniAdmit 11:00).
--   * Defect (generic, GOLD2 identity order): security.course_page_check_v1 judges registry codes in the page address and title only. A page bound
--     by a title proof (exact_title, adapter_title, title_level, degree_name, field_award, host_page) passes as identity_proof even when the
--     signed page itself prints a different course's code as its own and never prints this course's code. Seen live: a bachelor bound by its exact
--     title whose signed page prints its title twin's code (own_code false, names_course true); three published links at another provider whose
--     pages each print one other course's code. The read gates (course_page_proven_v1, enrich_fields_slice_v1, the intake plans, the AER settle
--     check) take that pass, so values from another course's page can be read into this course.
--   * Fix: the check reads the newest fields_v1 reading of the evidence bound to this course at this address (its own printed code, `cricos`, and
--     every code it prints, `cricos_codes`). When that own printed code is another active course's registry code, no code the page prints is this
--     course's, and the identity rests on a title proof (not a code proof cricos_code, adapter_code or nzqa_code, not manual, not a lock or a
--     reviewed link), the verdict is refuse, rule printed_other_code (COURSE_IDENTITY_UNRESOLVED): the binding guard routes it like any refusal
--     (security.binding_refusal_route_v1, Layer 4 where the title is the only match) and the read gates stop.
--     A page that prints this course's own code, prints no code, or has no fields reading yet keeps today's order. Address and title rules, the
--     shared-page, nested-award and exception rules, and every earlier branch are unchanged; the new branch sits just before identity_proof.
--     The checks answer adds printed_code and printed_other.
--   * Rows already written are not corrected here (release 102 §3): S3-Build QA sizes the exposure (QA-17) and COORD prepares the withdrawal paste.
-- No value is written by this migration but three settings rows (binding.search_query_params, binding.search_path_patterns,
-- binding.result_role_params; G2). G3 untouched.
-- Nothing dropped or deleted. No catalogue value in code. No job, schedule or spend.
--   * Release 106 §3 (folded in before QA review; reported by S3-FieldConfig-EN EN-15): an own-site search or listing result passed as a course
--     page because its title or reading shows the searched code. An address with a query parameter that carries this course's own code among
--     other words (a free-text search echoing its query) is refused, rule search_result (COURSE_IDENTITY_UNRESOLVED), straight after the
--     other-provider rule, so no later pass branch can take it. QA HOLD 21 Dec 14:47: the bare code is a search too when the parameter's
--     purpose is a search (binding.search_query_params, e.g. "?q=<code>") or the path is a search or result list (binding.search_path_patterns);
--     both are settings (G2). A course-detail parameter whose whole value is the code ("/coursedetails?code=<code>") on another path is not a
--     search and keeps today's order. QA HOLD 21 Dec 16:22: the address is judged alone, independently of the query value: a recognised
--     search or result-list path (its last segment, e.g. "/courses/results" with no query), a search parameter with any value
--     ("/search?q=engineering"), or a parameter declaring a results-list role (binding.result_role_params, e.g. "?type=search") is refused.
-- Replaces: the title-only identity pass of a page that prints another course's code; the identity pass of a search result that echoes the course's code
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2118-identity-printed-other-code-contract.spec.mjs; rolled-back database test supabase/tests/s2118_identity_printed_other_code.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, reason, section, used_by)
values ('pipeline', 'binding.search_query_params', 'Course pages: address parameters that are a search',
        'An address parameter with one of these names, whatever its value, is a search or listing query: the page is a search result and never proves the course''s identity.',
        'list', '["q", "query", "search", "searchterm", "search_term", "keyword", "keywords", "kw", "term", "terms", "s", "text"]'::jsonb, 'parameter names', 331,
        'CF-247 s2118 (release 106 §3, QA HOLD 21 Dec 14:47)', 'Course pages', 'security.course_page_check_v1 search_result (s2118)'),
       ('pipeline', 'binding.search_path_patterns', 'Course pages: address paths that are a search or result list',
        'An address whose path matches one of these patterns (its last segment) is a search or result list, whatever its query, and never proves the course''s identity. A course page inside such a folder is not caught.',
        'list', '["(^|/)(search|results|find|course-search|course-finder|coursefinder|search-results)/?$"]'::jsonb, 'patterns', 332,
        'CF-247 s2118 (release 106 §3, QA HOLD 21 Dec 14:47)', 'Course pages', 'security.course_page_check_v1 search_result (s2118)'),
       ('pipeline', 'binding.result_role_params', 'Course pages: address parameters that declare a result list',
        'Patterns matched against each address parameter as name=value: a match declares the page a search or result list (for example type=search), whatever else the address holds, and it never proves the course''s identity.',
        'list', '["^(type|view|mode|display|layout|tab|page|pagetype|page_type)=(search|results?|search-results|list|listing)$"]'::jsonb, 'patterns', 333,
        'CF-247 s2118 (release 106 §3, QA HOLD 21 Dec 16:22)', 'Course pages', 'security.course_page_check_v1 search_result (s2118)')
on conflict (toolset_key, key) do nothing;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2118 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2118 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.course_page_check_v1(uuid,text,text,text)'::regprocedure, 'b67067e5048adcc063c783790e26c5e9',
  array[
$o1$  ev as (
    select
$o1$,
$o2$      (t.tokens && k.own) own_code,
$o2$,
$o3$      sib.other_title, cp.other_campus, s.max_age
    from t, s, k, lv, vm, nm, yr, sh, sib, cp),$o3$,
$o4$        when ev.proved then array['pass', 'identity_proof',$o4$,
$o5$'own_code', v.own_code, 'award_evidence',$o5$,
$o6$
        when ev.other_provider then array['refuse', 'provider', 'the page is on another provider''s website (' || ev.host || ')']$o6$],
  array[
$n1$  pc as (
    -- s2118 (release 102 §3): what the signed page prints: the newest fields reading of the evidence bound to this course at this address
    select z.output ->> 'cricos' page_code, z.output -> 'cricos_codes' page_codes, z.identity_basis
      from (select 1) one
      left join lateral (
        select rr.output, g.identity_basis
          from pipeline.coverage_course_pages g
          cross join lateral (select r.output from pipeline.reader_job_results r
                               where r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
                                 and jsonb_typeof(r.output -> 'cricos_codes') = 'array'
                               order by r.recorded_at desc limit 1) rr
         where g.course_id = p_course and g.evidence_id is not null
           and (g.url = p_url or g.candidates->>'final_url' = p_url
                or g.url = any ((select security.course_page_url_variants_v1(co.provider_id, p_url) from catalogue.courses co where co.id = p_course)::text[]))
         limit 1) z on true),
  ev as (
    select
$n1$,
$n2$      (t.tokens && k.own) own_code,
      -- s2118 (release 106 §3; QA HOLDs 21 Dec 14:47 and 16:22): the address is a search or a listing, judged on the address alone and
      -- independently of the query value: a recognised search or result-list path (binding.search_path_patterns, the path's last segment, so
      -- a course page under such a folder is not caught); a search parameter with any value (binding.search_query_params); a parameter that
      -- declares a results-list role (binding.result_role_params, matched against name=value); or a parameter carrying this course's own code
      -- among other words (a free-text search echoing its query). A course-detail parameter whose whole value is the code is not a search
      (exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'binding.search_path_patterns'), '[]'::jsonb)) z
                where lower(coalesce(substring(p_url from '^https?://[^/?#]+(/[^?#]*)'), '/')) ~ z)
       or exists (select 1 from regexp_split_to_table(lower(coalesce(substring(p_url from '\?([^#]*)'), '')), '&') q(pv)
                   cross join lateral (select btrim(split_part(q.pv, '=', 1)) nm,
                                              btrim(regexp_replace(substr(q.pv, strpos(q.pv, '=') + 1), '(%20|%2b|\+)', ' ', 'g')) val) x
                  where x.nm <> ''
                    and ((x.val <> '' and x.nm in (select lower(btrim(z)) from jsonb_array_elements_text(
                                                     coalesce(security.toolset_setting('pipeline', 'binding.search_query_params'), '[]'::jsonb)) z))
                         or exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'binding.result_role_params'), '[]'::jsonb)) z
                                     where x.nm || '=' || x.val ~ z)
                         or (not x.val = any (k.own)
                             and exists (select 1 from regexp_split_to_table(x.val, '[^a-z0-9]+') w where w <> '' and w = any (k.own)))))) search_result,
      -- s2118: the page's own printed code is another active course's registry code, and no code the page prints is this course's
      (nullif(btrim(pc.page_code), '') is not null
       and not exists (select 1 from (select co.course_code v from catalogue.courses co where co.id = t.id
                                      union all select i.identifier from catalogue.course_identifiers i where i.course_id = t.id) o
                        where o.v is not null
                          and (upper(btrim(o.v)) = upper(btrim(pc.page_code))
                               or upper(btrim(o.v)) in (select upper(btrim(x)) from jsonb_array_elements_text(coalesce(pc.page_codes, '[]'::jsonb)) x)))
       and exists (select 1 from catalogue.courses o where upper(o.course_code) = upper(btrim(pc.page_code)) and o.course_code is not null
                     and o.id <> t.id and o.lifecycle_status = 'active')) printed_other,
      -- s2118: an identity proved by a code or by a person, which the printed code does not overturn here
      (coalesce(p_identity, pc.identity_basis) in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual')
       or (t.course_url = p_url and exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = t.id and m.field in ('official_url', 'course_url')))
       or exists (select 1 from catalogue.course_links l join pipeline.sources so on so.id = l.source_id
                   where l.course_id = t.id and l.url = p_url and l.link_type = 'official_course' and l.status = 'active' and so.source_type in ('layer4_human_review', 'manual_entry'))) code_proved,
$n2$,
$n3$      sib.other_title, cp.other_campus, s.max_age, pc.page_code
    from t, s, k, lv, vm, nm, yr, sh, sib, cp, pc),$n3$,
$n4$        -- s2118 (release 102 §3): a title proof does not pass a page whose own printed code is another course's (COURSE_IDENTITY_UNRESOLVED)
        when ev.printed_other and not ev.code_proved then array['refuse', 'printed_other_code', 'the page prints another course''s code (' || upper(btrim(ev.page_code)) || ') and not this course''s, so a title match does not prove it is this course''s page (COURSE_IDENTITY_UNRESOLVED)']
        when ev.proved then array['pass', 'identity_proof',$n4$,
$n5$'own_code', v.own_code, 'printed_code', v.page_code, 'printed_other', v.printed_other, 'search_result', v.search_result, 'award_evidence',$n5$,
$n6$
        when ev.other_provider then array['refuse', 'provider', 'the page is on another provider''s website (' || ev.host || ')']
        -- s2118 (release 106 §3; QA HOLD 21 Dec 16:22): a search or listing address is never an identity proof, whatever its query value
        when ev.search_result then array['refuse', 'search_result', 'the page address is a search or listing result (its path, a search parameter, a results-list parameter, or this course''s own code among other words in its query), so the page is not proof of this course''s page (COURSE_IDENTITY_UNRESOLVED)']$n6$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure);
begin
  if strpos(d, 'printed_other_code') = 0 or strpos(d, 'when ev.printed_other and not ev.code_proved then') = 0
     or strpos(d, 'r.route = ''fields_v1''') = 0 or strpos(d, '''printed_code'', v.page_code') = 0 then
    raise exception 's2118 read-back: the course page check does not read the printed code'; end if;
  if strpos(d, 'when ev.search_result then') = 0 or strpos(d, 'when ev.search_result then') > strpos(d, 'when ev.domestic_page then') then
    raise exception 's2118 read-back: the search-result rule is not straight after the other-provider rule'; end if;
  if strpos(d, 'when ev.printed_other and not ev.code_proved then') > strpos(d, 'when ev.proved then') then
    raise exception 's2118 read-back: the printed-code rule is not ahead of identity_proof'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2118 read-back: build drift is not empty'; end if;
end $rb$;
