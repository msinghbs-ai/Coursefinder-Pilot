-- CF-247 s2118 a title proof does not pass a course page whose own printed code is another course's (COORD (S2-COORD) release 102 §3), rolled back.
-- Shapes are taken from the live store, none named:
--   (1) every bound, read page with a title proof whose newest fields reading prints another active course's code as its own and none of this
--       course's codes: the check no longer passes it as identity_proof; at least one is refused by the new rule printed_other_code, and its
--       answer names the code;
--   (2) the twin: a bound page whose newest reading prints this course's own code: never printed_other_code;
--   (3) the same page as (1) with a code proof (p_identity cricos_code): never printed_other_code, so code and human proofs are unchanged;
--   (4) a bound, read page with a title proof and no fields reading: never printed_other_code (today's order);
--   (5) on a sample of bound, read pages with a reading, printed_other_code is given only where the page's own printed code is another active
--       course's, none it prints is this course's, and the proof is a title proof.
--   (6) release 106 §3: a bound page that passes, given as an own-site search address whose query carries the course's own code among other
--       words, is refused by search_result whatever its proof (a code proof included); the same address without that query, or with a
--       parameter whose whole value is the code (a course-detail address), is never search_result.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r record; v jsonb; n_hit int := 0; n_rule int := 0; n_twin int := 0; n_code int := 0; n_none int := 0; n_s int := 0; n_q int := 0; bad text;
begin
  -- (1) and (3)
  for r in
    select g.course_id, coalesce(nullif(g.candidates->>'final_url', ''), g.url) url, g.url bound_url, g.identity_basis,
           coalesce(nullif(g.candidates->>'page_title', ''), g.candidates->>'h1') title, rr.output->>'cricos' pc
      from pipeline.coverage_course_pages g
      cross join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = g.evidence_id and x.route = 'fields_v1' and x.status = 'ok'
                            and jsonb_typeof(x.output->'cricos_codes') = 'array' order by x.recorded_at desc limit 1) rr
     where g.status = 'bound' and g.read_status = 'read' and g.evidence_id is not null
       and g.identity_basis in ('exact_title', 'adapter_title', 'title_level', 'degree_name', 'field_award', 'host_page')
       and nullif(btrim(rr.output->>'cricos'), '') is not null
       and exists (select 1 from catalogue.courses o where upper(o.course_code) = upper(btrim(rr.output->>'cricos')) and o.id <> g.course_id and o.lifecycle_status = 'active')
       and not exists (select 1 from (select co.course_code v from catalogue.courses co where co.id = g.course_id
                                      union all select i.identifier from catalogue.course_identifiers i where i.course_id = g.course_id) o
                        where o.v is not null and (upper(btrim(o.v)) = upper(btrim(rr.output->>'cricos'))
                               or upper(btrim(o.v)) in (select upper(btrim(x)) from jsonb_array_elements_text(rr.output->'cricos_codes') x)))
       and g.url = coalesce(nullif(g.candidates->>'final_url', ''), g.url)
       and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = g.course_id)
       -- a link a person reviewed is a human proof, which the printed code does not overturn
       and not exists (select 1 from catalogue.course_links l join pipeline.sources so on so.id = l.source_id
                        where l.course_id = g.course_id and l.url = g.url and l.link_type = 'official_course' and l.status = 'active'
                          and so.source_type in ('layer4_human_review', 'manual_entry'))
     order by g.read_at desc nulls last limit 25  -- fixed: test sample size
  loop
    n_hit := n_hit + 1;
    v := security.course_page_check_v1(r.course_id, r.url, r.title, r.identity_basis);
    -- the approved earlier passes (own code in the address or title, a nested award or shared-page exception) stay; identity_proof does not
    if v->>'rule' = 'identity_proof' then raise exception '(1) a title proof still passes a page printing another course''s code: % % %', r.course_id, r.url, v; end if;
    if v->>'rule' = 'printed_other_code' then
      n_rule := n_rule + 1;
      if upper(v->'checks'->>'printed_code') is distinct from upper(btrim(r.pc)) or (v->'checks'->>'printed_other')::boolean is not true
         or strpos(v->>'reason', upper(btrim(r.pc))) = 0 then
        raise exception '(1) the refusal does not name the printed code: % %', r.pc, v; end if;
      v := security.course_page_check_v1(r.course_id, r.url, r.title, 'cricos_code');
      n_code := n_code + 1;
      if v->>'rule' = 'printed_other_code' then raise exception '(3) a code proof was overturned by the printed code: % %', r.course_id, v; end if;
    end if;
  end loop;
  if n_hit = 0 then raise exception 'test setup: no bound title-proved page printing another course''s code'; end if;
  if n_rule = 0 then raise exception '(1) no page was refused by printed_other_code (% shapes)', n_hit; end if;

  -- (2) the twin: the page prints this course's own code
  for r in
    select g.course_id, g.url, g.identity_basis, coalesce(nullif(g.candidates->>'page_title', ''), g.candidates->>'h1') title
      from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
      cross join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = g.evidence_id and x.route = 'fields_v1' and x.status = 'ok'
                            and jsonb_typeof(x.output->'cricos_codes') = 'array' order by x.recorded_at desc limit 1) rr
     where g.status = 'bound' and g.read_status = 'read' and g.identity_basis in ('exact_title', 'adapter_title', 'title_level', 'degree_name')
       and upper(btrim(rr.output->>'cricos')) = upper(btrim(c.course_code))
     order by g.read_at desc nulls last limit 10  -- fixed: test sample size
  loop
    n_twin := n_twin + 1;
    v := security.course_page_check_v1(r.course_id, r.url, r.title, r.identity_basis);
    if v->>'rule' = 'printed_other_code' then raise exception '(2) a page printing the course''s own code was refused: % %', r.course_id, v; end if;
  end loop;
  if n_twin = 0 then raise exception 'test setup: no bound page printing its own code'; end if;

  -- (4) no fields reading
  for r in
    select g.course_id, g.url, g.identity_basis, coalesce(nullif(g.candidates->>'page_title', ''), g.candidates->>'h1') title
      from pipeline.coverage_course_pages g
     where g.status = 'bound' and g.read_status = 'read' and g.identity_basis = 'exact_title'
       and not exists (select 1 from pipeline.reader_job_results x where x.evidence_id = g.evidence_id and x.route = 'fields_v1')
     order by g.read_at desc nulls last limit 10  -- fixed: test sample size
  loop
    n_none := n_none + 1;
    v := security.course_page_check_v1(r.course_id, r.url, r.title, r.identity_basis);
    if v->>'rule' = 'printed_other_code' then raise exception '(4) a page with no reading was refused by the printed code: % %', r.course_id, v; end if;
  end loop;
  if n_none = 0 then raise exception 'test setup: no bound title-proved page without a fields reading'; end if;

  -- (5) printed_other_code only where its three conditions hold
  for r in
    select g.course_id, g.url, g.identity_basis, coalesce(nullif(g.candidates->>'page_title', ''), g.candidates->>'h1') title, rr.output o
      from pipeline.coverage_course_pages g
      cross join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = g.evidence_id and x.route = 'fields_v1' and x.status = 'ok'
                            and jsonb_typeof(x.output->'cricos_codes') = 'array' order by x.recorded_at desc limit 1) rr
     where g.status = 'bound' and g.read_status = 'read' and g.evidence_id is not null
     order by g.read_at desc nulls last limit 60  -- fixed: test sample size
  loop
    n_s := n_s + 1;
    v := security.course_page_check_v1(r.course_id, r.url, r.title, r.identity_basis);
    if v->>'rule' = 'printed_other_code' and (
         r.identity_basis in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual')
         or nullif(btrim(r.o->>'cricos'), '') is null
         or not exists (select 1 from catalogue.courses o where upper(o.course_code) = upper(btrim(r.o->>'cricos')) and o.id <> r.course_id and o.lifecycle_status = 'active')
         or exists (select 1 from catalogue.courses co where co.id = r.course_id and co.course_code is not null
                      and upper(btrim(co.course_code)) in (select upper(btrim(x)) from jsonb_array_elements_text(r.o->'cricos_codes') x))) then
      raise exception '(5) printed_other_code without its conditions: % % %', r.course_id, r.identity_basis, v; end if;
  end loop;
  if n_s = 0 then raise exception 'test setup: no bound page with a fields reading'; end if;

  -- (6) a search or listing result that echoes the course's code is never an identity proof
  for r in
    select g.course_id, g.url, g.identity_basis, coalesce(nullif(g.candidates->>'page_title', ''), g.candidates->>'h1') title, c.course_code
      from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
     where g.status = 'bound' and g.evidence_id is not null and strpos(g.url, '?') = 0 and strpos(g.url, '#') = 0 and c.course_code ~ '[A-Za-z]' and c.course_code ~ '[0-9]'
     order by g.bound_at desc nulls last limit 20  -- fixed: test sample size
  loop
    v := security.course_page_check_v1(r.course_id, r.url, r.title, 'cricos_code');
    continue when v->>'verdict' is distinct from 'pass';
    n_q := n_q + 1;
    v := security.course_page_check_v1(r.course_id, r.url || '?q=' || r.course_code || '%20x&type=search', r.title, 'cricos_code');
    if v->>'rule' is distinct from 'search_result' or v->>'verdict' is distinct from 'refuse' then
      raise exception '(6) a search address carrying the course''s own code was not refused: % %', r.course_id, v; end if;
    -- QA HOLD 21 Dec 16:22: the address alone decides, independently of the query value
    v := security.course_page_check_v1(r.course_id, r.url || '?type=search', r.title, 'cricos_code');
    if v->>'rule' is distinct from 'search_result' or v->>'verdict' is distinct from 'refuse' then
      raise exception '(6) a results-list role parameter (?type=search) was not refused: % %', r.course_id, v; end if;
    v := security.course_page_check_v1(r.course_id, substring(r.url from '^(https?://[^/?#]+)') || '/courses/results', r.title, 'cricos_code');
    if v->>'rule' is distinct from 'search_result' or v->>'verdict' is distinct from 'refuse' then
      raise exception '(6) a result-list path with no query (/courses/results) was not refused: % %', r.course_id, v; end if;
    v := security.course_page_check_v1(r.course_id, substring(r.url from '^(https?://[^/?#]+)') || '/search?q=engineering', r.title, 'cricos_code');
    if v->>'rule' is distinct from 'search_result' or v->>'verdict' is distinct from 'refuse' then
      raise exception '(6) a search without the course''s code (/search?q=engineering) was not refused: % %', r.course_id, v; end if;
    v := security.course_page_check_v1(r.course_id, r.url || '?type=international', r.title, 'cricos_code');
    if v->>'rule' = 'search_result' then raise exception '(6) a parameter that declares no search or result list (?type=international) was refused as a search result: % %', r.course_id, v; end if;
    v := security.course_page_check_v1(r.course_id, substring(r.url from '^(https?://[^/?#]+)') || '/find/courses/' || lower(r.course_code), r.title, 'cricos_code');
    if v->>'rule' = 'search_result' then raise exception '(6) a course page inside a search-named folder (/find/courses/<code>) was refused as a search result: % %', r.course_id, v; end if;
    v := security.course_page_check_v1(r.course_id, r.url || '?code=' || r.course_code, r.title, 'cricos_code');
    if v->>'rule' = 'search_result' then raise exception '(6) a course-detail address whose parameter is the code itself was refused as a search result: % %', r.course_id, v; end if;
    -- QA HOLD 21 Dec 14:47: an exact-code search and a result list are refused; a course-detail address keeps its order
    v := security.course_page_check_v1(r.course_id, r.url || '?q=' || r.course_code, r.title, 'cricos_code');
    if v->>'rule' is distinct from 'search_result' or v->>'verdict' is distinct from 'refuse' then
      raise exception '(6) an exact-code search (?q=<code>) was not refused: % %', r.course_id, v; end if;
    v := security.course_page_check_v1(r.course_id, substring(r.url from '^(https?://[^/?#]+)') || '/search?q=' || r.course_code, r.title, 'cricos_code');
    if v->>'rule' is distinct from 'search_result' or v->>'verdict' is distinct from 'refuse' then
      raise exception '(6) an exact-code search on a search path (/search?q=<code>) was not refused: % %', r.course_id, v; end if;
    v := security.course_page_check_v1(r.course_id, substring(r.url from '^(https?://[^/?#]+)') || '/courses/results?code=' || r.course_code, r.title, 'cricos_code');
    if v->>'rule' is distinct from 'search_result' or v->>'verdict' is distinct from 'refuse' then
      raise exception '(6) a result list carrying the exact code was not refused: % %', r.course_id, v; end if;
    v := security.course_page_check_v1(r.course_id, substring(r.url from '^(https?://[^/?#]+)') || '/coursedetails?code=' || r.course_code, r.title, 'cricos_code');
    if v->>'rule' = 'search_result' then raise exception '(6) a course-detail address (/coursedetails?code=<code>) was refused as a search result: % %', r.course_id, v; end if;
  end loop;
  if n_q = 0 then raise exception 'test setup: no bound page that passes with a code proof'; end if;

  raise exception 'CF-DBTEST-PASSED s2118: % title-proved pages printing another course''s code no longer pass (% refused by printed_other_code; their code proofs unchanged: %); % own-code twins, % pages with no reading and % sampled pages keep their order; % search addresses refused',
    n_hit, n_rule, n_code, n_twin, n_none, n_s, n_q;
end $t$;
