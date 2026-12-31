-- CF-247 s2341 FeePage-SourceApprovedByQualifiedVersion (COORD-S1 release 575 section 2), rolled back, on the university of the signed fields job e638bef4 (by id prefix): its page-fee version is qualified
-- on cases and switched on by COORD-S1, and its course-page source has no tuition approval.
--   (1) the preview would approve and writes nothing (no row, no receipt);
--   (2) refusals: four missing inputs; an inactive or unknown university; no fees module; switched on by the machine; not qualified on cases; the reader build never confirmed; a saved case that no longer
--       holds; a blocked row; a live fee not named; a named fee that is not live. Each planted in a sub-block that is undone;
--   (3) before the approval the fee writer holds a real reading of the job source_not_approved; after it the same reading is written and stands on both feeds; the receipt names both references, the
--       version and the qualification; a second call approves nothing and leaves no second receipt;
--   (4) the way back: the row is blocked, the fee leaves both feeds and stays in the catalogue, the writer holds the next reading, a new approval is refused and a second reversal too;
--   (5) a source with a live fee: approved only with that fee named, and it is then shown.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare jb uuid; pv uuid; src uuid; ver int; r jsonb; w jsonb; v_row jsonb; v_row2 jsonb; n_ref int := 0; k text; v_ev int; v_receipt bigint; v_fee uuid; t0 timestamptz := clock_timestamp();
        ok_ref constant text := 'test: approval of the Platform Admin'; ok_acc constant text := 'test: PASS of the acceptance lane'; ok_why constant text := 'rolled-back test';
