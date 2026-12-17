-- Guards: CF-247 s1992 Engine-ProofGateDiagnostics (Platform Admin approval by name, SS-Programme-Control #3454; #3453, #3455): a stored copy refused at
-- the binding gate is recorded as held with its reason and the exact failed comparison, never as a missing page; no_page only when no copy is stored;
-- the original D74 decision is kept. One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
do $t$
declare p uuid; c uuid; c2 uuid; j uuid := gen_random_uuid(); bt uuid := gen_random_uuid(); ev uuid := gen_random_uuid(); ev2 uuid := gen_random_uuid(); g record;
begin
  select x.provider_id, x.id into p, c from catalogue.courses x where exists (select 1 from pim.entity_registry r where r.id = x.provider_id) order by x.id limit 1;
  select x.id into c2 from catalogue.courses x where x.provider_id = p and x.id <> c order by x.id limit 1;
  delete from pipeline.field_check_ledger where course_id in (c, c2);
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (j, 'fields_v1', 'fx', 'fx', 2, 'done', 'fixture', 's1992');
  insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash) values
    (ev, p, 'html', 'https://companion.invalid/course/how-to-apply/', 'fx/s1992', 'sha-s1992'),
    (ev2, p, 'html', 'https://companion.invalid/course/never-stored/', null, null);
  insert into pipeline.d74_field_batches (id, provider_id, job_id, field, reporting_year, state) values (bt, p, j, 'intakes', 2027, 'done');
  insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, reason, proof_ok, proposed_value) values
    (bt, ev, 1, c, 'OFFICIAL_COURSE_BINDING_MISSING', false, '{"start_date": "2027-07-26"}'),
    (bt, ev2, 1, c2, 'OFFICIAL_COURSE_BINDING_MISSING', false, null);
  select * into g from pipeline.field_check_ledger where course_id = c and field = 'intakes' and reporting_year = 2027;
  if g.outcome = 'held' and g.held_reasons = array['OFFICIAL_COURSE_BINDING_MISSING'] then raise notice 'PASS 1 a stored copy refused at binding is held with its reason, not no_page'; else raise notice 'FAIL 1 % %', g.outcome, g.held_reasons; end if;
  if g.detail->'diagnostic'->>'stage' = 'official_course_binding' and g.detail->'diagnostic'->>'source_url' like '%how-to-apply%'
     and g.detail->'diagnostic'->>'cause' is not null and jsonb_array_length(g.detail->'diagnostic'->'gates_not_reached') > 0
     and jsonb_array_length(g.detail->'diagnostic'->'retry_trigger') > 0 then raise notice 'PASS 2 the exact failed comparison, cause, retry trigger and gates not reached are recorded (cause %)', g.detail->'diagnostic'->>'cause';
  else raise notice 'FAIL 2 %', g.detail; end if;
  if g.detail->>'reason' = 'OFFICIAL_COURSE_BINDING_MISSING' and g.detail->>'job_id' = j::text and g.value_after is null then raise notice 'PASS 3 the original decision is kept and nothing is admitted'; else raise notice 'FAIL 3'; end if;
  select * into g from pipeline.field_check_ledger where course_id = c2 and field = 'intakes' and reporting_year = 2027;
  if g.outcome = 'no_page' then raise notice 'PASS 4 with no stored copy it is still no_page'; else raise notice 'FAIL 4 %', g.outcome; end if;
end $t$;
rollback;
