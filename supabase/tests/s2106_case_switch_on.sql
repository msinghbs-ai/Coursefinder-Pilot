-- CF-247 s2106 case switch-on, fee audience keys and scope identity (COORD-S1 release 94 §1; S3-Build QA-9 21 Dec 06:10), rolled back.
-- The Charles Sturt cases qualification of release 94 §1 is found by its job id prefix (24a16429); the release 93 jobs by theirs (UNSW v25
-- fees 2ac032b8, Melbourne v59 fees 1cf4bae3, UTS v32 849890a3). Every negative is planted inside a sub-block that is rolled back.
--   (1) the qualification as saved switches on: the check applies with no reason and the switch-on activates that version;
--   (2) refusals, each leaving the active version as it was: a failed case set, one unmatched case, another build, an intakes-only pass, a
--       binding to another job, a digest that is not the version's own, a qualification saved before the build confirmation, positives or
--       must-be-empty cases below the settings, a changed case set, and a stored result that no longer passes today's rules;
--   (3) each required fee flag removed, null, a string or reversed (separately) fails the case verdict;
--   (4) scope: every case page of the four jobs stays in scope; a page bound to one course whose stored copy names another is out of scope;
--       an inactive binding counts as no binding;
--   (5) QA-9 on s2104: UTS v32 intakes pass and save for the intakes module; its fees cases 1bb415c8 and 8688e1e4 are refused as non-job items
--       and no fees qualification is saved.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare q pipeline.mapping_module_qualifications%rowtype; pv uuid; ver int; src int; jb uuid; bld text; conf timestamptz; prev int; r jsonb; s jsonb;
        ev uuid; k text; mu text; n_ok int := 0; got text; other_course uuid; ident uuid; a boolean; b boolean;
        jb3 uuid; pv3 uuid; vv3 int; n_q int;
