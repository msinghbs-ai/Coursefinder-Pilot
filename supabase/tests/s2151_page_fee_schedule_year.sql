-- CF-247 s2151 A course-page fee printed with no year takes its year only from the university's registered fee list (COORD-S1 release 115b), rolled back.
-- Western Sydney, the release's proof courses: readings of their bound course pages with year_basis fee_schedule (the reader's fee.year_from_schedule
-- route) are written through the governed writer (security.reader_job_admit_fees_governed_v2):
--   (1) without the reader rule fees.page_fee_validated_by_schedule nothing is written; every reading is held TARGET_YEAR_UNPROVED;
--   (2) with the rule naming the 2027 undergraduate and postgraduate lists: 121423D and 121424C $40,061, 0101791 $39,646, 121468B $36,515,
--       121430E $19,559 and 121442A $41,304 are written for 2027, noted indicative with the list, and both evidence ids are recorded; 121432C
--       ($37,141, in neither list) is held PAGE_FEE_NOT_IN_YEAR_LIST and nothing is written for it;
--   (3) a course with its own row in the list keeps the list value (held FIELD_ALREADY_FILLED, the list row unchanged);
--   (4) D74 (security.d74_fee_proofs_v2) never holds these readings TARGET_YEAR_UNPROVED for want of a printed year, and holds 121432C
--       PAGE_FEE_NOT_IN_YEAR_LIST.
-- A missing prerequisite fails the test (s2151-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_prov uuid; v_job uuid := gen_random_uuid(); v_job2 uuid := gen_random_uuid(); v_courses uuid[]; r jsonb; n int; x record; v_own record;
        want jsonb := '{"121423D":40061,"121424C":40061,"0101791":39646,"121468B":36515,"121430E":19559,"121442A":41304,"121432C":37141}'::jsonb;
        v_reasons jsonb;
begin
  select c.provider_id into v_prov from catalogue.courses c where c.course_code = '121423D' and exists (
    select 1 from pipeline.fee_schedule_registrations f where f.schedule_key = 'wsu_ug_2027') limit 1;
  if v_prov is null then raise exception 's2151-setup: Western Sydney or its 2027 list is missing'; end if;
  if exists (select 1 from pipeline.reader_rules where scope = 'provider' and provider_id = v_prov and field = 'fees' and rule_key = 'page_fee_validated_by_schedule' and state = 'active') then
    raise exception 's2151-setup: the rule is already set; (1) cannot run';
  end if;
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason, finished_at)
  values (v_job, 'fields_v1', 's2151-test', '-', 7, 'done', 's2151-test', 's2151 rolled-back test', now());
  insert into pipeline.reader_job_results (job_id, evidence_id, route, reader_version, status, output, recorded_at, evidence_sha256)
  select v_job, g.evidence_id, 'fields_v1', 's2151-test', 'ok',
         jsonb_build_object('cricos', c.course_code, 'international_view', true, 'fee_status', 'read', 'fee_period', 'year',
                            'fee', jsonb_build_object('amount', (want->>c.course_code)::numeric, 'year', 2027, 'year_basis', 'fee_schedule',
                                                      'quote', 'Indicative annual fee Commonwealth Supported Places (CSP) AUD $' || to_char((want->>c.course_code)::numeric, 'FM99,999'))),
         now(), e.content_hash
    from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
    left join pipeline.evidence_artifacts e on e.id = g.evidence_id
   where c.provider_id = v_prov and want ? c.course_code;
  get diagnostics n = row_count;
  if n <> 7 then raise exception 's2151-setup: % of 7 courses have a bound page', n; end if;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status)
  select job_id, evidence_id, route, reader_version, 'new', 'ok' from pipeline.reader_job_results where job_id = v_job;
  select array_agg(distinct g.course_id) into v_courses from pipeline.reader_job_results i join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id where i.job_id = v_job;
  if exists (select 1 from catalogue.course_fees f where f.course_id = any (v_courses) and f.fee_year = 2027 and f.audience = 'international' and f.status = 'active') then
    raise exception 's2151-setup: a proof course already has a 2027 international fee';
  end if;

  -- (1) no rule: nothing written
  r := security.reader_job_admit_fees_governed_v2(v_job, 's2151-test', v_courses);
  if coalesce(jsonb_array_length(r->'admit'->'admit'->'rows'), 0) + coalesce(jsonb_array_length(r->'admit'->'rows'), 0) > 0 then raise exception '(1) rows reached the writer without the rule: %', left(r::text, 600); end if;
  if (select count(*) from jsonb_array_elements(coalesce(r->'admit'->'page_fee_year_held', '[]')) h where h->>'reason' = 'TARGET_YEAR_UNPROVED') <> 7 then
    raise exception '(1) not 7 held TARGET_YEAR_UNPROVED: %', left(r::text, 800);
  end if;
  if exists (select 1 from catalogue.course_fees f where f.course_id = any (v_courses) and f.fee_year = 2027 and f.audience = 'international' and f.status = 'active') then
    raise exception '(1) a fee was written without the rule';
  end if;

  -- (2) the rule (configuration, as COORD-S1 sets it)
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  values ('provider', v_prov, 'fees', 'page_fee_validated_by_schedule', '["wsu_ug_2027","wsu_pg_2027"]'::jsonb, 'active', 's2151 rolled-back test');
  r := security.reader_job_admit_fees_governed_v2(v_job, 's2151-test', v_courses);
  for x in select c.course_code, f.amount, f.notes, f.id from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
            where f.course_id = any (v_courses) and f.fee_year = 2027 and f.audience = 'international' and f.status = 'active' loop
    if x.course_code = '121432C' then raise exception '(2) 121432C was written'; end if;
    if x.amount <> (want->>x.course_code)::numeric then raise exception '(2) % written % not %', x.course_code, x.amount, want->>x.course_code; end if;
    if x.notes not like 'indicative: the course page prints no year; year 2027 from the university''s fee list wsu\__g\_2027%' then raise exception '(2) % notes: %', x.course_code, x.notes; end if;
    if not exists (select 1 from pipeline.fee_page_year_proofs p where p.fee_id = x.id and p.schedule_evidence_id is not null and p.page_evidence_id is not null and p.job_id = v_job) then
      raise exception '(2) % has no proof row with both evidence ids', x.course_code;
    end if;
  end loop;
  select count(*) into n from catalogue.course_fees f where f.course_id = any (v_courses) and f.fee_year = 2027 and f.audience = 'international' and f.status = 'active';
  if n <> 6 then raise exception '(2) % of 6 written: %', n, left(r::text, 1500); end if;
  if not exists (select 1 from jsonb_array_elements(r->'admit'->'page_fee_year_held') h join catalogue.courses c on c.id = (h->>'course_id')::uuid
                  where c.course_code = '121432C' and h->>'reason' = 'PAGE_FEE_NOT_IN_YEAR_LIST') then raise exception '(2) 121432C not held PAGE_FEE_NOT_IN_YEAR_LIST: %', r->'admit'->'page_fee_year_held'; end if;

  -- (3) a course with its own row in the 2027 list keeps it
  select c.id, c.course_code, f.id fee_id, f.amount, g.evidence_id into v_own
    from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
    join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
   where c.provider_id = v_prov and f.fee_year = 2027 and f.audience = 'international' and f.status = 'active' and f.notes like '%wsu_ug_2027%'
   order by c.course_code limit 1;
  if v_own.id is null then raise exception 's2151-setup: no course with its own 2027 list row and a bound page'; end if;
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason, finished_at)
  values (v_job2, 'fields_v1', 's2151-test-2', '-', 1, 'done', 's2151-test', 's2151 rolled-back test', now());
  insert into pipeline.reader_job_results (job_id, evidence_id, route, reader_version, status, output, recorded_at)
  values (v_job2, v_own.evidence_id, 'fields_v1', 's2151-test-2', 'ok', jsonb_build_object('cricos', v_own.course_code, 'international_view', true, 'fee_period', 'year',
          'fee', jsonb_build_object('amount', 40061, 'year', 2027, 'year_basis', 'fee_schedule', 'quote', 'Indicative annual fee AUD $40,061')), now());
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status)
  values (v_job2, v_own.evidence_id, 'fields_v1', 's2151-test-2', 'new', 'ok');
  r := security.reader_job_admit_fees_governed_v2(v_job2, 's2151-test', array[v_own.id]);
  if not exists (select 1 from jsonb_array_elements(r->'admit'->'page_fee_year_held') h where h->>'reason' = 'FIELD_ALREADY_FILLED') then raise exception '(3) not held FIELD_ALREADY_FILLED: %', left(r::text, 800); end if;
  if not exists (select 1 from catalogue.course_fees f where f.id = v_own.fee_id and f.status = 'active' and f.amount = v_own.amount) then raise exception '(3) the list value changed'; end if;

  -- (4) D74 mirror: the job's manifest names the university's active fees mapping (D74 reads only pages of a manifest's universities)
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, fee_year, mappings, items, items_count, settings_json_sha256)
  values (v_job, 'fields_v1', array['fees'], 's2151-test', 2027,
          jsonb_build_array(jsonb_build_object('provider_id', v_prov, 'mapping_version',
            (select m.version from pipeline.uni_adapter_mapping_versions m where m.provider_id = v_prov and m.state = 'active' order by m.version desc limit 1))),
          '[]'::jsonb, 7, 's2151-test');
  select jsonb_object_agg(c.course_code, v.reason) into v_reasons
    from security.d74_fee_proofs_v2(v_prov, v_job, 2027) v join catalogue.courses c on c.id = v.course_id;
  if v_reasons is null then raise exception '(4) D74 returned no rows for the job'; end if;
  if exists (select 1 from jsonb_each_text(v_reasons) e where e.value = 'TARGET_YEAR_UNPROVED') then raise exception '(4) D74 held a fee list reading TARGET_YEAR_UNPROVED: %', v_reasons; end if;
  if v_reasons->>'121432C' is distinct from 'PAGE_FEE_NOT_IN_YEAR_LIST' then raise exception '(4) D74 did not hold 121432C PAGE_FEE_NOT_IN_YEAR_LIST: %', v_reasons; end if;
  raise notice 's2151 D74 reasons: %', v_reasons;
  raise exception 'CF-DBTEST-PASSED s2151 (D74 reasons %)', v_reasons;
end $t$;
