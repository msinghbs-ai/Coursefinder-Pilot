-- CF-247 s2100 the calendar intake fill applies the reader's own variant, binding, audience and target-year checks; case qualification refuses a
-- job whose manifest mapping digest is not the version's (COORD-S1 release 90 items 1 (P0) and 2), rolled back. Rows are picked at run time.
-- Item 1, on one matching-code, container-read, neutral-URL intake with a bound family (fixture changes inside the transaction only):
--   (1) a current positive passes; v1 (the old signature) gives the same answer as v2;
--   (2a) the container did not prove the international view: held INTERNATIONAL_VIEW_UNPROVED;
--   (2b) the page excludes international students (configured exclusion words): held AUDIENCE_INTERNATIONAL_EXCLUDED; another configured word
--        lets it pass (the rule key decides);
--   (3) the page prints only the prior year: held TARGET_YEAR_UNPROVED; a wrong explicit year is held too; a page printing no year keeps the
--       calendar's year;
--   (4) a different variant (the printed code also belongs to another course of the university): held VARIANT_MISMATCH;
--   (5) the page is not the course's official page (another address on the same site): held OFFICIAL_COURSE_BINDING_MISSING;
--   (6) a hedged companion closing sentence is held; a course-specific closing sentence (it names the course's own code) is taken.
-- Item 2, on a finished fields_v1 job on the intended reader build, made to read a draft:
--   (7) the same provider, version and build with a different manifest mapping digest is refused, with no successor;
--   (8) an unrelated finished job is refused, with no successor;
--   (9) a wrong explicit year and (10) a wrong explicit period do not pass, with no successor;
--   (11) the job with the version's own digest and correct cases qualifies a successor.
-- Container results are changed through pipeline.reader_job_results (the view reader_job_item_results reads them). Ends with CF-DBTEST-PASSED.
-- Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_fam text[] := array['alpha', 'beta']; v_ok uuid; v_course uuid; v_pid uuid; v_ev uuid; v_code text; v_y int; v_other_course uuid; g jsonb; g1 jsonb;
        c0 record; v_url text; v_job uuid; v_ver int; v_draft int; v_e1 uuid; v_e2 uuid; v_unrel uuid; v_map jsonb; v_build text; v_n int; r jsonb; v_qp uuid;
begin
  -- ---------- item 1 ----------
  -- a bounded set of cheap candidates (own code printed, international view, the row's year printed), then the first that passes every gate
  for c0 in
    select i.id, i.course_id, c.provider_id, i.evidence_id, c.course_code, i.intake_year
      from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
      cross join lateral (select r.output from pipeline.reader_job_item_results r where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1) o
     where i.status = 'active' and i.intake_year is not null and upper(o.output->>'cricos') = upper(c.course_code)
       and o.output->'international_view' = 'true'::jsonb and (o.output->'year_presence'->'intake_years') @> to_jsonb(i.intake_year)
     order by i.id limit 60
  loop
    if security.intake_fill_gate_v2(c0.id, array['alpha 1'], 'This course starts in Alpha 1 each year.', null, false, v_fam, null) = '{}'::jsonb then
      v_ok := c0.id; v_course := c0.course_id; v_pid := c0.provider_id; v_ev := c0.evidence_id; v_code := c0.course_code; v_y := c0.intake_year;
      exit;
    end if;
  end loop;
  if v_ok is null then raise exception 'test setup: no intake passing every gate'; end if;

  -- (1) the current positive, through both signatures
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'This course starts in Alpha 1 each year.', null, false, v_fam, v_y);
  g1 := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'This course starts in Alpha 1 each year.', null, false, v_fam);
  if g <> '{}'::jsonb or g1 <> '{}'::jsonb then raise exception 'the current positive was held: % / %', g, g1; end if;

  -- (2a) the international view is not proved
  update pipeline.reader_job_results rr set output = rr.output || '{"international_view": false}'::jsonb
    from pipeline.reader_job_items i where i.evidence_id = v_ev and rr.evidence_id = i.evidence_id and rr.route = i.route and rr.reader_version = i.result_reader_version;
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam, v_y);
  g1 := security.intake_fill_gate_v1(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam);
  if g->>'hold' is distinct from 'INTERNATIONAL_VIEW_UNPROVED' or g1->>'hold' is distinct from 'INTERNATIONAL_VIEW_UNPROVED' then
    raise exception 'an unproved international view was not held: % / %', g, g1; end if;
  update pipeline.reader_job_results rr set output = rr.output || '{"international_view": true}'::jsonb
    from pipeline.reader_job_items i where i.evidence_id = v_ev and rr.evidence_id = i.evidence_id and rr.route = i.route and rr.reader_version = i.result_reader_version;

  -- (2b) the page excludes international students (configured words)
  delete from pipeline.reader_rules where field = 'all' and rule_key = 'capture_domestic_patterns';  -- rolled back: a clean slate for the test
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  values ('provider', v_pid, 'all', 'capture_domestic_patterns', '["\\mfixture-exclusion-word\\M"]'::jsonb, 'active', 's2100 test');
  update pipeline.reader_job_results set output = jsonb_set(output, '{text}', to_jsonb(coalesce(output->>'text', '') || ' fixture-exclusion-word'))
   where evidence_id = v_ev and route = 'page_text_v1';
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1 fixture-exclusion-word', null, false, v_fam, v_y);
  if g->>'hold' is distinct from 'AUDIENCE_INTERNATIONAL_EXCLUDED' then raise exception 'a page excluding international students was not held: %', g; end if;
  update pipeline.reader_rules set value = '["\\mother-fixture-word\\M"]'::jsonb
   where scope = 'provider' and provider_id = v_pid and field = 'all' and rule_key = 'capture_domestic_patterns';
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1 fixture-exclusion-word', null, false, v_fam, v_y);
  if g <> '{}'::jsonb then raise exception 'changing the configured exclusion words did not change the outcome: %', g; end if;

  -- (3) target year
  update pipeline.reader_job_results rr set output = rr.output || jsonb_build_object('year_presence', jsonb_build_object('intake_years', jsonb_build_array(v_y - 1), 'target_year', v_y))
    from pipeline.reader_job_items i where i.evidence_id = v_ev and rr.evidence_id = i.evidence_id and rr.route = i.route and rr.reader_version = i.result_reader_version;
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam, v_y);
  if g->>'hold' is distinct from 'TARGET_YEAR_UNPROVED' then raise exception 'a prior-year-only page was not held: %', g; end if;
  update pipeline.reader_job_results rr set output = rr.output || jsonb_build_object('year_presence', jsonb_build_object('intake_years', jsonb_build_array(v_y), 'target_year', v_y))
    from pipeline.reader_job_items i where i.evidence_id = v_ev and rr.evidence_id = i.evidence_id and rr.route = i.route and rr.reader_version = i.result_reader_version;
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam, v_y + 5);
  if g->>'hold' is distinct from 'TARGET_YEAR_UNPROVED' then raise exception 'a wrong explicit year was not held: %', g; end if;
  update pipeline.reader_job_results rr set output = rr.output || jsonb_build_object('year_presence', jsonb_build_object('intake_years', '[]'::jsonb, 'target_year', v_y))
    from pipeline.reader_job_items i where i.evidence_id = v_ev and rr.evidence_id = i.evidence_id and rr.route = i.route and rr.reader_version = i.result_reader_version;
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam, v_y);
  if g <> '{}'::jsonb then raise exception 'a page printing no year did not keep the calendar year: %', g; end if;

  -- (4) a different variant: the printed code also belongs to another active course of the university
  select c.id into v_other_course from catalogue.courses c where c.provider_id = v_pid and c.lifecycle_status = 'active' and c.id <> v_course order by c.id limit 1;
  if v_other_course is null then raise exception 'test setup: no second course at the university'; end if;
  insert into catalogue.course_registrations (id, course_id, scheme, registration_code, status)
  values (gen_random_uuid(), v_other_course, 'cricos', upper(v_code), 'active');
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam, v_y);
  if g->>'hold' is distinct from 'VARIANT_MISMATCH' then raise exception 'a different variant was not held: %', g; end if;
  delete from catalogue.course_registrations where course_id = v_other_course and lower(scheme) = 'cricos' and upper(registration_code) = upper(v_code);  -- rolled back

  -- (5) the page is another address on the same site, not the course's official page
  select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = v_ev;
  update pipeline.evidence_artifacts set source_url = regexp_replace(source_url, '[?#].*$', '') || '/s2100-another-page' where id = v_ev;
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam, v_y);
  if g->>'hold' is distinct from 'OFFICIAL_COURSE_BINDING_MISSING' then raise exception 'an unbound page was not held: %', g; end if;
  update pipeline.evidence_artifacts set source_url = v_url where id = v_ev;
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', null, false, v_fam, v_y);
  if g <> '{}'::jsonb then raise exception 'the control did not pass again after the fixtures: %', g; end if;

  -- (6) a hedged companion sentence is held; a course-specific sentence is taken
  delete from pipeline.reader_rules where field = 'intakes' and rule_key = 'deadline_hedge_patterns';  -- rolled back
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  values ('provider', v_pid, 'intakes', 'deadline_hedge_patterns', '["\\mfixture-hedge-word\\M"]'::jsonb, 'active', 's2100 test');
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', 'Applications close for fixture-hedge-word courses on 1 February.', true, v_fam, v_y);
  if g->>'deadline_hold' is distinct from 'DEADLINE_NOT_PROVED_FOR_COURSE' then raise exception 'a hedged companion sentence was not held: %', g; end if;
  g := security.intake_fill_gate_v2(v_ok, array['alpha 1'], 'alpha 1', 'Applications for ' || v_code || ' close on 1 February.', true, v_fam, v_y);
  if g <> '{}'::jsonb then raise exception 'a course-specific closing sentence was held: %', g; end if;

  -- ---------- item 2 ----------
  v_build := security.reader_build_intended_v1()->>'build';
  select j.id, (mm->>'provider_id')::uuid, (mm->>'mapping_version')::int into v_job, v_qp, v_ver
    from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id
    cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mm
   where j.route = 'fields_v1' and j.state = 'done' and j.reader_build = v_build and pg_input_is_valid(mm->>'mapping_version', 'integer')
     and (select count(distinct x.evidence_id) from pipeline.reader_job_item_results x
            join pipeline.coverage_course_pages cp on cp.evidence_id = x.evidence_id and cp.status = 'bound'
            join catalogue.courses co on co.id = cp.course_id and co.provider_id = (mm->>'provider_id')::uuid
           where x.job_id = j.id and x.status = 'ok') >= 2
   order by j.finished_at desc limit 1;
  if v_job is null then raise exception 'test setup: no finished job on the intended build with two bound results'; end if;
  select x.evidence_id into v_e1 from pipeline.reader_job_item_results x join pipeline.coverage_course_pages cp on cp.evidence_id = x.evidence_id and cp.status = 'bound'
    join catalogue.courses co on co.id = cp.course_id and co.provider_id = v_qp where x.job_id = v_job and x.status = 'ok' order by x.evidence_id limit 1;
  select x.evidence_id into v_e2 from pipeline.reader_job_item_results x join pipeline.coverage_course_pages cp on cp.evidence_id = x.evidence_id and cp.status = 'bound'
    join catalogue.courses co on co.id = cp.course_id and co.provider_id = v_qp where x.job_id = v_job and x.status = 'ok' and x.evidence_id <> v_e1 order by x.evidence_id limit 1;
  select j.id into v_unrel from pipeline.reader_jobs j where j.route = 'fields_v1' and j.state = 'done' and j.reader_build = v_build and j.id <> v_job
     and not exists (select 1 from pipeline.reader_job_manifests mf cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mm
                      where mf.job_id = j.id and mm->>'provider_id' = v_qp::text)
   order by j.finished_at desc limit 1;
  if v_unrel is null then raise exception 'test setup: no unrelated finished job'; end if;

  -- fixture: a draft declaring a fee period and a year context; the job names it with the draft's own digest; known results
  select v.mapping into v_map from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_qp and v.version = v_ver;
  v_map := v_map || jsonb_build_object('fee', coalesce(case when jsonb_typeof(v_map->'fee') = 'object' then v_map->'fee' end, '{}'::jsonb) || jsonb_build_object('period', 'year'),
                                       'year_context', coalesce(v_map->'year_context', '[]'::jsonb));
  v_draft := (security.uni_adapter_mapping_save_v1(v_qp, v_map, 'draft', null, 's2100 test draft', 's2100 test')->>'version')::int;
  update pipeline.reader_job_results rr set output = rr.output || jsonb_build_object('fee', jsonb_build_object('amount', 1234, 'year', '2027'), 'fee_period', 'year',
         'd74_proof', jsonb_build_object('rows', jsonb_build_array(jsonb_build_object('field', 'fees', 'checks', jsonb_build_object('quote_on_page', true)))))
    from pipeline.reader_job_items i where i.job_id = v_job and i.evidence_id = v_e1
     and rr.evidence_id = i.evidence_id and rr.route = i.route and rr.reader_version = i.result_reader_version;
  update pipeline.reader_job_results rr set output = rr.output || jsonb_build_object('fee', null)
    from pipeline.reader_job_items i where i.job_id = v_job and i.evidence_id = v_e2
     and rr.evidence_id = i.evidence_id and rr.route = i.route and rr.reader_version = i.result_reader_version;
  perform security.mapping_qualify_case_set_v1(v_qp, v_draft, 'fees', v_e2, null, true, 's2100 must-be-empty case');
  perform security.mapping_qualify_case_set_v1(v_qp, v_draft, 'fees', v_e1, '{"amount": 1234, "period": "year", "year": "2027"}'::jsonb, false, 's2100 positive case');
  select count(*) into v_n from pipeline.uni_adapter_mapping_versions where provider_id = v_qp;

  -- (7) same provider, version and build, a different manifest mapping digest: refused before any case
  update pipeline.reader_job_manifests set mappings = (select jsonb_agg(case when mm->>'provider_id' = v_qp::text
                                                                             then mm || jsonb_build_object('mapping_version', v_draft, 'mapping_sha256', md5('s2100 other mapping content'))
                                                                             else mm end) from jsonb_array_elements(mappings) mm) where job_id = v_job;
  begin
    perform security.uni_adapter_mapping_qualify_cases_v1(v_qp, v_draft, v_job, 's2100 test');
    raise exception 'a job with a different manifest mapping digest was accepted';
  exception when sqlstate '22023' then
    if sqlerrm not like '%manifest mapping digest%' then raise exception 'a differing digest was refused for another reason: %', sqlerrm; end if;
  end;
  if (select count(*) from pipeline.uni_adapter_mapping_versions where provider_id = v_qp) <> v_n then raise exception 'a refused digest saved a successor'; end if;

  -- (8) an unrelated finished job: refused
  begin
    perform security.uni_adapter_mapping_qualify_cases_v1(v_qp, v_draft, v_unrel, 's2100 test');
    raise exception 'an unrelated finished job was accepted';
  exception when sqlstate '22023' then null;
  end;
  if (select count(*) from pipeline.uni_adapter_mapping_versions where provider_id = v_qp) <> v_n then raise exception 'an unrelated job saved a successor'; end if;

  -- the job now carries the draft's own digest
  update pipeline.reader_job_manifests set mappings = (select jsonb_agg(case when mm->>'provider_id' = v_qp::text
                                                                             then mm || jsonb_build_object('mapping_sha256', encode(sha256(convert_to(v_map::text, 'UTF8')), 'hex'))
                                                                             else mm end) from jsonb_array_elements(mappings) mm) where job_id = v_job;
  if (select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_qp and v.version = v_draft)
     is distinct from encode(sha256(convert_to(v_map::text, 'UTF8')), 'hex') then raise exception 'test setup: the draft digest is not the saved mapping''s'; end if;

  -- (9) a wrong explicit year: not passed, no successor
  perform security.mapping_qualify_case_set_v1(v_qp, v_draft, 'fees', v_e1, '{"amount": 1234, "period": "year", "year": "1999"}'::jsonb, false, 's2100 wrong year');
  r := security.uni_adapter_mapping_qualify_cases_v1(v_qp, v_draft, v_job, 's2100 test');
  if (r->'modules'->'fees'->>'passed')::boolean or r->'saved'->>'successor_version' is not null then raise exception 'a wrong explicit year passed: %', r; end if;
  -- (10) a wrong explicit period: not passed, no successor
  perform security.mapping_qualify_case_set_v1(v_qp, v_draft, 'fees', v_e1, '{"amount": 1234, "period": "fixture-period", "year": "2027"}'::jsonb, false, 's2100 wrong period');
  r := security.uni_adapter_mapping_qualify_cases_v1(v_qp, v_draft, v_job, 's2100 test');
  if (r->'modules'->'fees'->>'passed')::boolean or r->'saved'->>'successor_version' is not null then raise exception 'a wrong explicit period passed: %', r; end if;
  if (select count(*) from pipeline.uni_adapter_mapping_versions where provider_id = v_qp) <> v_n then raise exception 'a failed case saved a successor'; end if;

  -- (11) the version's own digest and correct cases: a qualified successor
  perform security.mapping_qualify_case_set_v1(v_qp, v_draft, 'fees', v_e1, '{"amount": 1234, "period": "year", "year": "2027"}'::jsonb, false, 's2100 positive case');
  r := security.uni_adapter_mapping_qualify_cases_v1(v_qp, v_draft, v_job, 's2100 test');
  if not (r->'modules'->'fees'->>'passed')::boolean or r->'saved'->>'successor_version' is null then raise exception 'the bound draft did not qualify: %', r; end if;
  if r->'modules'->'fees'->'binding'->>'manifest_mapping_sha256' is distinct from encode(sha256(convert_to(v_map::text, 'UTF8')), 'hex') then
    raise exception 'the binding does not record the version''s digest: %', r->'modules'->'fees'->'binding'; end if;

  raise exception 'CF-DBTEST-PASSED s2100: international view, exclusion words, target year, variant and binding held before a calendar fill; hedged companion held, course-specific taken; differing manifest digest, unrelated job, wrong year and wrong period refused with no successor; own digest qualifies';
end $t$;
