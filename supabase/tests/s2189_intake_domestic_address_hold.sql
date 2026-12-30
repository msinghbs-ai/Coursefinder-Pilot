-- Guards: CF-247 s2189 Untether-Core, the start writer's domestic address hold (COORD-S1 release 495 §4). Run after its migration in one transaction, then rolled back.
--   The start writer runs once on the stored readings of job 08495e2d (291825ceb4f1, 103 pages that read intakes, 12 of them at an address the university's own all.domestic_view_patterns name).
--   (A) every start held `audience_domestic_view` comes from a course whose read copy is a domestic address; (B) no start of a course read only at a domestic address is admitted, confirmed
--   or written month-only; (C) at least one such start is held by that name (the case is real); (D) no course read only at an international address is held by that name, and the writer
--   still gives its other outcomes for them; (E) the university's domestic patterns are configuration (the rule row exists), and a university with none holds nothing by this rule.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_job uuid; v_prov uuid; r jsonb; v_dom uuid[]; v_int uuid[]; v_bad text; n_dom int; n_other int; n_int_rows int;
begin
  select j.id into v_job from pipeline.reader_jobs j where j.id::text like '08495e2d%';
  if v_job is null then raise exception 's2189 domestic hold: job 08495e2d is not stored'; end if;
  -- the courses whose read copy in this job is at a domestic address, and those whose read copy is not
  with q as (select g.course_id, c.provider_id, security.d74_domestic_course_url_v2(c.provider_id, e.source_url) dom
               from pipeline.reader_job_item_results res
               join pipeline.evidence_artifacts e on e.id = res.evidence_id
               join pipeline.coverage_course_pages g on g.evidence_id = res.evidence_id and g.status = 'bound'
               join catalogue.courses c on c.id = g.course_id
              where res.job_id = v_job and res.status = 'ok' and res.output->>'intake_status' = 'read')
  select array_agg(distinct course_id) filter (where dom), array_agg(distinct course_id) filter (where not dom), min(provider_id::text)::uuid
    into v_dom, v_int, v_prov from q;
  v_dom := array(select x from unnest(coalesce(v_dom, '{}'::uuid[])) x where not x = any (coalesce(v_int, '{}'::uuid[])));
  v_int := array(select x from unnest(coalesce(v_int, '{}'::uuid[])) x where not x = any (v_dom));
  if cardinality(v_dom) = 0 then raise exception 's2189 domestic hold: no course of job 08495e2d is read at a domestic address (the case is gone)'; end if;
  -- (E) configuration, not code
  if jsonb_typeof(security.reader_rule_v1(v_prov, 'all', 'domestic_view_patterns', null)) is distinct from 'array' then
    raise exception 's2189 domestic hold (E): the university has no all.domestic_view_patterns rule'; end if;
  if exists (select 1 from catalogue.providers p where p.id <> v_prov and security.reader_rule_v1(p.id, 'all', 'domestic_view_patterns', null) is null
               and security.d74_domestic_course_url_v2(p.id, 'https://example.invalid/courses/any') limit 1) then
    raise exception 's2189 domestic hold (E): a university with no domestic pattern names an address domestic'; end if;
  r := security.reader_job_admit_intakes_v1(v_job, null);
  -- (A)
  select string_agg(x->>'course_id', ', ') into v_bad from jsonb_array_elements(r->'rows') x
   where x->>'reason' = 'audience_domestic_view' and not ((x->>'course_id')::uuid = any (v_dom));
  if v_bad is not null then raise exception 's2189 domestic hold (A): held by the domestic rule though read at an international address: %', v_bad; end if;
  -- (B)
  select string_agg((x->>'course_id') || ':' || (x->>'outcome'), ', ') into v_bad from jsonb_array_elements(r->'rows') x
   where (x->>'course_id')::uuid = any (v_dom) and x->>'outcome' in ('admitted', 'unchanged', 'month_only');
  if v_bad is not null then raise exception 's2189 domestic hold (B): a start read at a domestic address went on: %', v_bad; end if;
  -- (C)
  select count(*) into n_dom from jsonb_array_elements(r->'rows') x where x->>'reason' = 'audience_domestic_view';
  if n_dom = 0 then raise exception 's2189 domestic hold (C): no start is held by the domestic rule; counts %', r->'counts'; end if;
  -- (D)
  select count(*), count(*) filter (where x->>'reason' = 'audience_domestic_view') into n_int_rows, n_other
    from jsonb_array_elements(r->'rows') x where (x->>'course_id')::uuid = any (v_int);
  if n_other > 0 then raise exception 's2189 domestic hold (D): % starts of internationally read courses are held by the domestic rule', n_other; end if;
  if n_int_rows = 0 then raise exception 's2189 domestic hold (D): the writer gave no outcome for the internationally read courses'; end if;
  raise exception 'CF-DBTEST-PASSED s2189 domestic hold: courses read at a domestic address %, at an international address %; starts held audience_domestic_view %; starts of internationally read courses % (none held by the rule); counts %',
    cardinality(v_dom), cardinality(v_int), n_dom, n_int_rows, r->'counts';
end $t$;
