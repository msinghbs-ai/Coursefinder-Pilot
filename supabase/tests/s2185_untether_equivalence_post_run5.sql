-- CF-247 s2185 Untether-Equivalence (COORD-S1 releases 196 §1, 197 §1, 200 §3 to §5, 201 §2, §3 and §5; acceptance cases T08, T14, T17, T18, T19,
-- T20): the post-run-5 change set measured on live rows, rolled back. No university, address, course code, amount, currency or year is written here:
-- rows are chosen by their shape, and every comparison is against another live row.
--   (a) definitions: each replaced function carries its change, the setting entry.scale_max is registered empty, COUNTRY_NOT_CONFIGURED is registered.
--   (b) T20: a reading for a course whose university's country has no active admission row (one country outside d74.countries has its row switched
--       off inside this transaction, then on again) is held COUNTRY_NOT_CONFIGURED by the one fee writer;
--       nothing is written.
--   (c) T20: every university of a country D74 reads (setting d74.countries) gets its country's currency and at least one register, and no active
--       tuition fee of those universities has another currency (so D74 and the fee writer write what they wrote before).
--   (d) T14: a reading of the very copy a fee was withdrawn from (its value_withdraw receipt), with the same amount and basis, is held
--       withdrawn_from_this_copy; nothing is written. Every active campus with a name unique to its university is found by
--       security.intake_named_campus_v1.
--   (e) T18: the fee read-back over a sample of 10 active fees (each asks both consumers) (classes printed; before the change the same sample is measured on live for the ITEM).
--   (f) T17 and T19: the pending revisions the next queue run acknowledges (with a search document) and leaves pending (without one) are counted;
--       T08: with the setting empty none of the 40 latest country-table reads leaves a row out as scale_out_of_range.
--   (g) nothing else moves: active fee and start counts are the same before and after (b) and (d).
-- Ends with CF-DBTEST-PASSED and the measures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare n_fee0 bigint; n_fee1 bigint; n_int0 bigint; n_int1 bigint; b record; d record; rb jsonb; rd jsonb; src uuid; m jsonb := '{}'::jsonb;
        n bigint; k bigint; cls jsonb; v_scale bigint; v_prov bigint;
