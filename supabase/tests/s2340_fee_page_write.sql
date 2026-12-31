-- CF-247 s2340 AdmitNow-FeePageByExactTitle (COORD-S1 release 569 section 2), rolled back, on the signed fields job e638bef4 (by id prefix), read with the settings of the fees version that
-- is switched on live and declares the course's second page (the same pages as release 569's job). Nothing is switched for the test. Three tests, because each fits the Management API's 100-second answer limit only alone:
--   s2340_fee_page_by_exact_title.sql (naming and refusals), s2340_fee_page_write.sql (this file), s2340_fee_page_repeat.sql (the same job again).
--   With the source's tuition approval set inside this transaction, the governed writer writes every yearly and study-period fee and holds every whole-course price FEE_LEVEL_BAND_MISSING; each written row
--   carries the amount, year and period its page prints, the page's copy as evidence and the note, and the writer's read-back finds its sample on both feeds. The list of written fees is printed as one count and md5, to be compared with a separate read of the job.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare jb uuid; pv uuid; ver int; r jsonb; n int; n_total int; n_part int; v_src uuid; v_md5 text; v_admit jsonb; v_held jsonb; t0 timestamptz := clock_timestamp(); v_t text := '';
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

  v_src := security.coverage_sweep_source(pv);
  -- the approval is set for this transaction only
  insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref, approved_at, created_at, updated_at)
  values ('courses', 'provider_current_tuition', v_src, 'approved', 's2340 rolled-back test', now(), now(), now()) on conflict do nothing;
  r := security.reader_job_admit_fees_governed_v2(jb, 's2340-test', null);
  -- the readings with a fee whose stored page names one course
  select count(*) filter (where i.output->'fee'->>'period' = 'total'), count(*) filter (where i.output->'fee'->>'period' <> 'total') into n_total, n_part
    from pipeline.reader_job_item_results i cross join lateral security.course_identity_outcome_v2(pv, i.evidence_id) o
   where i.job_id = jb and i.status = 'ok' and jsonb_typeof(i.output->'fee') = 'object' and o.outcome = 'matched';
  if n_part < 80 or n_total < 10 then raise exception 'test setup: only % yearly and study-period fees and % whole-course prices', n_part, n_total; end if;
  v_admit := r->'admit'; v_held := v_admit->'page_fee_year_held';
  select count(*) into n from jsonb_array_elements(v_held) h where h->>'reason' = 'FEE_LEVEL_BAND_MISSING';
  if n <> n_total or jsonb_array_length(v_held) <> n_total then raise exception 'held % of % whole-course prices: %', n, n_total, left(v_held::text, 900); end if;
  if coalesce((v_admit #>> '{counts,admitted}')::int, 0) <> n_part or jsonb_array_length(v_admit->'rows') <> n_part then raise exception '% fees expected, counts %', n_part, left((v_admit->'counts')::text, 600); end if;
  select count(*), md5(string_agg(concat_ws(' ', c.course_code, f.amount::numeric(12, 2), f.basis, f.fee_year, left(f.evidence_id::text, 8)), '|' order by c.course_code)) into n, v_md5
    from jsonb_array_elements(v_admit->'rows') w join catalogue.course_fees f on f.id = (w->>'fee_id')::uuid join catalogue.courses c on c.id = f.course_id
    join pipeline.reader_job_item_results i on i.job_id = jb and i.evidence_id = f.evidence_id
   where f.status = 'active' and f.audience = 'international' and f.amount = (i.output #>> '{fee,amount}')::numeric and f.fee_year = (i.output #>> '{fee,year}')::int
     and security.fee_basis_family_v1(f.basis) is not distinct from security.fee_basis_family_v1(i.output->>'fee_period')
     and f.notes like 'declared fees view of the bound page %' and f.notes like '%the fee page prints no register code; its own course code or exact name names the course%';
  if n <> n_part then raise exception '% of % written fees carry what their page prints', n, n_part; end if;
  -- the writer's own read-back of the first fees (setting gdam.readback_consumer_sample): each stands on the website and in Zoho, version 3
  if v_admit #> '{readback,by_class}' is distinct from jsonb_build_object('showing', least(n_part, (v_admit #>> '{readback,sampled}')::int)) or (v_admit #>> '{readback,sampled}')::int < 20 then
    raise exception 'the read-back answered: %', left((v_admit->'readback')::text, 400); end if;
  v_t := v_t || format('%s written, %s whole-course held, list md5 %s, read-back %s, %s s; ', n, n_total, v_md5, v_admit #> '{readback,by_class}', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));
  raise exception 'CF-DBTEST-PASSED s2340: %', v_t;
end $t$;