begin
  select j.id, (m->>'provider_id')::uuid into jb, pv from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id cross join lateral jsonb_array_elements(mf.mappings) m
   where left(j.id::text, 8) = 'e638bef4' and j.route = 'fields_v1' and j.state = 'done';
  if jb is null then raise exception 'test setup: the named job was not found'; end if;

  -- The university's label rule (all.own_code_labels) was switched on after this job was read, and the identity check holds a reading made without it (s2277). The answer that the reader gives today
  -- for a page that does not print the label (the live rule, no code) is set on these readings, inside this transaction only; a page that does print the label fails the setup.
  if security.reader_rule_v1(pv, 'all', 'own_code_labels', null) is not null then
    if exists (select 1 from pipeline.reader_job_items i join pipeline.reader_job_results t on t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
                cross join lateral jsonb_array_elements_text(security.reader_rule_v1(pv, 'all', 'own_code_labels', null)) p where i.job_id = jb and t.output->>'text' ~ p) then
      raise exception 'test setup: a page of the job prints the label'; end if;
    update pipeline.reader_job_results t set output = t.output || jsonb_build_object('own_label', jsonb_build_object('rule', security.reader_rule_v1(pv, 'all', 'own_code_labels', null), 'codes', '[]'::jsonb))
     where t.route = 'fields_v1' and t.status = 'ok' and t.evidence_id in (select i.evidence_id from pipeline.reader_job_items i where i.job_id = jb);
  end if;
  src := security.coverage_sweep_source(pv);
  select s.active_version into ver from pipeline.mapping_module_state s where s.provider_id = pv and s.module = 'fees';
  if exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
    raise exception 'test setup: the source has a tuition row already'; end if;
  if exists (select 1 from catalogue.course_fees f where f.source_id = src and f.status = 'active') then raise exception 'test setup: the source holds live fees already'; end if;
  select count(*) into v_ev from pipeline.admin_control_events e where e.action = 'page_source_approve';

  -- (1)
  r := security.fee_page_source_approve_v1(pv, ok_ref, ok_acc, ok_why, 's2341-test');
  if r->'would_approve' is distinct from 'true'::jsonb or r->'applied' is distinct from 'false'::jsonb or (r->>'version')::int <> ver or (r->>'source_id')::uuid <> src then raise exception '(1) the preview answered: %', r; end if;
  if exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.domain_code = 'provider_current_tuition') or (select count(*) from pipeline.admin_control_events e where e.action = 'page_source_approve') <> v_ev then
    raise exception '(1) the preview wrote something'; end if;

  -- (2) the inputs
  foreach k in array array['1', '2', '3', '4'] loop
    begin
      perform security.fee_page_source_approve_v1(pv, case when k = '1' then ' ' else ok_ref end, case when k = '2' then null else ok_acc end, case when k = '3' then 'x' else ok_why end, case when k = '4' then '' else 's2341-test' end, '{}', true);
      raise exception '(2) input % was not asked for', k;
    exception when invalid_parameter_value then n_ref := n_ref + 1;
    end;
  end loop;
  foreach k in array array['UNIVERSITY_NOT_ACTIVE', 'FEES_NOT_SWITCHED_ON', 'NOT_SWITCHED_ON_BY_A_PERSON', 'NOT_QUALIFIED_ON_CASES', 'QUALIFICATION_BUILD_NOT_CONFIRMED', 'QUALIFICATION_NO_LONGER_HOLDS', 'SOURCE_BLOCKED', 'LIVE_FEES_NOT_NAMED'] loop
    begin
      if k = 'FEES_NOT_SWITCHED_ON' then update pipeline.mapping_module_state set active_version = null where provider_id = pv and module = 'fees';
      elsif k = 'NOT_SWITCHED_ON_BY_A_PERSON' then insert into pipeline.mapping_module_activations (provider_id, module, action, version, previous_version, legacy_switched_off, actor, actor_label, reason, at)
        values (pv, 'fees', 'activate', ver, ver, '{}', null, 'autoswitch', 's2341 test', now() + interval '1 minute');
      elsif k = 'NOT_QUALIFIED_ON_CASES' then update pipeline.mapping_module_qualifications set baseline = 'sample_only' where provider_id = pv and module = 'fees' and version = ver;
      elsif k = 'QUALIFICATION_BUILD_NOT_CONFIRMED' then update pipeline.mapping_module_qualifications set reader_build = '000000000000' where provider_id = pv and module = 'fees' and version = ver;
      elsif k = 'QUALIFICATION_NO_LONGER_HOLDS' then
        update pipeline.reader_job_results x set output = jsonb_set(x.output, '{fee,amount}', to_jsonb((x.output #>> '{fee,amount}')::numeric + 1))
          from pipeline.mapping_module_qualifications q cross join lateral jsonb_array_elements_text(q.result #> '{modules,fees,binding,evidence_ids}') e
         where q.provider_id = pv and q.module = 'fees' and q.version = ver and x.evidence_id = e::uuid and x.route = 'fields_v1' and jsonb_typeof(x.output->'fee') = 'object';
      elsif k = 'SOURCE_BLOCKED' then insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref, created_at, updated_at) values ('courses', 'provider_current_tuition', src, 'blocked', 's2341 test', now(), now());
      end if;
      r := security.fee_page_source_approve_v1(case when k = 'UNIVERSITY_NOT_ACTIVE' then gen_random_uuid() else pv end, ok_ref, ok_acc, ok_why, 's2341-test',
                                               case when k = 'LIVE_FEES_NOT_NAMED' then array[gen_random_uuid()] else '{}'::uuid[] end, true);
      if r->>'refused' is distinct from k or r->'applied' is distinct from 'false'::jsonb then raise exception '(2) % expected, answered %', k, left(r::text, 600); end if;
      if exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved')
         or (select count(*) from pipeline.admin_control_events e where e.action = 'page_source_approve') <> v_ev then raise exception '(2) % wrote something', k; end if;
      n_ref := n_ref + 1;
      raise exception 's2341-undo';
    exception when raise_exception then if sqlerrm <> 's2341-undo' then raise; end if;
    end;
  end loop;
  if n_ref <> 12 then raise exception '(2) % of 12 refusals ran', n_ref; end if;

  -- (3) two real readings of the job, as the fee writer hands them on
  select jsonb_agg(z.o) into w from (
    select jsonb_build_object('course_id', o.course_id, 'fee_year', (i.output #>> '{fee,year}')::int, 'amount', (i.output #>> '{fee,amount}')::numeric, 'period', i.output->>'fee_period', 'source_id', src, 'evidence_id', i.evidence_id,
                              'row_text', i.output #>> '{fee,quote}', 'source_fee_key', 's2341-test:' || o.course_id, 'read_at', i.recorded_at, 'notes', 's2341 rolled-back test') o
      from (select x.* from pipeline.reader_job_item_results x where x.job_id = jb and x.status = 'ok' and jsonb_typeof(x.output->'fee') = 'object' and x.output->>'fee_period' = 'semester' order by x.evidence_id limit 6) i
      cross join lateral security.course_identity_outcome_v2(pv, i.evidence_id) o where o.outcome = 'matched' limit 2) z;
  if jsonb_array_length(w) <> 2 then raise exception 'test setup: no two readings'; end if;
  v_row := jsonb_build_array(w->0); v_row2 := jsonb_build_array(w->1);
  r := security.native_fee_admit_v1(v_row, null, 's2341-test');
  if r #>> '{rows,0,reason}' is distinct from 'source_not_approved' then raise exception '(3) before the approval: %', left(r::text, 500); end if;
  r := security.fee_page_source_approve_v1(pv, ok_ref, ok_acc, ok_why, 's2341-test', '{}', true);
  v_receipt := (r->>'receipt')::bigint;
  if r->'applied' is distinct from 'true'::jsonb or v_receipt is null then raise exception '(3) not approved: %', r; end if;
  if not exists (select 1 from pipeline.admin_control_events e where e.id = v_receipt and e.area = 'fees' and e.target = src::text and e.detail->>'approved_ref' = ok_ref and e.detail->>'acceptance_ref' = ok_acc
                    and e.detail->>'actor' = 's2341-test' and (e.detail->>'version')::int = ver and e.detail ? 'qualification' and e.detail #>> '{after,gate_status}' = 'approved' and e.detail->'before' = 'null'::jsonb) then
    raise exception '(3) the receipt is not complete'; end if;
  r := security.native_fee_admit_v1(v_row, null, 's2341-test');
  v_fee := (r #>> '{rows,0,fee_id}')::uuid;
  if r #>> '{rows,0,outcome}' is distinct from 'admitted' or security.fee_readback_v2(v_fee)->>'class' is distinct from 'showing' then raise exception '(3) after the approval: %', left(r::text, 700); end if;
  r := security.fee_page_source_approve_v1(pv, ok_ref, ok_acc, ok_why, 's2341-test', '{}', true);
  if r->'already_approved' is distinct from 'true'::jsonb or (select count(*) from pipeline.admin_control_events e where e.action = 'page_source_approve') <> v_ev + 1 then raise exception '(3) the second call: %', r; end if;

  -- (4)
  if security.fee_page_source_approval_reverse_v1(v_receipt - 1, ok_why, 's2341-test')->>'refused' is distinct from 'NOT_AN_APPROVAL_RECEIPT' then raise exception '(4) another receipt was taken'; end if;
  r := security.fee_page_source_approval_reverse_v1(v_receipt, ok_why, 's2341-test');
  if r->'ok' is distinct from 'true'::jsonb or not exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.domain_code = 'provider_current_tuition' and g.gate_status = 'blocked') then raise exception '(4) not taken back: %', r; end if;
  if not exists (select 1 from catalogue.course_fees f where f.id = v_fee and f.status = 'active') then raise exception '(4) the fee itself was changed'; end if;
  w := security.fee_readback_v2(v_fee);
  r := security.native_fee_admit_v1(v_row2, null, 's2341-test');
  if r #>> '{rows,0,reason}' is distinct from 'source_not_approved' then raise exception '(4) after the way back the writer answered: %', left(r::text, 500); end if;
  if security.fee_page_source_approve_v1(pv, ok_ref, ok_acc, ok_why, 's2341-test', array[v_fee], true)->>'refused' is distinct from 'SOURCE_BLOCKED' then raise exception '(4) a blocked row was opened again'; end if;
  if security.fee_page_source_approval_reverse_v1(v_receipt, ok_why, 's2341-test')->>'refused' is distinct from 'SOURCE_ROW_CHANGED_SINCE' then raise exception '(4) a second way back was taken'; end if;

  -- (5) the same source with one live fee and no row (the row is taken away here only)
  delete from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
  r := security.fee_page_source_approve_v1(pv, ok_ref, ok_acc, ok_why, 's2341-test', '{}', true);
  if r->>'refused' is distinct from 'LIVE_FEES_NOT_NAMED' or r->'live_not_named' is distinct from jsonb_build_array(v_fee) then raise exception '(5) a live fee was not asked for: %', r; end if;
  r := security.fee_page_source_approve_v1(pv, ok_ref, ok_acc, ok_why, 's2341-test', array[v_fee], true);
  if r->'applied' is distinct from 'true'::jsonb or security.fee_readback_v2(v_fee)->>'class' is distinct from 'showing' then raise exception '(5) with the fee named: %', left(r::text, 600); end if;
  if w->>'class' is distinct from 'not_showing' then raise exception '(4) the fee still stood on a feed after the way back: %', w; end if;
  raise exception 'CF-DBTEST-PASSED s2341: preview, 12 refusals, approval with receipt, way back, one live fee named; % s', round(extract(epoch from clock_timestamp() - t0)::numeric, 1);
end $t$;
