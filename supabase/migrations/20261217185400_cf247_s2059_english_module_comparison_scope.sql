-- CF-247 s2059 Engine-EnglishModuleComparisonScope (Platform Admin approval by name, relayed by COORD-S1 release 37, admin #3762).
-- English module qualification (security.engine_module_qualify_v1) counted every admitted English receipt of the university as a case, whatever
-- page it came from. A module reads one evidence role: a policy mapping (page_text_v1) reads the pages it names; a course-page module (fields_v1)
-- reads the course's own page. Receipts from the other role can never be observed, so coverage fell to 0 (109 of 119 comparisons, 20 universities).
--   * security.english_case_route_v1(provider, case, mapping, route) gives null for a case the module can read, else the reason it is out of route:
--       evidence role: own host and either the page the job's route reads (page_text_v1: evidence named in the mapping's english.evidence;
--                      fields_v1: the course's own active official page, security.d74_same_course_page_v1) or a configured companion page
--                      (english.companion_pages, read with the mapping under test);
--       reporting year: the admitted requirement row is valid in security.d74_reporting_year_v1();
--       audience: the course is registered on CRICOS (offered to international students).
--   * Out-of-route cases are listed in the details with verdict 'out_of_route' and their reason, counted as 'out_of_route', and kept out of cases,
--     coverage and agreement. Every in-route case stays in the denominator, read or not (a missing item still counts against coverage).
--   * The D56 minimums (mapping.compare_min_cases, the module's coverage and agreement settings) are unchanged. Nothing is activated: activation
--     stays the governed mapping_module_activate_service_v1 call. Other modules are unchanged.
-- Replaces: security.engine_module_qualify_v1(uuid,integer,uuid,text,text) (guarded edits)
-- Retires: nothing
create or replace function security.english_case_route_v1(p_provider uuid, c pipeline.module_comparison_cases, p_mapping jsonb, p_route text)
returns text language sql stable set search_path to '' as $f$
  with e as (select a.source_url from pipeline.evidence_artifacts a where a.id = c.evidence_id),
       r as (select x.valid_from, x.valid_to from catalogue.course_english_requirements x where x.id::text = c.subject_key),
       y as (select security.d74_reporting_year_v1() yr)
  select case
    when not exists (select from e where security.provider_page_host_v1(p_provider, e.source_url) = 'own') then 'other_evidence_role'
    when not (
         (p_route = 'page_text_v1' and exists (select from jsonb_array_elements(case when jsonb_typeof(p_mapping #> '{english,evidence}') = 'array'
                                                                                    then p_mapping #> '{english,evidence}' else '[]'::jsonb end) ev
                                               where ev ->> 'id' = c.evidence_id::text))
      or (p_route = 'fields_v1' and exists (select from e, catalogue.course_links l
                                            where l.course_id = (c.expected ->> 'course_id')::uuid and l.status = 'active'
                                              and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url)))
      or exists (select from e, jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'companion_pages', '[]'::jsonb)) = 'array'
                                                               then security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) p
                 where e.source_url ~ p)) then 'other_evidence_role'
    when exists (select from r, y where (r.valid_to is not null and r.valid_to < make_date(y.yr, 1, 1)) or (r.valid_from is not null and r.valid_from > make_date(y.yr, 12, 31)))
      then 'not_reporting_year'
    when not exists (select from catalogue.course_registrations cr where cr.course_id = (c.expected ->> 'course_id')::uuid and lower(cr.scheme) = 'cricos')
      then 'audience_not_applicable'
  end
$f$;
comment on function security.english_case_route_v1(uuid, pipeline.module_comparison_cases, jsonb, text) is
  'CF-247 s2059: null when the English module under test can read this admitted case (evidence role of the job route, reporting year, international audience), else why it is out of route.';

do $g$
declare d text; n int;
  a1 text := $o$saved integer; v_source_reason text;$o$;
  b1 text := $o$saved integer; v_source_reason text; v_route text; v_out int:=0;  /* CF-247 s2059 */$o$;
  a2 text := $o$x.module=p_module order by x.subject_key,x.evidence_id loop
    total:=total+1;$o$;
  b2 text := $o$x.module=p_module order by x.subject_key,x.evidence_id loop
    /* CF-247 s2059: an English case the module cannot read (other evidence role, year or audience) is out of route, not missing */
    if p_module='english' then
      v_route:=security.english_case_route_v1(p_provider,c,m.mapping,j.route);
      if v_route is not null then
        v_out:=v_out+1;
        details:=details||jsonb_build_object('case_id',c.id,'evidence',c.evidence_id,'receipt',c.receipt_id,'observed',null,
          'comparison',jsonb_build_object('verdict','out_of_route','reason',v_route));
        continue;
      end if;
    end if;
    total:=total+1;$o$;
  a3 text := $o$'cases',total,'compared',attempted,$o$;
  b3 text := $o$'cases',total,'out_of_route',v_out,'compared',attempted,$o$;
begin
  d := pg_get_functiondef('security.engine_module_qualify_v1(uuid,integer,uuid,text,text)'::regprocedure);
  if md5(d) <> '22da1a10ec53d45b66a87a9a818ce32a' then raise exception 's2059: engine_module_qualify_v1 is not the expected body (md5 %)', md5(d); end if;
  select count(*) into n from unnest(array[a1, a2, a3]) a(x) where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 3 then raise exception 's2059: anchors found once: % of 3', n; end if;
  d := replace(d, a1, b1); d := replace(d, a2, b2); d := replace(d, a3, b3);
  execute d;
end $g$;