begin
  -- (a)
  if pg_get_functiondef('security.aer_matrix_machine_exclusions_v1(uuid)'::regprocedure) not like '%''scale_out_of_range''%'
     or pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) not like '%intake_named_campus_v1%'
     or pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure) not like '%''withdrawn_from_this_copy''%'
     or pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure) not like '%''COUNTRY_NOT_CONFIGURED''%'
     or pg_get_functiondef('security.search_refresh_requested_v1()'::regprocedure) not like '%refresh_revision_ack_v1%'
     or pg_get_functiondef('security.fee_readback_v2(uuid)'::regprocedure) not like '%fee_headline_current_v1%'
     or pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure) not like '%course_under_a_year_v1%'
     or pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure) not like '%''COUNTRY_NOT_CONFIGURED''%'
     or pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure) not like '%any(scope.registers)%'
     or pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure) not like '%provider_country_currency_v1(p_provider)%'
     or pg_get_functiondef('security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure) not like '%''not_published_for_year''); end if;%' then
    raise exception 's2185 (a): a replaced definition lacks its change'; end if;
  if not exists (select from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'entry.scale_max' and value = '[]'::jsonb and used_by is not null and unit is not null)
     or not exists (select from pipeline.admission_reason_catalogue where reason = 'COUNTRY_NOT_CONFIGURED') then
    raise exception 's2185 (a): setting or reason not registered'; end if;
  select count(*) into n_fee0 from catalogue.course_fees where status = 'active';
  select count(*) into n_int0 from catalogue.course_intakes where status = 'active';
  select g.source_id into src from search.enrichment_source_gates g
   where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved' order by g.source_id limit 1;

  -- (b)
  -- every live course's country has an active row today, so one country D74 does not read (setting d74.countries) has its row switched off inside
  -- this rolled-back transaction, and switched back before (c)
  select c.id course_id, p.country_id into b from catalogue.courses c join catalogue.providers p on p.id = c.provider_id join ref.countries co on co.id = p.country_id
   where c.lifecycle_status = 'active'
     and exists (select from pipeline.coverage_admission_countries a where a.country_id = p.country_id and a.active)
     and co.iso_alpha2 not in (select jsonb_array_elements_text(security.toolset_setting('pipeline', 'd74.countries')))
   order by c.id limit 1;
  if b.course_id is null then raise exception 's2185 (b): no course of a country outside d74.countries to measure'; end if;
  update pipeline.coverage_admission_countries set active = false where country_id = b.country_id;
  rb := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', b.course_id, 'fee_year', extract(year from now())::int + 1,
          'audience', 'international', 'fee_type', 'provider_current_tuition', 'amount', 1000, 'period', 'year', 'source_id', src, 'source_fee_key', 's2185-db-test-b')),
          null, 's2185 db test (b), rolled back');
  update pipeline.coverage_admission_countries set active = true where country_id = b.country_id;
  if rb->'counts' <> '{"held:COUNTRY_NOT_CONFIGURED": 1}'::jsonb then raise exception 's2185 (b): not held COUNTRY_NOT_CONFIGURED: %', rb->'counts'; end if;
  m := m || jsonb_build_object('b', rb->'counts');

  -- (c)
  select count(*), count(*) filter (where security.provider_country_currency_v1(p.id) is null or cardinality(security.provider_country_registers_v1(p.id)) = 0)
    into n, k
    from catalogue.providers p join ref.countries c on c.id = p.country_id
   where c.iso_alpha2 in (select jsonb_array_elements_text(security.toolset_setting('pipeline', 'd74.countries')));
  if n = 0 or k <> 0 then raise exception 's2185 (c): % of % D74 universities lack a currency or register', k, n; end if;
  select count(*) into k from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id join catalogue.providers p on p.id = c.provider_id
    join ref.countries co on co.id = p.country_id
   where f.status = 'active' and f.fee_type = 'provider_current_tuition'
     and co.iso_alpha2 in (select jsonb_array_elements_text(security.toolset_setting('pipeline', 'd74.countries')))
     and trim(f.currency_code) is distinct from security.provider_country_currency_v1(p.id);
  if k <> 0 then raise exception 's2185 (c): % active tuition fees of D74 universities carry another currency than their country''s', k; end if;
  m := m || jsonb_build_object('c', jsonb_build_object('d74_universities', n, 'fees_other_currency', k));

  -- (d)
  select (e.detail->'before') bf into d from pipeline.admin_control_events e join catalogue.course_fees f on f.id::text = e.target
   where e.area = 'fees' and e.action = 'value_withdraw' and f.status = 'inactive' and e.detail#>>'{before,basis}' = 'annual'
     and e.detail#>>'{before,evidence_id}' is not null and f.source_id is not null
     and exists (select from search.enrichment_source_gates g where g.source_id = f.source_id and g.projection_code = 'courses' and g.domain_code = f.fee_type and g.gate_status = 'approved')
     and not exists (select from pipeline.admin_control_events r where r.action = 'value_restore' and r.detail->>'receipt_id' = e.id::text)
   order by e.id desc limit 1;
  if d.bf is null then raise exception 's2185 (d): no withdrawn annual fee with its copy to measure'; end if;
  rd := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', d.bf->>'course_id', 'fee_year', (d.bf->>'fee_year')::int,
          'audience', d.bf->>'audience', 'fee_type', d.bf->>'fee_type', 'amount', (d.bf->>'amount')::numeric, 'period', 'year',
          'currency_code', d.bf->>'currency_code', 'source_id', d.bf->>'source_id', 'source_fee_key', d.bf->>'source_fee_key', 'evidence_id', d.bf->>'evidence_id')),
          null, 's2185 db test (d), rolled back');
  if rd->'counts' <> '{"held:withdrawn_from_this_copy": 1}'::jsonb then raise exception 's2185 (d): a withdrawn fee would be written again from its copy: %', rd->'counts'; end if;
  select count(*), count(*) filter (where security.intake_named_campus_v1(c.provider_id, c.name) is distinct from c.id) into n, k
    from catalogue.campuses c where c.status = 'active'
     and (select count(*) from catalogue.campuses o where o.provider_id = c.provider_id and o.status = 'active' and lower(btrim(o.name)) = lower(btrim(c.name))) = 1;
  if k <> 0 then raise exception 's2185 (d): % of % uniquely named campuses are not found by their own name', k, n; end if;
  m := m || jsonb_build_object('d', jsonb_build_object('fee', rd->'counts', 'campuses_found', n));

  -- (g)
  select count(*) into n_fee1 from catalogue.course_fees where status = 'active';
  select count(*) into n_int1 from catalogue.course_intakes where status = 'active';
  if n_fee1 <> n_fee0 or n_int1 <> n_int0 then raise exception 's2185 (g): active fees % to %, starts % to %', n_fee0, n_fee1, n_int0, n_int1; end if;
  m := m || jsonb_build_object('g', jsonb_build_object('active_fees', n_fee1, 'active_starts', n_int1));

  -- (e)
  select jsonb_object_agg(z.c, z.n) into cls from (
    select coalesce(x->>'class', '?') || coalesce(':' || (x->>'reason'), '') c, count(*) n
      from (select security.fee_readback_v2(f.id) x from catalogue.course_fees f
             where f.status = 'active' and f.fee_type = 'provider_current_tuition' order by f.id limit 10) s group by 1) z;
  m := m || jsonb_build_object('e', cls);

  -- (f)
  select count(*) filter (where exists (select from search.course_documents doc where doc.course_id = v.course_id)),
         count(*) filter (where not exists (select from search.course_documents doc where doc.course_id = v.course_id))
    into n, k from pipeline.refresh_revisions v where v.state = 'pending' and v.projection_contract = 'courses';
  m := m || jsonb_build_object('f', jsonb_build_object('pending_acknowledged_next_run', n, 'pending_without_document', k));
  select count(*), count(*) filter (where security.aer_matrix_machine_exclusions_v1(a.run_id)->'by_rule' ? 'scale_out_of_range')
    into v_prov, v_scale from (select run_id from pipeline.aer_matrix_machine_admissions where run_id is not null group by run_id order by max(created_at) desc limit 40) a;
  if v_scale <> 0 then raise exception 's2185 (f): % reads leave a row out as scale_out_of_range while the setting is empty', v_scale; end if;
  m := m || jsonb_build_object('f_t08', jsonb_build_object('reads_checked', v_prov, 'scale_out_of_range', v_scale));

  raise exception 'CF-DBTEST-PASSED s2185 %', m;
end $t$;
