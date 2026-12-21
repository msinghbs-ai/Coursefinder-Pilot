-- CF-247 s2090 draft-aware proof and the cases baseline (COORD-S1 release 85), rolled back.
--   (1) d74_proof_snapshot_v2 with no mapping equals v1; with a mapping whose rules block adds a fee period pattern (for a university with no
--       provider row for it), the snapshot carries the draft's pattern and v1 does not.
--   (2) cases baseline on a finished fields_v1 job chosen at run time (an ok result whose intake proof passes, and an ok fee result whose
--       proof passes): matching cases pass the module and are kept per module; a wrong value, a wrong count and a negative where rows were
--       read fail with their reason; a module with no cases is not judged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_pid uuid; v_job uuid; v_ev uuid; v_out jsonb; v_ver int; r jsonb; s1 jsonb; s2 jsonb; v_map jsonb; v_pat text := 's2090 test period phrase';
        v_fjob uuid; v_fev uuid; v_fout jsonb; v_fpid uuid; v_fver int;
begin
  -- (1) the snapshot
  select m.provider_id into v_pid from pipeline.mapping_module_state m
   where not exists (select 1 from pipeline.reader_rules r where r.scope = 'provider' and r.provider_id = m.provider_id and r.field = 'fees' and r.rule_key = 'period_patterns' and r.state = 'active')
   order by m.provider_id limit 1;
  if (security.d74_proof_snapshot_v2(v_pid, 2027, null, null) - 'registrations') is distinct from (security.d74_proof_snapshot_v1(v_pid, 2027, null) - 'registrations') then
    raise exception 'v2 without a mapping differs from v1'; end if;
  v_map := jsonb_build_object('rules', jsonb_build_object('fees', jsonb_build_object('period_patterns', jsonb_build_array(v_pat))));
  s1 := security.d74_proof_snapshot_v1(v_pid, 2027, null);
  s2 := security.d74_proof_snapshot_v2(v_pid, 2027, null, v_map);
  if not (s2 -> 'fees' -> 'period_patterns') ? v_pat then raise exception 'v2 does not carry the draft''s period pattern: %', s2 -> 'fees' -> 'period_patterns'; end if;
  if (s1 -> 'fees' -> 'period_patterns') ? v_pat then raise exception 'v1 carries the draft''s pattern'; end if;
  if s1 ->> 'rules_sha' = s2 ->> 'rules_sha' then raise exception 'the draft snapshot has the active rules_sha'; end if;

  -- (2) an intake result whose page and row proofs pass
  select x.job_id, x.evidence_id, x.output into v_job, v_ev, v_out
    from (select j0.* from pipeline.reader_jobs j0 where j0.route = 'fields_v1' and j0.state = 'done' and j0.created_at > now() - interval '7 days' order by j0.created_at desc limit 300) j
    join pipeline.reader_job_item_results x on x.job_id = j.id
   cross join lateral (select e from jsonb_array_elements(x.output -> 'd74_proof' -> 'rows') e where e ->> 'field' = 'intakes' limit 1) p(pr)
   where x.status = 'ok' and jsonb_typeof(x.output -> 'intakes') = 'array' and jsonb_array_length(x.output -> 'intakes') between 1 and 4
     and (p.pr -> 'checks' ->> 'international_view') = 'true' and (p.pr -> 'checks' ->> 'domestic_view') = 'false'
     and not exists (select 1 from jsonb_array_elements(p.pr -> 'rows') w where (w -> 'checks' ->> 'quote_on_page') <> 'true' or (w -> 'checks' ->> 'read_date') <> 'true' or (w -> 'checks' ->> 'target_year') <> 'true')
     and jsonb_array_length(p.pr -> 'rows') = jsonb_array_length(x.output -> 'intakes')
     and exists (select 1 from pipeline.evidence_artifacts e2 join pipeline.uni_adapter_mapping_versions v2 on v2.provider_id = pipeline.evidence_provider_v1(e2.entity_id, e2.metadata, e2.id) and v2.state in ('qualified', 'active') where e2.id = x.evidence_id)
   order by j.created_at desc limit 1;
  if v_job is null then raise exception 'test setup: no intake result with passing proofs'; end if;
  select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) into v_pid from pipeline.evidence_artifacts e where e.id = v_ev;
  select v.version into v_ver from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_pid and v.state in ('qualified', 'active') order by v.version desc limit 1;
  if v_ver is null then raise exception 'test setup: the university has no qualified or active version'; end if;

  perform security.mapping_qualify_case_set_v1(v_pid, v_ver, 'intakes', v_ev,
            (select jsonb_agg(jsonb_build_object('date', i ->> 'date')) from jsonb_array_elements(v_out -> 'intakes') i), false, 's2090 test: the rows the page prints');
  r := security.uni_adapter_mapping_qualify_v2(v_pid, v_ver, v_job, 's2090 test', 'cases');
  if not (r -> 'modules' -> 'intakes' ->> 'passed')::boolean or r -> 'modules' ? 'fees' then raise exception 'matching intake case: %', r; end if;
  if not exists (select 1 from pipeline.mapping_module_qualifications q where q.provider_id = v_pid and q.version = v_ver and q.module = 'intakes' and q.baseline = 'cases' and q.job_id = v_job) then
    raise exception 'the passing module was not kept'; end if;
  if not exists (select 1 from pipeline.admin_control_events where action = 'mapping_qualify_cases' and target = v_pid::text || ':' || v_ver) then raise exception 'not logged'; end if;

  perform security.mapping_qualify_case_set_v1(v_pid, v_ver, 'intakes', v_ev, jsonb_build_array(jsonb_build_object('date', '1999-01-01')), false, 's2090 test: a wrong row and count');
  r := security.uni_adapter_mapping_qualify_v2(v_pid, v_ver, v_job, 's2090 test', 'cases');
  if (r -> 'modules' -> 'intakes' ->> 'passed')::boolean or r -> 'modules' -> 'intakes' -> 'results' -> 0 ->> 'why' is null then raise exception 'wrong intake case: %', r; end if;

  perform security.mapping_qualify_case_set_v1(v_pid, v_ver, 'intakes', v_ev, null, true, 's2090 test: a negative where rows are read');
  r := security.uni_adapter_mapping_qualify_v2(v_pid, v_ver, v_job, 's2090 test', 'cases');
  if (r -> 'modules' -> 'intakes' ->> 'passed')::boolean then raise exception 'negative case passed: %', r; end if;

  -- a fee result whose proof passes
  select x.job_id, x.evidence_id, x.output into v_fjob, v_fev, v_fout
    from (select j0.* from pipeline.reader_jobs j0 where j0.route = 'fields_v1' and j0.state = 'done' and j0.created_at > now() - interval '7 days' order by j0.created_at desc limit 300) j
    join pipeline.reader_job_item_results x on x.job_id = j.id
   cross join lateral (select e from jsonb_array_elements(x.output -> 'd74_proof' -> 'rows') e where e ->> 'field' = 'fees' limit 1) p(pr)
   where x.status = 'ok' and jsonb_typeof(x.output -> 'fee') = 'object' and jsonb_typeof(x.output -> 'fee' -> 'amount') = 'number'
     and (p.pr -> 'checks' ->> 'international_view') = 'true' and (p.pr -> 'checks' ->> 'domestic_view') = 'false' and (p.pr -> 'checks' ->> 'year_disclaimer') = 'false'
     and (p.pr -> 'checks' ->> 'quote_on_page') = 'true' and (p.pr -> 'checks' ->> 'aud_value') = 'true' and (p.pr -> 'checks' ->> 'target_year') = 'true'
     and (p.pr -> 'checks' ->> 'period_allowed') = 'true' and (p.pr -> 'checks' ->> 'basis_proved') = 'true'
     and exists (select 1 from pipeline.evidence_artifacts e2 join pipeline.uni_adapter_mapping_versions v2 on v2.provider_id = pipeline.evidence_provider_v1(e2.entity_id, e2.metadata, e2.id) and v2.state in ('qualified', 'active') where e2.id = x.evidence_id)
   order by j.created_at desc limit 1;
  if v_fjob is null then raise exception 'test setup: no fee result with passing proofs'; end if;
  select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) into v_fpid from pipeline.evidence_artifacts e where e.id = v_fev;
  select v.version into v_fver from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_fpid and v.state in ('qualified', 'active') order by v.version desc limit 1;
  perform security.mapping_qualify_case_set_v1(v_fpid, v_fver, 'fees', v_fev, jsonb_build_object('amount', (v_fout -> 'fee' ->> 'amount')::numeric, 'period', v_fout ->> 'fee_period'), false, 's2090 test: the fee the page prints');
  r := security.uni_adapter_mapping_qualify_v2(v_fpid, v_fver, v_fjob, 's2090 test', 'cases');
  if not (r -> 'modules' -> 'fees' ->> 'passed')::boolean then raise exception 'matching fee case: %', r; end if;
  perform security.mapping_qualify_case_set_v1(v_fpid, v_fver, 'fees', v_fev, jsonb_build_object('amount', (v_fout -> 'fee' ->> 'amount')::numeric + 1), false, 's2090 test: a wrong amount here');
  r := security.uni_adapter_mapping_qualify_v2(v_fpid, v_fver, v_fjob, 's2090 test', 'cases');
  if (r -> 'modules' -> 'fees' ->> 'passed')::boolean or r -> 'modules' -> 'fees' -> 'results' -> 0 ->> 'why' <> 'amount differs' then raise exception 'wrong fee case: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2090: snapshot v2 = v1 without a mapping and carries a draft rule; cases baseline: intake and fee cases pass and are kept, wrong value, wrong count and negative fail with reasons';
end $t$;
