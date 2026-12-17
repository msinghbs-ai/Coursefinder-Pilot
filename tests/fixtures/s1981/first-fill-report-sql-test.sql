-- Guards: CF-247 s1981 (COORD-S1 #3402 items 2 and 3): first-fill fee basis from the page's own quote, and report mode; with the s1966 part 2 cases kept.
-- One rolled-back transaction after both s1966 migrations. Prints PASS/FAIL lines.
begin;
do $t$
declare c record; e uuid := gen_random_uuid(); j uuid := gen_random_uuid(); j2 uuid := gen_random_uuid(); v int; dg text; b text := 'f1e2d3c4b5a6';
        sha text := repeat('ab', 32); v_url text := 'https://uni.invalid/courses/s1966-fixture'; outp text; o jsonb; r record; ok_fee boolean;
begin
  select x.id, x.provider_id, x.course_code into c from catalogue.courses x
   where x.course_code ~ '^[0-9]{6}[0-9A-Z]$' and exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = x.provider_id) limit 1;
  select max(m.version) into v from pipeline.uni_adapter_mapping_versions m where m.provider_id = c.provider_id;
  select encode(sha256(convert_to(m.mapping::text, 'UTF8')), 'hex') into dg from pipeline.uni_adapter_mapping_versions m where m.provider_id = c.provider_id and m.version = v;
  insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, content_hash, storage_path, metadata) values (e, c.id, 'provider_course_page_text', v_url, sha, 'fixture/s1966', '{}');
  insert into pipeline.coverage_course_pages (course_id, provider_id, url, status, evidence_id) values (c.id, c.provider_id, v_url, 'bound', e)
  on conflict (course_id) do update set status = 'bound', evidence_id = e, url = excluded.url;
  set local session_replication_role = replica;  -- the fixture fee stands for a live admitted one; the fee write gates are not under test here
  insert into catalogue.course_fees (course_id, fee_year, audience, fee_type, amount, currency_code, basis, status, last_verified_at)
  values (c.id, 2027, 'international', 'provider_current_tuition', 41000, 'AUD', 'annual', 'active', now() + interval '1 day');
  set local session_replication_role = origin;
  insert into pipeline.reader_build_confirmations (build, reason, confirmed_by) values (b, 's1966 fixture', 'fixture');
  outp := $j${"ok": true, "cricos": "@CODE@", "fee": {"amount": 42000, "quote": "Tuition fee 2027: A$42,000 per year", "year": 2027}, "fee_status": "read", "fee_period": "year",
    "intakes": [{"period": "1 March", "campus": "", "date": "2027-03-01", "year": 2027, "kind": "dated", "quote": "1 March 2027"}], "intake_status": "read",
    "typed_candidates": [
     {"v": "typed-candidate-v1", "field": "fees", "ordinal": 1, "disposition": "candidate", "holds": [], "missing": [], "identity": {"provider_id": "@P@", "course_id": null, "printed_codes": []},
      "audience": "international", "target_year": 2027, "observed_year": {"value": 2027, "basis": "quote", "quote": "Tuition fee 2027: A$42,000"},
      "value": {"amount": "42000", "currency": "@CUR@", "basis": "year", "basis_quote": null, "fee_role": "tuition", "fee_role_basis": "line"},
      "evidence": {"evidence_id": "@E@", "source_sha256": "@SHA@", "role": "provider_course_page_text", "url": "@URL@"}, "mapping": {"id": "@P@", "version": @V@, "digest": "@DG@"},
      "reader": {"build": "@B@"}, "proof": {"audience": "heading", "role": "line", "direct": true, "words": []}},
     {"v": "typed-candidate-v1", "field": "intakes", "ordinal": 1, "disposition": "candidate", "holds": [], "missing": [], "identity": {"provider_id": "@P@", "course_id": null, "printed_codes": []},
      "audience": "international", "target_year": 2027, "observed_year": {"value": 2027, "basis": "quote", "quote": "1 March 2027"},
      "value": {"date": "2027-03-01", "period": "1 March", "kind": "dated", "date_role": "commencement", "date_role_basis": "line", "campuses": [], "campus_scope": "unstated"},
      "evidence": {"evidence_id": "@E@", "source_sha256": "@SHA@", "role": "provider_course_page_text", "url": "@URL@"}, "mapping": {"id": "@P@", "version": @V@, "digest": "@DG@"},
      "reader": {"build": "@B@"}, "proof": {"audience": "heading", "role": "line", "direct": true, "words": []}}]}$j$;
  outp := replace(replace(replace(replace(replace(replace(replace(replace(outp, '@CODE@', c.course_code), '@P@', c.provider_id::text), '@E@', e::text), '@SHA@', sha), '@URL@', v_url), '@V@', v::text), '@DG@', dg), '@B@', b);
  -- job 1: both values proved; job 2: the fee names another currency
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason, reader_build) values
    (j, 'fields_v1', 's1966-fixture-a', 'a', 1, 'done', 'fixture', 'fixture', b), (j2, 'fields_v1', 's1966-fixture-b', 'a', 1, 'done', 'fixture', 'fixture', b);
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, fee_year, mappings, items, items_count, settings_json_sha256, requested_fields)
  select x.j, 'fields_v1', '{}', x.rv, 2027, jsonb_build_array(jsonb_build_object('provider_id', c.provider_id, 'mapping_version', v)), '[]', 1, 'fixture',
         jsonb_build_array(jsonb_build_object('job_id', x.j, 'evidence_id', e, 'variant', null, 'provider_id', c.provider_id, 'course_id', c.id, 'target_year', 2027, 'fields', '["fees", "intakes"]'::jsonb))
    from (values (j, 's1966-fixture-a'), (j2, 's1966-fixture-b')) x(j, rv);
  insert into pipeline.reader_job_results (job_id, evidence_id, route, reader_version, status, output, reader_build) values
    (j, e, 'fields_v1', 's1966-fixture-a', 'ok', replace(outp, '@CUR@', 'AUD')::jsonb, b), (j2, e, 'fields_v1', 's1966-fixture-b', 'ok', replace(outp, '@CUR@', 'USD')::jsonb, b);
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status) values
    (j, e, 'fields_v1', 's1966-fixture-a', 'new', 'ok'), (j2, e, 'fields_v1', 's1966-fixture-b', 'new', 'ok');

  -- switched off: the writers' filter is as before
  if security.typed_allows_v1(j, e, c.id, c.provider_id, 'fees', 1, '1') then raise notice 'PASS 1 switched off: every value goes as before'; else raise notice 'FAIL 1'; end if;
  insert into pipeline.typed_admission_switches (provider_id, field, switched_on, reason, set_by)
  values (c.provider_id, 'fees', true, 's1966 fixture', 'fixture'), (c.provider_id, 'intakes', true, 's1966 fixture', 'fixture');
  o := security.typed_live_v1(j, jsonb_build_object('evidence_id', e, 'variant', null, 'provider_id', c.provider_id, 'course_id', c.id, 'target_year', 2027), replace(outp, '@CUR@', 'AUD')::jsonb, b);
  if o->>'bound_course_id' = c.id::text and o->>'fee_basis' = 'year' and o->>'currency' = 'AUD' and o->>'evidence_role' = 'provider_course_page_text' and o->>'mapping_digest' = dg
     and o->>'reader_build' = b and o->'stops' = '[]'::jsonb then raise notice 'PASS 2 live values read from the database'; else raise notice 'FAIL 2 %', o; end if;
  perform security.typed_job_record_v1(j);
  perform security.typed_job_record_v1(j2);
  perform security.typed_job_record_v1(j);  -- once only
  select string_agg(x.field || '=' || x.outcome, ',' order by x.field) into outp from pipeline.typed_field_outcomes x where x.job_id = j;
  if outp = 'fees=admit,intakes=admit' and (select count(*) from pipeline.typed_field_outcomes x where x.job_id = j) = 2 then raise notice 'PASS 3 both fields admit, recorded once'; else raise notice 'FAIL 3 %', outp; end if;
  if security.typed_allows_v1(j, e, c.id, c.provider_id, 'fees', 1, '42000') and not security.typed_allows_v1(j, e, c.id, c.provider_id, 'fees', 1, '41000')
     and security.typed_allows_v1(j, e, c.id, c.provider_id, 'intakes', 1, '2027-03-01') and not security.typed_allows_v1(j, e, c.id, c.provider_id, 'intakes', 2, '2027-03-01')
  then raise notice 'PASS 4 only the gated value and ordinal go'; else raise notice 'FAIL 4'; end if;
  select x.outcome, x.reasons into r from pipeline.typed_field_outcomes x where x.job_id = j2 and x.field = 'fees';
  if r.outcome = 'held' and not security.typed_allows_v1(j2, e, c.id, c.provider_id, 'fees', 1, '42000') and security.typed_allows_v1(j2, e, c.id, c.provider_id, 'intakes', 1, '2027-03-01')
     and exists (select 1 from pipeline.typed_field_outcomes x cross join lateral jsonb_array_elements(x.held) h where x.job_id = j2 and x.field = 'fees' and h->'reasons' ? 'currency_differs')
  then raise notice 'PASS 5 a held fee beside a good intake: the intake goes, the fee says why'; else raise notice 'FAIL 5 %', r; end if;
  -- the writers take only what the gate let go (their own gates, locks and fence still decide)
  select count(*) > 0 into ok_fee from pipeline.reader_job_item_results res where res.job_id = j;
  if pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure) ~ 'perform security\.typed_job_record_v1\(p_job\)'
     and pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) ~ 'typed_allows_v1\(p_job, res\.evidence_id, g\.course_id, c\.provider_id, ''intakes'', x\.ord::int' and ok_fee
  then raise notice 'PASS 6 both writers record first and filter by the typed outcome'; else raise notice 'FAIL 6'; end if;
  -- a superseded page is not read
  insert into pipeline.evidence_artifacts (entity_id, evidence_type, source_url, content_hash, storage_path, metadata, supersedes_evidence_id) values (c.id, 'provider_course_page_text', v_url, repeat('cd', 32), 'fixture/s1966b', '{}', e);
  delete from pipeline.typed_field_outcomes x where x.job_id = j;
  perform security.typed_job_record_v1(j);
  if (select bool_and(x.outcome = 'not_read') from pipeline.typed_field_outcomes x where x.job_id = j) then raise notice 'PASS 7 a superseded page: not read'; else raise notice 'FAIL 7'; end if;
  -- s1981: a first fill (no live fee row) still has its basis from the page's own quote; the live row is compared only
  update catalogue.course_fees x set status = 'superseded' where x.course_id = c.id;
  o := security.typed_live_v1(j, jsonb_build_object('evidence_id', e, 'variant', null, 'provider_id', c.provider_id, 'course_id', c.id, 'target_year', 2027), (select rr.output from pipeline.reader_job_results rr where rr.job_id = j), b);
  if o->>'fee_basis' = 'year' and o->>'live_fee_basis' is null then raise notice 'PASS 8 first fill: basis from the quote, no fee row needed'; else raise notice 'FAIL 8 %', o; end if;
  o := security.typed_live_v1(j, jsonb_build_object('evidence_id', e, 'variant', null, 'provider_id', c.provider_id, 'course_id', c.id, 'target_year', 2027),
         jsonb_set((select rr.output from pipeline.reader_job_results rr where rr.job_id = j), '{fee,quote}', '"Tuition fee 2027: A$42,000"'), b);
  if o->>'fee_basis' is null then raise notice 'PASS 9 a quote without basis wording gives no basis (held)'; else raise notice 'FAIL 9 %', o->>'fee_basis'; end if;
  update pipeline.typed_admission_switches s set mode = 'report' where s.provider_id = c.provider_id;
  if security.typed_allows_v1(j2, e, c.id, c.provider_id, 'fees', 1, '1') then raise notice 'PASS 10 report mode never filters the writers'; else raise notice 'FAIL 10'; end if;
end $t$;
rollback;
