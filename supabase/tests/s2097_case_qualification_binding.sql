-- CF-247 s2097 case qualification bound to its exact scope (COORD-S1 release 89 item 3), rolled back. A finished fields_v1 job on the intended
-- reader build is picked at run time; its two bound-page results are set to a known shape inside the transaction (fixture), so the matching is
-- deterministic. Checks:
--   (1) a job that did not read the version is refused; a job on another reader build is refused;
--   (2) positives alone never pass (a must-be-empty case is needed);
--   (3) a cross-scope case (evidence not in the job) and a stale case (another module digest) do not match;
--   (4) an empty proof map never passes;
--   (5) a fee case that omits the period and year the draft declares does not match;
--   (6) one positive and one must-be-empty case, both bound: a draft passes, a qualified successor version is saved with its module result and no
--       existing module row, and the active mapping is unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_job uuid; v_pid uuid; v_ver int; v_draft int; v_e1 uuid; v_e2 uuid; v_other uuid; r jsonb; v_active int; v_map jsonb; v_build text;
begin
  v_build := security.reader_build_intended_v1()->>'build';
  select j.id, (mm->>'provider_id')::uuid, (mm->>'mapping_version')::int into v_job, v_pid, v_ver
    from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id
    cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mm
   where j.route = 'fields_v1' and j.state = 'done' and j.reader_build = v_build and pg_input_is_valid(mm->>'mapping_version', 'integer')
     and (select count(distinct x.evidence_id) from pipeline.reader_job_item_results x
            join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
            join catalogue.courses co on co.id = g.course_id and co.provider_id = (mm->>'provider_id')::uuid
           where x.job_id = j.id and x.status = 'ok') >= 2
   order by j.finished_at desc limit 1;
  if v_job is null then raise exception 'test setup: no finished job on the intended build with two bound results'; end if;
  select x.evidence_id into v_e1 from pipeline.reader_job_item_results x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
    join catalogue.courses co on co.id = g.course_id and co.provider_id = v_pid where x.job_id = v_job and x.status = 'ok' order by x.evidence_id limit 1;
  select x.evidence_id into v_e2 from pipeline.reader_job_item_results x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
    join catalogue.courses co on co.id = g.course_id and co.provider_id = v_pid where x.job_id = v_job and x.status = 'ok' and x.evidence_id <> v_e1 order by x.evidence_id limit 1;
  select e.id into v_other from pipeline.evidence_artifacts e where not exists (select 1 from pipeline.reader_job_items ji where ji.job_id = v_job and ji.evidence_id = e.id) order by e.id limit 1;
  select mms.active_version into v_active from pipeline.mapping_module_state mms where mms.provider_id = v_pid and mms.module = 'fees';

  -- fixture: a draft of the job's mapping that declares a fee period and a year context; the job is made to name it; known results
  select v.mapping into v_map from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_pid and v.version = v_ver;
  v_map := v_map || jsonb_build_object('fee', coalesce(case when jsonb_typeof(v_map->'fee') = 'object' then v_map->'fee' end, '{}'::jsonb) || jsonb_build_object('period', 'year'),
                                       'year_context', coalesce(v_map->'year_context', '[]'::jsonb));
  v_draft := (security.uni_adapter_mapping_save_v1(v_pid, v_map, 'draft', null, 's2097 test draft', 's2097 test')->>'version')::int;
  -- CF-247 s2100: the job names the draft with the draft's own digest (a differing manifest digest is refused)
  update pipeline.reader_job_manifests set mappings = (select jsonb_agg(case when mm->>'provider_id' = v_pid::text
                                                                          then mm || jsonb_build_object('mapping_version', v_draft, 'mapping_sha256', encode(sha256(convert_to(v_map::text, 'UTF8')), 'hex'))
                                                                          else mm end)
                                                         from jsonb_array_elements(mappings) mm) where job_id = v_job;
  update pipeline.reader_job_results r set output = r.output || jsonb_build_object('fee', jsonb_build_object('amount', 1234, 'year', '2027'), 'fee_period', 'year',
         'd74_proof', jsonb_build_object('rows', jsonb_build_array(jsonb_build_object('field', 'fees', 'checks', jsonb_build_object('quote_on_page', true)))))
    from pipeline.reader_job_items i where i.job_id = v_job and i.evidence_id = v_e1
     and r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version;
  update pipeline.reader_job_results r set output = r.output || jsonb_build_object('fee', null)
    from pipeline.reader_job_items i where i.job_id = v_job and i.evidence_id = v_e2
     and r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version;

  -- (1) the job did not read the original version (it now names the draft); another reader build is refused
  begin
    perform security.uni_adapter_mapping_qualify_cases_v1(v_pid, v_ver, v_job, 's2097 test');
    raise exception 'a job that did not read the version was accepted';
  exception when sqlstate '22023' then null;
  end;
  update pipeline.reader_jobs set reader_build = '000000000000' where id = v_job;
  begin
    perform security.uni_adapter_mapping_qualify_cases_v1(v_pid, v_draft, v_job, 's2097 test');
    raise exception 'a job on another reader build was accepted';
  exception when sqlstate '22023' then null;
  end;
  update pipeline.reader_jobs set reader_build = v_build where id = v_job;

  -- (2) positives alone never pass
  perform security.mapping_qualify_case_set_v1(v_pid, v_draft, 'fees', v_e1, '{"amount": 1234, "period": "year", "year": "2027"}'::jsonb, false, 's2097 positive case');
  r := security.uni_adapter_mapping_qualify_cases_v1(v_pid, v_draft, v_job, 's2097 test');
  if (r->'modules'->'fees'->>'passed')::boolean or (r->'modules'->'fees'->>'matched')::int <> 1 then raise exception 'positives alone passed: %', r->'modules'; end if;

  -- (3) cross-scope and stale cases do not match
  perform security.mapping_qualify_case_set_v1(v_pid, v_draft, 'fees', v_other, null, true, 's2097 cross-scope case');
  update pipeline.mapping_qualify_cases set mapping_module_sha256 = 'stale' where provider_id = v_pid and version = v_draft and evidence_id = v_e1;
  r := security.uni_adapter_mapping_qualify_cases_v1(v_pid, v_draft, v_job, 's2097 test');
  if (r->'modules'->'fees'->>'passed')::boolean
     or not exists (select 1 from jsonb_array_elements(r->'modules'->'fees'->'results') x where x->>'why' like 'cross-scope%')
     or not exists (select 1 from jsonb_array_elements(r->'modules'->'fees'->'results') x where x->>'why' like 'stale%') then
    raise exception 'cross-scope or stale cases matched: %', r->'modules'; end if;
  delete from pipeline.mapping_qualify_cases where provider_id = v_pid and version = v_draft and evidence_id = v_other;  -- rolled back
  update pipeline.mapping_qualify_cases set mapping_module_sha256 = security.mapping_module_digest_v1(v_pid, v_draft, 'fees') where provider_id = v_pid and version = v_draft;

  -- (4) an empty proof map never passes
  perform security.mapping_qualify_case_set_v1(v_pid, v_draft, 'fees', v_e2, null, true, 's2097 must-be-empty case');
  update pipeline.reader_job_results r set output = jsonb_set(r.output, '{d74_proof,rows,0,checks}', '{}'::jsonb)
    from pipeline.reader_job_items i where i.job_id = v_job and i.evidence_id = v_e1
     and r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version;
  r := security.uni_adapter_mapping_qualify_cases_v1(v_pid, v_draft, v_job, 's2097 test');
  if (r->'modules'->'fees'->>'passed')::boolean or not exists (select 1 from jsonb_array_elements(r->'modules'->'fees'->'results') x where x->>'why' like 'empty proof checks%') then
    raise exception 'an empty proof map passed: %', r->'modules'; end if;
  update pipeline.reader_job_results r set output = jsonb_set(r.output, '{d74_proof,rows,0,checks}', '{"quote_on_page": true}'::jsonb)
    from pipeline.reader_job_items i where i.job_id = v_job and i.evidence_id = v_e1
     and r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version;

  -- (5) a fee case without the declared period and year does not match
  perform security.mapping_qualify_case_set_v1(v_pid, v_draft, 'fees', v_e1, '{"amount": 1234}'::jsonb, false, 's2097 positive case without period');
  r := security.uni_adapter_mapping_qualify_cases_v1(v_pid, v_draft, v_job, 's2097 test');
  if (r->'modules'->'fees'->>'passed')::boolean or not exists (select 1 from jsonb_array_elements(r->'modules'->'fees'->'results') x where x->>'why' like 'the case does not state the period and year%') then
    raise exception 'a case without the declared period and year matched: %', r->'modules'; end if;

  -- (6) bound positive and must-be-empty: a qualified successor with its module result; the active mapping unchanged
  perform security.mapping_qualify_case_set_v1(v_pid, v_draft, 'fees', v_e1, '{"amount": 1234, "period": "year", "year": "2027"}'::jsonb, false, 's2097 positive case');
  r := security.uni_adapter_mapping_qualify_cases_v1(v_pid, v_draft, v_job, 's2097 test');
  if not (r->'modules'->'fees'->>'passed')::boolean or r->'saved'->>'successor_version' is null then raise exception 'a bound draft did not qualify: %', r; end if;
  if not exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_pid and v.version = (r->'saved'->>'successor_version')::int and v.state = 'qualified')
     or not exists (select 1 from pipeline.mapping_module_qualifications q where q.provider_id = v_pid and q.version = (r->'saved'->>'successor_version')::int and q.module = 'fees' and q.baseline = 'cases') then
    raise exception 'the successor or its module result was not saved: %', r->'saved'; end if;
  if (select mms.active_version from pipeline.mapping_module_state mms where mms.provider_id = v_pid and mms.module = 'fees') is distinct from v_active then
    raise exception 'the active mapping changed before activation'; end if;
  if r->'modules'->'fees'->'binding'->>'module_digest' is null or r->'modules'->'fees'->'binding'->>'reader_build' is distinct from v_build then
    raise exception 'the binding is not recorded: %', r->'modules'->'fees'->'binding'; end if;

  raise exception 'CF-DBTEST-PASSED s2097: version and build bound; positives alone, cross-scope, stale, empty proof and undeclared period refused; a bound draft qualifies as a successor; active kept';
end $t$;
