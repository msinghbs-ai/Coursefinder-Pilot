-- CF-247 s2091 intake test cases matched one to one (Engine-ReaderGateMaintenance; S3-Build QA-1 21 Dec 2026 00:09 on s2090 line 28), rolled back.
--   (1) security.jsonb_rows_contain_match_v1: overlapping expectations cannot share one row; a distinct assignment is found in any order,
--       including where taking rows in order would fail; duplicates need distinct rows; empty and non-array input.
--   (2) The cases baseline on a finished fields_v1 job chosen at run time (an ok intake result with two or more read rows of distinct dates whose
--       page and row proofs pass): the same row expected twice (the count equals the read count) is refused with its reason; the distinct rows
--       in reverse order pass the module.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_pid uuid; v_job uuid; v_ev uuid; v_out jsonb; v_ver int; r jsonb; v_dates jsonb;
begin
  -- (1) the matching
  if security.jsonb_rows_contain_match_v1('[{"term":"T1"},{"term":"T1","date":"2027-02-01"}]', '[{"term":"T1","date":"2027-02-01"},{"term":"T2","date":"2027-07-01"}]') then
    raise exception 'overlapping expectations shared one row'; end if;
  if not security.jsonb_rows_contain_match_v1('[{"term":"T2"},{"term":"T1","date":"2027-02-01"}]', '[{"term":"T1","date":"2027-02-01"},{"term":"T2","date":"2027-07-01"}]')
     or not security.jsonb_rows_contain_match_v1('[{"term":"T2"},{"term":"T1","date":"2027-02-01"}]', '[{"term":"T2","date":"2027-07-01"},{"term":"T1","date":"2027-02-01"}]') then
    raise exception 'shuffled distinct rows did not pass'; end if;
  if not security.jsonb_rows_contain_match_v1('[{"a":1},{"a":1,"b":2}]', '[{"a":1,"b":2},{"a":1,"c":3}]') then
    raise exception 'a one-to-one assignment that taking rows in order misses was not found'; end if;
  if security.jsonb_rows_contain_match_v1('[{"a":1},{"a":1}]', '[{"a":1}]') or not security.jsonb_rows_contain_match_v1('[{"a":1},{"a":1}]', '[{"a":1,"x":1},{"a":1,"x":2}]') then
    raise exception 'duplicate expectations are not given distinct rows'; end if;
  if not security.jsonb_rows_contain_match_v1('[]', '[]') or security.jsonb_rows_contain_match_v1(null, '[]') or security.jsonb_rows_contain_match_v1('[{"a":1}]', '{"a":1}') then
    raise exception 'empty or non-array input'; end if;

  -- (2) an intake result with two to four read rows of distinct dates whose page and row proofs pass
  select x.job_id, x.evidence_id, x.output into v_job, v_ev, v_out
    from (select j0.* from pipeline.reader_jobs j0 where j0.route = 'fields_v1' and j0.state = 'done' and j0.created_at > now() - interval '14 days' order by j0.created_at desc limit 400) j
    join pipeline.reader_job_item_results x on x.job_id = j.id
   cross join lateral (select e from jsonb_array_elements(x.output -> 'd74_proof' -> 'rows') e where e ->> 'field' = 'intakes' limit 1) p(pr)
   where x.status = 'ok' and jsonb_typeof(x.output -> 'intakes') = 'array' and jsonb_array_length(x.output -> 'intakes') between 2 and 4
     and (select count(distinct i ->> 'date') from jsonb_array_elements(x.output -> 'intakes') i) = jsonb_array_length(x.output -> 'intakes')
     and (p.pr -> 'checks' ->> 'international_view') = 'true' and (p.pr -> 'checks' ->> 'domestic_view') = 'false'
     and not exists (select 1 from jsonb_each_text(coalesce(p.pr -> 'checks', '{}'::jsonb)) k
                      where (k.key in ('domestic_view', 'excluded', 'bands_differ', 'block_incomplete', 'year_disclaimer') and k.value <> 'false')
                         or (k.key not in ('domestic_view', 'excluded', 'bands_differ', 'block_incomplete', 'year_disclaimer') and k.value <> 'true'))
     and not exists (select 1 from jsonb_array_elements(p.pr -> 'rows') w where (w -> 'checks' ->> 'quote_on_page') <> 'true' or (w -> 'checks' ->> 'read_date') <> 'true' or (w -> 'checks' ->> 'target_year') <> 'true')
     and jsonb_array_length(p.pr -> 'rows') = jsonb_array_length(x.output -> 'intakes')
     and exists (select 1 from pipeline.evidence_artifacts e2 join pipeline.uni_adapter_mapping_versions v2 on v2.provider_id = pipeline.evidence_provider_v1(e2.entity_id, e2.metadata, e2.id) and v2.state in ('qualified', 'active') where e2.id = x.evidence_id)
   order by j.created_at desc limit 1;
  if v_job is null then raise exception 'test setup: no intake result with two or more distinct rows and passing proofs'; end if;
  select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) into v_pid from pipeline.evidence_artifacts e where e.id = v_ev;
  select v.version into v_ver from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_pid and v.state in ('qualified', 'active') order by v.version desc limit 1;
  if v_ver is null then raise exception 'test setup: the university has no qualified or active version'; end if;

  -- the first read row expected as many times as rows are read: the count matches, but one read row cannot meet two expectations
  perform security.mapping_qualify_case_set_v1(v_pid, v_ver, 'intakes', v_ev,
            (select jsonb_agg(jsonb_build_object('date', v_out -> 'intakes' -> 0 ->> 'date')) from jsonb_array_elements(v_out -> 'intakes')), false,
            's2091 test: one read row expected for every row');
  r := security.uni_adapter_mapping_qualify_v2(v_pid, v_ver, v_job, 's2091 test', 'cases');
  if (r -> 'modules' -> 'intakes' ->> 'passed')::boolean or r -> 'modules' -> 'intakes' -> 'results' -> 0 ->> 'why' <> 'an expected row is not read' then
    raise exception 'overlapping intake case: %', r; end if;

  -- the distinct rows, in reverse order: passes
  select jsonb_agg(jsonb_build_object('date', i ->> 'date') order by n desc) into v_dates from jsonb_array_elements(v_out -> 'intakes') with ordinality t(i, n);
  perform security.mapping_qualify_case_set_v1(v_pid, v_ver, 'intakes', v_ev, v_dates, false, 's2091 test: the rows the page prints, reversed');
  r := security.uni_adapter_mapping_qualify_v2(v_pid, v_ver, v_job, 's2091 test', 'cases');
  if not (r -> 'modules' -> 'intakes' ->> 'passed')::boolean then raise exception 'shuffled distinct intake case: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2091: one-to-one matching refuses shared rows and finds distinct ones in any order; the cases baseline refuses an overlapping intake case and passes the distinct rows reversed';
end $t$;