begin
  -- the Charles Sturt cases qualification
  select x.* into q from pipeline.mapping_module_qualifications x
   where x.baseline = 'cases' and x.module = 'fees' and x.job_id::text like '24a16429%' order by x.saved_at desc, x.id desc limit 1;
  if q.id is null then raise exception 'test setup: the release 94 §1 cases qualification was not found'; end if;
  pv := q.provider_id; ver := q.version; jb := q.job_id; src := (q.result #>> '{modules,fees,binding,version}')::int;
  bld := security.reader_build_intended_v1()->>'build';
  select c.confirmed_at into conf from pipeline.reader_build_confirmations c where c.build = bld and c.superseded_at is null order by c.confirmed_at desc limit 1;
  select m.active_version into prev from pipeline.mapping_module_state m where m.provider_id = pv and m.module = 'fees';
  if q.reader_build is distinct from bld then raise exception 'test setup: the qualification is not on the intended build (% vs %)', q.reader_build, bld; end if;

  -- (1) it switches on as saved
  s := security.mapping_case_switch_v1(pv, 'fees', ver, bld, conf);
  if s->'applies' is distinct from 'true'::jsonb or s->>'why' is not null then raise exception '(1) the case check refused: %', s; end if;
  begin
    r := security.mapping_module_activate_service_v1(pv, 'fees', ver, 's2106 rolled-back test', 'coordination');
    if r->'activated' is distinct from 'true'::jsonb then raise exception '(1) the switch-on refused: %', r; end if;
    if (select m.active_version from pipeline.mapping_module_state m where m.provider_id = pv and m.module = 'fees') is distinct from ver then
      raise exception '(1) the version is not active after the switch-on'; end if;
    raise exception 's2106-undo';
  exception when raise_exception then if sqlerrm <> 's2106-undo' then raise; end if;
  end;

  -- (2) refusals: each planted change is rolled back; the switch-on refuses with its reason and the active version is unchanged
  foreach k in array array['failed_set', 'one_unmatched', 'other_build', 'intakes_only', 'other_job', 'digest', 'before_confirmation',
                           'min_positives', 'min_must_be_empty', 'case_set_changed', 'recheck'] loop
    begin
      if k = 'failed_set' then
        update pipeline.mapping_module_qualifications set result = jsonb_set(result, '{modules,fees,passed}', 'false'::jsonb) where id = q.id;
      elsif k = 'one_unmatched' then
        update pipeline.mapping_module_qualifications set result = jsonb_set(result, '{modules,fees,results,0,matched}', 'false'::jsonb) where id = q.id;
      elsif k = 'other_build' then
        insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
        values (pv, ver, 'fees', 'cases', jb, 'aaaaaaaaaaaa', q.settings_sha256,
                jsonb_set(jsonb_set(q.result, '{reader_build}', '"aaaaaaaaaaaa"'), '{modules,fees,binding,reader_build}', '"aaaaaaaaaaaa"'), 's2106 test');
      elsif k = 'intakes_only' then
        insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
        values (pv, ver, 'fees', 'cases', jb, q.reader_build, q.settings_sha256, jsonb_set(q.result, '{modules_passed}', '["intakes"]'), 's2106 test');
      elsif k = 'other_job' then
        update pipeline.mapping_module_qualifications set result = jsonb_set(result, '{modules,fees,binding,job}', to_jsonb(gen_random_uuid()::text)) where id = q.id;
      elsif k = 'digest' then
        update pipeline.mapping_module_qualifications set result = jsonb_set(result, '{modules,fees,binding,module_digest}', '"00000000000000000000000000000000"') where id = q.id;
      elsif k = 'before_confirmation' then
        update pipeline.mapping_module_qualifications set saved_at = conf - interval '1 minute' where id = q.id;
      elsif k = 'min_positives' then
        update pipeline.platform_toolset_settings set value = to_jsonb((q.result #>> '{modules,fees,positives}')::int + 1)
         where toolset_key = 'pipeline' and key = 'mapping.case_min_positives';
      elsif k = 'min_must_be_empty' then
        update pipeline.platform_toolset_settings set value = to_jsonb((q.result #>> '{modules,fees,must_be_empty}')::int + 1)
         where toolset_key = 'pipeline' and key = 'mapping.case_min_must_be_empty';
      elsif k = 'case_set_changed' then
        update pipeline.mapping_qualify_cases set must_be_empty = true, expected = null  -- a positive turned into a must-be-empty case
         where (provider_id, version, module, evidence_id) = (select c.provider_id, c.version, c.module, c.evidence_id from pipeline.mapping_qualify_cases c
                                                               where c.provider_id = pv and c.version = src and c.module = 'fees' and not c.must_be_empty order by c.evidence_id limit 1);
      elsif k = 'recheck' then
        update pipeline.reader_job_results x
           set output = jsonb_set(x.output, '{d74_proof,rows}',
                                  (select jsonb_agg(case when e->>'field' = 'fees' then e #- '{checks,international_view}' else e end)
                                     from jsonb_array_elements(x.output->'d74_proof'->'rows') e))
          from pipeline.reader_job_items i  -- the stored result the job item points at
         where i.job_id = jb and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok'
           and x.evidence_id = (select c.evidence_id from pipeline.mapping_qualify_cases c where c.provider_id = pv and c.version = src and c.module = 'fees'
                                   and not c.must_be_empty order by c.evidence_id limit 1);
      end if;
      r := security.mapping_module_activate_service_v1(pv, 'fees', ver, 's2106 rolled-back test', 'coordination');
      got := r->>'refused';
      if r->'activated' is distinct from 'false'::jsonb or got is null
         or not (got like case k when 'failed_set' then 'CASES_DID_NOT_PASS%' when 'one_unmatched' then 'CASE_NOT_MATCHED%' when 'other_build' then 'BOUND_TO_OTHER_BUILD%'
                                 when 'intakes_only' then 'MODULE_NOT_PASSED%' when 'other_job' then 'CASE_BINDING_MISMATCH%' when 'digest' then 'DIGEST_NOT_THE_VERSIONS_OWN%'
                                 when 'before_confirmation' then 'QUALIFIED_BEFORE_BUILD_CONFIRMATION%' when 'min_positives' then 'CASES_BELOW_MINIMUM%'
                                 when 'min_must_be_empty' then 'CASES_BELOW_MINIMUM%' when 'case_set_changed' then 'CASE_SET_CHANGED%' else 'CASE_RECHECK_FAILED%' end) then
        raise exception '(2) % was not refused as expected: %', k, r;
      end if;
      if (select m.active_version from pipeline.mapping_module_state m where m.provider_id = pv and m.module = 'fees') is distinct from prev then
        raise exception '(2) % changed the active version', k; end if;
      raise exception 's2106-undo';
    exception when raise_exception then if sqlerrm <> 's2106-undo' then raise; end if;
    end;
  end loop;

  -- (3) every required fee flag, removed, null, a string or reversed, separately fails the verdict of a positive case
  select c.evidence_id into ev from pipeline.mapping_qualify_cases c where c.provider_id = pv and c.version = src and c.module = 'fees' and not c.must_be_empty order by c.evidence_id limit 1;
  if (security.mapping_case_verdict_v1(pv, src, 'fees', jb, ev)->>'matched')::boolean is not true then raise exception '(3) the unmutated positive does not match'; end if;
  foreach k in array array['international_view', 'target_year', 'quote_on_page', 'aud_value', 'period_allowed', 'basis_proved', 'domestic_view', 'year_disclaimer'] loop
    foreach mu in array array['remove', 'null', 'string', 'reverse'] loop
      begin
        update pipeline.reader_job_results x
           set output = jsonb_set(x.output, '{d74_proof,rows}',
                 (select jsonb_agg(case when e->>'field' <> 'fees' then e
                                        when mu = 'remove' then e #- array['checks', k]
                                        when mu = 'null' then jsonb_set(e, array['checks', k], 'null'::jsonb)
                                        when mu = 'string' then jsonb_set(e, array['checks', k], to_jsonb(e->'checks'->>k))
                                        else jsonb_set(e, array['checks', k], to_jsonb(not (e->'checks'->>k)::boolean)) end)
                    from jsonb_array_elements(x.output->'d74_proof'->'rows') e))
          from pipeline.reader_job_items i
         where i.job_id = jb and i.evidence_id = ev and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
        if (security.mapping_case_verdict_v1(pv, src, 'fees', jb, ev)->>'matched')::boolean is not false then
          raise exception '(3) % % still matched', k, mu; end if;
        n_ok := n_ok + 1;
        raise exception 's2106-undo';
      exception when raise_exception then if sqlerrm <> 's2106-undo' then raise; end if;
      end;
    end loop;
  end loop;
  if n_ok <> 32 then raise exception '(3) % of 32 flag mutations checked', n_ok; end if;

  -- (4) scope: the four jobs' case pages stay in scope
  if exists (select 1 from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id
               cross join lateral jsonb_array_elements(mf.mappings) mm
               join pipeline.mapping_qualify_cases c on c.provider_id = (mm->>'provider_id')::uuid and c.version = (mm->>'mapping_version')::int
              where (j.id::text like '2ac032b8%' or j.id::text like '1cf4bae3%' or j.id::text like '849890a3%' or j.id::text like '24a16429%')
                and not security.case_evidence_in_scope_v1(c.provider_id, c.module, c.evidence_id)) then
    raise exception '(4) a case page of the four jobs is out of scope'; end if;
  -- a bound page whose stored copy names another course (coverage_course_pages holds one row a course)
  select c.evidence_id, s2.course_id into ev, ident from pipeline.mapping_qualify_cases c
    join pipeline.coverage_course_pages g on g.evidence_id = c.evidence_id and g.status = 'bound'
    cross join lateral (select s.course_id from security.stored_copy_identity_v1(pv, c.evidence_id) s limit 1) s2
   where c.provider_id = pv and c.version = src and c.module = 'fees' and g.course_id = s2.course_id order by c.evidence_id limit 1;
  if ev is null then raise exception 'test setup: no bound case page with an identity'; end if;
  select g2.course_id into other_course from pipeline.coverage_course_pages g2 join catalogue.courses co on co.id = g2.course_id
   where co.provider_id = pv and co.lifecycle_status = 'active' and g2.course_id <> ident order by g2.course_id limit 1;
  begin
    update pipeline.coverage_course_pages set status = 'mismatch' where course_id = ident;
    update pipeline.coverage_course_pages set evidence_id = ev, status = 'bound' where course_id = other_course;
    if security.case_evidence_in_scope_v1(pv, 'fees', ev) then raise exception '(4) a page bound to one course that prints another is in scope'; end if;
    raise exception 's2106-undo';
  exception when raise_exception then if sqlerrm <> 's2106-undo' then raise; end if;
  end;
  -- an inactive binding counts as no binding
  other_course := null;
  select g2.course_id into other_course from pipeline.coverage_course_pages g2 join catalogue.courses co on co.id = g2.course_id
   where co.provider_id = pv and co.lifecycle_status <> 'active' order by g2.course_id limit 1;
  if other_course is not null then
    begin
      update pipeline.coverage_course_pages set status = 'mismatch' where course_id = ident;
      update pipeline.coverage_course_pages set evidence_id = ev, status = 'bound' where course_id = other_course;
      a := security.case_evidence_in_scope_v1(pv, 'fees', ev);
      update pipeline.coverage_course_pages set status = 'mismatch' where course_id = other_course;
      b := security.case_evidence_in_scope_v1(pv, 'fees', ev);
      if a is distinct from b then raise exception '(4) an inactive binding is counted (% with it, % without it)', a, b; end if;
      raise exception 's2106-undo';
    exception when raise_exception then if sqlerrm <> 's2106-undo' then raise; end if;
    end;
  end if;

  -- (5) QA-9 on s2104: UTS v32
  select j.id, (mm->>'provider_id')::uuid, (mm->>'mapping_version')::int into jb3, pv3, vv3
    from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id cross join lateral jsonb_array_elements(mf.mappings) mm
   where j.id::text like '849890a3%' and exists (select 1 from pipeline.mapping_qualify_cases c where c.provider_id = (mm->>'provider_id')::uuid and c.version = (mm->>'mapping_version')::int)
   limit 1;
  if jb3 is null then raise exception 'test setup: the UTS job was not found'; end if;
  r := security.uni_adapter_mapping_qualify_cases_v1(pv3, vv3, jb3, 's2106 rolled-back test');
  if (r #>> '{modules,intakes,passed}')::boolean is not true then raise exception '(5) UTS intakes did not pass: %', left((r #> '{modules,intakes,results}')::text, 900); end if;
  if not coalesce(r #> '{saved,module_results_saved}' ? 'intakes', false) then raise exception '(5) UTS intakes were not saved: %', r->'saved'; end if;
  if exists (select 1 from jsonb_array_elements(r #> '{modules,fees,results}') y
              where (y->>'evidence_id' like '1bb415c8%' or y->>'evidence_id' like '8688e1e4%')
                and (y->'matched' is distinct from 'false'::jsonb or y->>'why' <> 'cross-scope: the case evidence is not an item of this job')) then
    raise exception '(5) a UTS non-job fees case was not refused as a non-job item'; end if;
  if (select count(*) from jsonb_array_elements(r #> '{modules,fees,results}') y where y->>'evidence_id' like '1bb415c8%' or y->>'evidence_id' like '8688e1e4%') <> 2 then
    raise exception '(5) the two UTS non-job fees cases are not both in the result'; end if;
  if (r #>> '{modules,fees,passed}')::boolean is not false or coalesce(r #> '{saved,module_results_saved}' ? 'fees', false) then
    raise exception '(5) UTS fees passed or saved a fees qualification'; end if;
  select count(*) into n_q from pipeline.mapping_module_qualifications x
   where x.provider_id = pv3 and x.module = 'fees' and x.job_id = jb3 and x.saved_at = now();
  if n_q <> 0 then raise exception '(5) a UTS fees qualification row was saved'; end if;

  raise exception 'CF-DBTEST-PASSED s2106: CSU cases qualification switches on; eleven planted refusals keep the active version; 32 fee flag mutations fail; scope identity and inactive binding; UTS intakes pass and non-job fees cases refused';
end $t$;
