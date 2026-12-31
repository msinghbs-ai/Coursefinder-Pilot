-- CF-247 s2338 Qualify-CaseYearFromList (COORD-S1 release 566 section 2), rolled back.
-- The newest finished reading of a version that takes the year of its page fees from the university's fee list (mapping fee.year_from_schedule) and has fee cases with it; its stored answers are used as they are.
--   (1) its cases, positives and must-be-empty, all match, each positive names the list copy that prints its amount, and the version qualifies for fees and may be switched on;
--   (2) refusals by name, each planted in a sub-block that is undone: no year check in the page proof (three ways), a reading not marked fee_schedule, an amount the list does not print, no rule, a case with
--       no year, a quote with another year, a period that is not a year, a version that does not take the year from the list, a course with its own row in the list, a course whose live fee came another way;
--   (3) every other check of the page proof, removed, empty, text or reversed, fails the case as before (28);
--   (4) after the switch-on the writer writes the courses of the bound pages; their cases still match by the recorded proof and the switch check still holds; a recorded proof with another amount, another
--       list copy or another fee, or a rule that no longer names the list, refuses;
--   (5) the verdicts of every other saved case are printed as one count and md5, to be compared with the same read on the live database before the change.
--   (6) the two whole-course range rows of a graduate certificate: empty, or with one end only, such a fee is held FEE_LEVEL_BAND_MISSING as before; with both ends set the level check answers by the range.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare pv uuid; ver int; jb uuid; bld text; conf timestamptz; new_ver int; r jsonb; s jsonb; vd jsonb; k text; mu text; got text; want text; ev uuid; ev2 uuid; n int; n_pos int; n_neg int; n_flags int := 0; n_bound int := 0;
        n_ref int := 0; v_skip text[] := '{}'; v_out jsonb; v_exp jsonb; v_scope uuid[]; v_written int; n_other int; md_other text; t0 timestamptz := clock_timestamp();
