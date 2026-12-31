-- CF-247 s2340 AdmitNow-FeePageByExactTitle (COORD-S1 release 569 section 2), rolled back, on the signed fields job e638bef4 (by id prefix), read with the settings of the fees version that
-- is switched on live and declares the course's second page (the same pages as release 569's job). Nothing is switched for the test. Three tests, because each fits the Management API's 100-second answer limit only alone:
--   s2340_fee_page_by_exact_title.sql (naming and refusals), s2340_fee_page_write.sql (every fee written), s2340_fee_page_repeat.sql (this file).
--   With the source's tuition approval set inside this transaction, five courses are written; the same job sent again for the same five changes nothing: five unchanged, no second row, no new time.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare jb uuid; pv uuid; ver int; r jsonb; v_five uuid[]; m1 text; m2 text; t0 timestamptz := clock_timestamp();
begin
  select j.id, (m->>'provider_id')::uuid, (m->>'mapping_version')::int into jb, pv, ver
    from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id cross join lateral jsonb_array_elements(mf.mappings) m
   where left(j.id::text, 8) = 'e638bef4' and j.route = 'fields_v1' and j.state = 'done';
  if jb is null then raise exception 'test setup: the named job was not found'; end if;
  if not exists (select 1 from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
                  cross join pipeline.reader_job_manifests mf cross join lateral jsonb_array_elements(mf.mappings) m
                  where s.provider_id = pv and s.module = 'fees' and mf.job_id = jb and m->>'provider_id' = pv::text and m->>'mapping_sha256' = encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex')) then
    raise exception 'test setup: the job was not read with the settings of the fees version that is switched on'; end if;

  -- The university's label rule (all.own_code_labels) was switched on after this job was read, and the identity check holds a reading made without it (s2277). The answer that the reader gives today
  -- for a page that does not print the label (the live rule, no code) is set on these readings, inside this transaction only; a page that does print the label fails the setup.
  if security.reader_rule_v1(pv, 'all', 'own_code_labels', null) is not null then
    if exists (select 1 from pipeline.reader_job_items i join pipeline.reader_job_results t on t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
                cross join lateral jsonb_array_elements_text(security.reader_rule_v1(pv, 'all', 'own_code_labels', null)) p where i.job_id = jb and t.output->>'text' ~ p) then
      raise exception 'test setup: a page of the job prints the label'; end if;
    update pipeline.reader_job_results t set output = t.output || jsonb_build_object('own_label', jsonb_build_object('rule', security.reader_rule_v1(pv, 'all', 'own_code_labels', null), 'codes', '[]'::jsonb))
     where t.route = 'fields_v1' and t.status = 'ok' and t.evidence_id in (select i.evidence_id from pipeline.reader_job_items i where i.job_id = jb);
  end if;

  insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref, approved_at, created_at, updated_at)
  values ('courses', 'provider_current_tuition', security.coverage_sweep_source(pv), 'approved', 's2340 rolled-back test', now(), now(), now()) on conflict do nothing;
  v_five := array(select o.course_id from (select i.evidence_id from pipeline.reader_job_item_results i where i.job_id = jb and i.status = 'ok' and jsonb_typeof(i.output->'fee') = 'object'
                     and i.output->'fee'->>'period' <> 'total' order by i.evidence_id limit 12) e cross join lateral security.course_identity_outcome_v2(pv, e.evidence_id) o where o.outcome = 'matched' limit 5);
  if cardinality(v_five) <> 5 then raise exception 'test setup: % courses', cardinality(v_five); end if;
  r := security.reader_job_admit_fees_governed_v2(jb, 's2340-test', v_five);
  if r #>> '{admit,counts}' is distinct from jsonb_build_object('admitted', 5)::text then raise exception 'the first call answered: %', left(r::text, 900); end if;
  select md5(string_agg(to_jsonb(f)::text, '|' order by f.id)) into m1 from catalogue.course_fees f where f.course_id = any (v_five);
  r := security.reader_job_admit_fees_governed_v2(jb, 's2340-test-again', v_five);
  if r #>> '{admit,counts}' is distinct from jsonb_build_object('unchanged', 5)::text then raise exception 'the same job again answered: %', left(r::text, 900); end if;
  select md5(string_agg(to_jsonb(f)::text, '|' order by f.id)) into m2 from catalogue.course_fees f where f.course_id = any (v_five);
  if m1 is distinct from m2 then raise exception 'the same job again changed a fee row'; end if;
  raise exception 'CF-DBTEST-PASSED s2340: five written, then five unchanged and every row the same (md5 %); % s', left(m2, 8), round(extract(epoch from clock_timestamp() - t0)::numeric, 1);
end $t$;