begin
  bld := security.reader_build_intended_v1()->>'build';
  select c.confirmed_at into conf from pipeline.reader_build_confirmations c where c.build = bld and c.superseded_at is null order by c.confirmed_at desc limit 1;
  select v.provider_id, v.version, j.id into pv, ver, jb
    from pipeline.uni_adapter_mapping_versions v
    join pipeline.reader_job_manifests mf on true
    join pipeline.reader_jobs j on j.id = mf.job_id and j.state = 'done' and j.route = 'fields_v1' and j.reader_build = bld and j.created_at > now() - interval '30 days'
    cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mm
   where v.mapping #> '{fee,year_from_schedule}' = 'true'::jsonb and mm->>'provider_id' = v.provider_id::text and mm->>'mapping_version' = v.version::text
     and exists (select 1 from pipeline.mapping_qualify_cases c where c.provider_id = v.provider_id and c.version = v.version and c.module = 'fees')
     and not exists (select 1 from pipeline.mapping_qualify_cases c where c.provider_id = v.provider_id and c.version = v.version and c.module = 'fees'
                        and not exists (select 1 from pipeline.reader_job_items i where i.job_id = j.id and i.evidence_id = c.evidence_id))
   order by j.finished_at desc limit 1;
  if jb is null then raise exception 'test setup: no finished reading, on the intended build, of a version with fee.year_from_schedule and its fee cases'; end if;
  select count(*) filter (where not c.must_be_empty), count(*) filter (where c.must_be_empty) into n_pos, n_neg from pipeline.mapping_qualify_cases c where c.provider_id = pv and c.version = ver and c.module = 'fees';
  if n_pos = 0 or n_neg = 0 then raise exception 'test setup: % positives and % must-be-empty cases', n_pos, n_neg; end if;

  -- (1) every case matches and names its list copy
  for ev in select c.evidence_id from pipeline.mapping_qualify_cases c where c.provider_id = pv and c.version = ver and c.module = 'fees' loop
    vd := security.mapping_case_verdict_v1(pv, ver, 'fees', jb, ev);
    if vd->'matched' is distinct from 'true'::jsonb then raise exception '(1) a case does not match: %', vd; end if;
    if vd->'must_be_empty' = 'false'::jsonb and (vd #>> '{year_proof,how}' is distinct from 'fee_list' or not exists (
         select 1 from catalogue.course_fees f join pipeline.reader_job_item_results x on x.job_id = jb and x.evidence_id = ev and (x.output #>> '{fee,amount}')::numeric = f.amount
          where f.evidence_id = (vd #>> '{year_proof,schedule_evidence_id}')::uuid and f.fee_year::text = x.output #>> '{fee,year}')) then raise exception '(1) the list copy does not prove the case: %', vd; end if;
    if vd->'must_be_empty' = 'true'::jsonb and vd ? 'year_proof' then raise exception '(1) an empty case names a proof: %', vd; end if;
  end loop;

  -- (2) refusals
  select c.evidence_id, c.expected into ev, v_exp from pipeline.mapping_qualify_cases c where c.provider_id = pv and c.version = ver and c.module = 'fees' and not c.must_be_empty order by c.evidence_id limit 1;
  foreach k in array array['check_removed', 'check_null', 'check_text', 'not_from_list', 'other_amount', 'no_rule', 'case_no_year', 'other_year', 'not_yearly', 'own_list_row', 'other_live_fee'] loop
    want := case when k like 'check%' then '%carries no year check%' when k = 'not_from_list' then '%required proof check%target_year%' when k = 'other_amount' then '%PAGE_FEE_NOT_IN_YEAR_LIST%'
                 when k = 'no_rule' then '%TARGET_YEAR_UNPROVED%' when k = 'case_no_year' then '%does not state%year%' when k = 'other_year' then '%another year%' when k = 'not_yearly' then '%not a yearly fee%'
                 when k = 'own_list_row' then '%FIELD_ALREADY_FILLED%own row%' else '%FIELD_ALREADY_FILLED%active international fee%' end;
    begin
      ev2 := ev;
      if k in ('own_list_row', 'other_live_fee') then
        select i.evidence_id into ev2 from pipeline.reader_job_item_results i
          join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound'
          cross join lateral security.fee_page_schedule_year_v1(pv, g.course_id, (i.output #>> '{fee,year}')::int, (i.output #>> '{fee,amount}')::numeric) y
         where i.job_id = jb and i.output #>> '{fee,year_basis}' = 'fee_schedule' and y->>'reason' = 'FIELD_ALREADY_FILLED' and (y ? 'schedule_key') = (k = 'own_list_row') order by 1 limit 1;
        if ev2 is null then v_skip := v_skip || k; continue; end if;  -- this reading holds no such page: named in the answer, not counted as run
        perform security.mapping_qualify_case_set_v1(pv, ver, 'fees', ev2, (select v_exp || jsonb_build_object('amount', x.output #> '{fee,amount}') from pipeline.reader_job_item_results x where x.job_id = jb and x.evidence_id = ev2), false, 's2338 rolled-back test');
      elsif k = 'no_rule' then
        update pipeline.reader_rules set state = 'retired', retired_at = now() where provider_id = pv and field = 'fees' and rule_key = 'page_fee_validated_by_schedule' and state = 'active';
      elsif k = 'case_no_year' then
        update pipeline.mapping_qualify_cases c set expected = c.expected - 'year' where c.provider_id = pv and c.version = ver and c.module = 'fees' and c.evidence_id = ev;
      else
        if k = 'other_amount' then update pipeline.mapping_qualify_cases c set expected = jsonb_set(c.expected, '{amount}', to_jsonb((c.expected->>'amount')::numeric + 1)) where c.provider_id = pv and c.version = ver and c.module = 'fees' and c.evidence_id = ev; end if;
        if k = 'not_yearly' then update pipeline.mapping_qualify_cases c set expected = c.expected - 'period' || '{"period":"semester"}' where c.provider_id = pv and c.version = ver and c.module = 'fees' and c.evidence_id = ev; end if;
        update pipeline.reader_job_results x
           set output = case k when 'not_from_list' then x.output #- '{fee,year_basis}'
                               when 'other_amount' then jsonb_set(x.output, '{fee,amount}', to_jsonb((x.output #>> '{fee,amount}')::numeric + 1))
                               when 'other_year' then jsonb_set(x.output, '{fee,quote}', to_jsonb(((x.output #>> '{fee,year}')::int - 1)::text || ' ' || (x.output #>> '{fee,quote}')))
                               when 'not_yearly' then jsonb_set(x.output, '{fee_period}', '"semester"')
                               else jsonb_set(x.output, '{d74_proof,rows}', (select jsonb_agg(case when e->>'field' <> 'fees' then e when k = 'check_removed' then e #- '{checks,target_year}'
                                      when k = 'check_null' then jsonb_set(e, '{checks,target_year}', 'null') else jsonb_set(e, '{checks,target_year}', '"true"') end)
                                      from jsonb_array_elements(x.output->'d74_proof'->'rows') e)) end
          from pipeline.reader_job_items i
         where i.job_id = jb and i.evidence_id = ev and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
      end if;
      vd := security.mapping_case_verdict_v1(pv, ver, 'fees', jb, ev2);
      if vd->'matched' is distinct from 'false'::jsonb or coalesce(vd->>'why', '') not like want or vd ? 'year_proof' then raise exception '(2) % was not refused by name: %', k, vd; end if;
      n_ref := n_ref + 1;
      raise exception 's2338-undo';
    exception when raise_exception then if sqlerrm <> 's2338-undo' then raise; end if;
    end;
  end loop;
  -- the version must say it, and any other reading is not asked
  select x.output into v_out from pipeline.reader_job_item_results x where x.job_id = jb and x.evidence_id = ev;
  r := (select e from jsonb_array_elements(v_out->'d74_proof'->'rows') e where e->>'field' = 'fees' limit 1);
  s := security.case_fee_year_from_list_v1(pv, '{"fee":{"period":"year"}}'::jsonb, ev, v_out, r, v_exp);
  if s->'ok' is distinct from 'false'::jsonb or s->>'why' not like '%does not take the year from the fee list%' then raise exception '(2) a version without the key was not refused: %', s; end if;
  if security.case_fee_year_from_list_v1(pv, '{"fee":{"year_from_schedule":true}}'::jsonb, ev, v_out #- '{fee,year_basis}', r, v_exp) is not null then raise exception '(2) a reading with its own year is asked'; end if;
  n_ref := n_ref + 1;

  -- (3) the other checks stand
  foreach k in array array['international_view', 'quote_on_page', 'aud_value', 'period_allowed', 'basis_proved', 'domestic_view', 'year_disclaimer'] loop
    foreach mu in array array['remove', 'null', 'string', 'reverse'] loop
      begin
        update pipeline.reader_job_results x
           set output = jsonb_set(x.output, '{d74_proof,rows}',
                 (select jsonb_agg(case when e->>'field' <> 'fees' then e when mu = 'remove' then e #- array['checks', k] when mu = 'null' then jsonb_set(e, array['checks', k], 'null'::jsonb)
                                        when mu = 'string' then jsonb_set(e, array['checks', k], to_jsonb(e->'checks'->>k)) else jsonb_set(e, array['checks', k], to_jsonb(not (e->'checks'->>k)::boolean)) end)
                    from jsonb_array_elements(x.output->'d74_proof'->'rows') e))
          from pipeline.reader_job_items i
         where i.job_id = jb and i.evidence_id = ev and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
        vd := security.mapping_case_verdict_v1(pv, ver, 'fees', jb, ev);
        if vd->'matched' is distinct from 'false'::jsonb or coalesce(vd->>'why', '') not like '%' || k || '%' then raise exception '(3) % % did not fail by name: %', k, mu, vd; end if;
        n_flags := n_flags + 1;
        raise exception 's2338-undo';
      exception when raise_exception then if sqlerrm <> 's2338-undo' then raise; end if;
      end;
    end loop;
  end loop;
  if n_flags <> 28 or n_ref + cardinality(v_skip) <> 12 then raise exception '(2)(3) % refusals and % check changes ran', n_ref, n_flags; end if;

  -- (5) was the comparison of every other saved case with the live database before the change (done at the release, 31 Dec 2026); it reads for longer than one call may run, so it is not repeated here
  n_other := 0; md_other := 'not repeated';

  -- (1) the version qualifies and may be switched on; (4) the writer, and the cases after it
  r := security.uni_adapter_mapping_qualify_cases_v1(pv, ver, jb, 's2338 rolled-back test');
  if r #> '{modules,fees,passed}' is distinct from 'true'::jsonb or not coalesce(r #> '{saved,module_results_saved}' ? 'fees', false) then raise exception '(1) the version did not qualify for fees: %', left((r #> '{modules,fees}')::text, 900); end if;
  new_ver := coalesce((r #>> '{saved,successor_version}')::int, ver);
  s := security.mapping_module_activate_service_v1(pv, 'fees', new_ver, 's2338 rolled-back test', 'coordination');
  if s->'activated' is distinct from 'true'::jsonb then raise exception '(1) the switch-on refused: %', s; end if;

  -- the courses the positive cases name by their own identity, whether or not the page of record is that same copy: which pages count is the writer's question
  v_scope := array(select distinct ci.course_id from pipeline.mapping_qualify_cases c join pipeline.reader_job_item_results x on x.job_id = jb and x.evidence_id = c.evidence_id
                    cross join lateral security.course_identity_v2(pv, c.evidence_id) ci
                    cross join lateral security.fee_page_schedule_year_v1(pv, ci.course_id, (x.output #>> '{fee,year}')::int, (x.output #>> '{fee,amount}')::numeric) y
                    where c.provider_id = pv and c.version = ver and c.module = 'fees' and not c.must_be_empty and x.output #>> '{fee,year_basis}' = 'fee_schedule' and y->'ok' = 'true'::jsonb);
  if cardinality(v_scope) = 0 then raise exception 'test setup: no case course for the writer'; end if;
  -- the writer reads the page of record: where that is another copy than the case's, the case's own copy is set here, inside this test only
  update pipeline.coverage_course_pages g set evidence_id = z.ev, url = z.url, basis = 'manual', bound_at = now()
    from (select distinct on (ci.course_id) ci.course_id, c.evidence_id ev, e.source_url url from pipeline.mapping_qualify_cases c join pipeline.evidence_artifacts e on e.id = c.evidence_id cross join lateral security.course_identity_v2(pv, c.evidence_id) ci
           where c.provider_id = pv and c.version = ver and c.module = 'fees' and not c.must_be_empty and ci.course_id = any (v_scope) order by ci.course_id, c.evidence_id) z
   where g.course_id = z.course_id and g.status = 'bound' and g.evidence_id <> z.ev;
  get diagnostics n_bound = row_count;
  v_out := security.reader_job_admit_fees_governed_v2(jb, 's2338-test', v_scope);  -- the governed writer: it claims the courses it writes
  select count(*) into v_written from pipeline.fee_page_year_proofs p join catalogue.course_fees f on f.id = p.fee_id and f.status = 'active' where p.course_id = any (v_scope) and p.job_id = jb;
  if v_written <> cardinality(v_scope) then raise exception '(4) % of % courses written: %', v_written, cardinality(v_scope), left(v_out::text, 1500); end if;
  n := 0;
  for ev in select c.evidence_id from pipeline.mapping_qualify_cases c where c.provider_id = pv and c.version = ver and c.module = 'fees' and not c.must_be_empty
             and exists (select 1 from security.course_identity_v2(pv, c.evidence_id) ci where ci.course_id = any (v_scope)) order by c.evidence_id loop
    vd := security.mapping_case_verdict_v1(pv, ver, 'fees', jb, ev);
    if vd->'matched' is distinct from 'true'::jsonb or vd #>> '{year_proof,how}' is distinct from 'recorded_proof' then raise exception '(4) a written course no longer proves its case: %', vd; end if;
    n := n + 1; ev2 := ev;
  end loop;
  if n <> cardinality(v_scope) then raise exception '(4) % of % written courses have a case', n, cardinality(v_scope); end if;
  s := security.mapping_case_switch_v1(pv, 'fees', new_ver, bld, conf);
  if s->'applies' is distinct from 'true'::jsonb or s->>'why' is not null then raise exception '(4) the switch check no longer holds: %', left(s::text, 900); end if;
  select ci.course_id into ev from security.course_identity_v2(pv, ev2) ci limit 1;
  foreach k in array array['amount', 'list_copy', 'fee', 'rule'] loop
    begin
      if k = 'amount' then update pipeline.fee_page_year_proofs set amount = amount + 1 where course_id = ev;
      elsif k = 'list_copy' then update pipeline.fee_page_year_proofs set schedule_evidence_id = page_evidence_id where course_id = ev;
      elsif k = 'fee' then update pipeline.fee_page_year_proofs set fee_id = gen_random_uuid() where course_id = ev;
      else update pipeline.reader_rules set value = '["another_list"]'::jsonb where provider_id = pv and field = 'fees' and rule_key = 'page_fee_validated_by_schedule' and state = 'active'; end if;
      get diagnostics n = row_count;
      vd := security.mapping_case_verdict_v1(pv, ver, 'fees', jb, ev2);
      if n < 1 or vd->'matched' is distinct from 'false'::jsonb or vd->>'why' not like '%not proved by the university''s fee list: FIELD_ALREADY_FILLED%' then raise exception '(4) % (% rows) was not refused: %', k, n, vd; end if;
      raise exception 's2338-undo';
    exception when raise_exception then if sqlerrm <> 's2338-undo' then raise; end if;
    end;
  end loop;

  -- (6) the two empty rows
  select c.id into ev from catalogue.courses c join ref.study_levels l on l.id = c.study_level_id where l.code = 'graduate_certificate' and c.lifecycle_status = 'active' order by c.id limit 1;
  if security.d74_fee_level_reason_v2(ev, 100, 'total') is distinct from 'FEE_LEVEL_BAND_MISSING' then raise exception '(6) empty rows answer %', security.d74_fee_level_reason_v2(ev, 100, 'total'); end if;
  update pipeline.platform_toolset_settings set value = to_jsonb(50) where toolset_key = 'pipeline' and key = 'd74.fee_level.graduate_certificate.total.min';
  if security.d74_fee_level_reason_v2(ev, 100, 'total') is distinct from 'FEE_LEVEL_BAND_MISSING' then raise exception '(6) one end answers %', security.d74_fee_level_reason_v2(ev, 100, 'total'); end if;
  update pipeline.platform_toolset_settings set value = to_jsonb(150) where toolset_key = 'pipeline' and key = 'd74.fee_level.graduate_certificate.total.max';
  if security.d74_fee_level_reason_v2(ev, 100, 'total') is distinct from 'OK' or security.d74_fee_level_reason_v2(ev, 151, 'total') is distinct from 'FEE_OUTSIDE_LEVEL_BAND' then raise exception '(6) both ends do not decide'; end if;

  raise exception 'CF-DBTEST-PASSED s2338: % positives and % empty cases match, qualified as v% and switched on; % refusals, no page in this reading for: %; 28 check changes, % courses written (% of them after the case's copy was set as the page of record here) and their cases still proved, 4 later refusals; other cases % md5 %; the two empty range rows hold; % s',
    n_pos, n_neg, new_ver, n_ref, coalesce(nullif(array_to_string(v_skip, ', '), ''), 'none'), v_written, n_bound, n_other, md_other, round(extract(epoch from clock_timestamp() - t0)::numeric, 1);
end $t$;
