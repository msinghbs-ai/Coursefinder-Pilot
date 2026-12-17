-- Guards: CF-247 s1996 Engine-IntakeScopedDeadline (Platform Admin approval, PC #3471): a closing date read with its own intake binds only to the course's
-- one active intake of that year and month; an unscoped date of a configured university is held; an unconfigured university is judged as before and
-- its snapshot and fingerprints are unchanged. Run after pre.sql and the migration in one rolled-back transaction. Prints PASS/FAIL lines.
begin;
create temp table s1996_bind (evidence_id uuid, course_id uuid) on commit drop;
do $g$ begin execute 'grant select on s1996_bind to postgres'; exception when others then null; end $g$;
-- stand-in for the page binding (identity and official link are s1988/s1994/s1989's own fixtures): every stored candidate of the job is bound
create or replace function security.d74_candidate_rows_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 returns table(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_proved_rows)
 language sql as $$ select c.evidence_id, e.content_hash, e.source_url, e.storage_path, c.evidence_sha256, true, b.course_id, true, c
   from pipeline.d74_proved_rows c join pipeline.evidence_artifacts e on e.id = c.evidence_id join s1996_bind b on b.evidence_id = c.evidence_id
  where c.stored_by_job = p_job and c.field = p_field $$;
do $t$
declare p uuid; q uuid; a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); j uuid := gen_random_uuid(); ev uuid := gen_random_uuid(); ev2 uuid := gen_random_uuid();
        ev3 uuid := gen_random_uuid(); i_mar uuid := gen_random_uuid(); i_jul uuid := gen_random_uuid(); i_j1 uuid := gen_random_uuid(); i_j2 uuid := gen_random_uuid();
        n int; r record; s jsonb; s0 jsonb; ok boolean := true;
        chk constant jsonb := '{"domestic_view": false, "international_view": true, "quote_on_page": true, "date_in_quote": true, "read_date": true}';
begin
  select x.provider_id, x.snap into p, s0 from s1996_pre x order by x.provider_id limit 1;
  select x.provider_id into q from s1996_pre x order by x.provider_id desc limit 1;
  -- unconfigured: the snapshot, its rules_sha and every fingerprint are byte for byte as before
  s := security.d74_proof_snapshot_v1(p, 2027, null);
  if s = s0 and not (s ? 'deadline') then raise notice 'PASS 1 an unconfigured university''s snapshot and fingerprints are unchanged'; else raise notice 'FAIL 1'; end if;
  perform security.reader_rule_set_v1('provider', q, 'intakes', 'deadline_due_phrases', '["applications? due"]'::jsonb, 's1996 fixture');
  s := security.d74_proof_snapshot_v1(q, 2027, null); s0 := (select x.snap from s1996_pre x where x.provider_id = q);
  if s ? 'deadline' and s->'deadline'->'due_phrases' = '["applications? due"]'::jsonb and s->'field_shas'->>'deadline' <> s0->'field_shas'->>'deadline'
     and s->'field_shas'->>'intakes' = s0->'field_shas'->>'intakes' and s->'field_shas'->>'fees' = s0->'field_shas'->>'fees'
    then raise notice 'PASS 2 a configured university carries its phrases; only its deadline fingerprint changes'; else raise notice 'FAIL 2 %', s->'field_shas'; end if;

  insert into pim.entity_registry (id, entity_type, stable_key) select x.id, 'course', x.k from (values (a, 's1996-fx-a'), (b, 's1996-fx-b')) x(id, k);
  insert into catalogue.courses (id, stable_key, provider_id, canonical_title, lifecycle_status) values
    (a, 's1996-fx-a', p, 'Master of Fixture Deadlines', 'active'), (b, 's1996-fx-b', p, 'Master of Fixture Campuses', 'active');
  insert into catalogue.course_intakes (id, course_id, intake_year, intake_label, start_date, status) values
    (i_mar, a, 2027, 'semester 1', '2027-03-01', 'active'), (i_jul, a, 2027, 'semester 2', '2027-07-26', 'active'),
    (i_j1, b, 2027, 'semester 2', '2027-07-26', 'active'), (i_j2, b, 2027, 'semester 2', '2027-07-27', 'active');
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (j, 'fields_v1', 'fx', 'fx', 3, 'done', 'fixture', 's1996');
  insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash, metadata, captured_at) values
    (ev, p, 'html', 'https://uni.invalid/s1996/a', 'fx/s1996a', 'sha-s1996a', jsonb_build_object('provider_id', p), now()),
    (ev2, p, 'html', 'https://uni.invalid/s1996/b', 'fx/s1996b', 'sha-s1996b', jsonb_build_object('provider_id', p), now()),
    (ev3, p, 'html', 'https://uni.invalid/s1996/c', 'fx/s1996c', 'sha-s1996c', jsonb_build_object('provider_id', p), now());
  insert into s1996_bind values (ev, a), (ev2, b), (ev3, a);
  -- a configured reading: the page's own date and four scoped clauses; an unconfigured reading of another page of the same course
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, evidence_sha256, recorded_at, output) values
   (ev, 'fields_v1', 'fx', j, 'ok', 'sha-s1996a', now(), jsonb_build_object('d74_proof', jsonb_build_object('version', 'fx', 'year', 2027, 'rows', jsonb_build_array(
     jsonb_build_object('field', 'deadline', 'portable', true, 'date', '2027-01-02', 'quote', 'applications close 2 January 2027', 'checks', chk || '{"scoped_config": true}',
       'rows', jsonb_build_array(
         jsonb_build_object('ordinal', 2, 'fact', jsonb_build_object('date', '2027-01-02', 'quote', 'Start-year (March 2027 intake) applications due 2 January 2027', 'intake_month', 3, 'intake_year', 2027), 'checks', chk),
         jsonb_build_object('ordinal', 3, 'fact', jsonb_build_object('date', '2027-05-18', 'quote', 'Mid-year 2027 (July) applications due 18 May 2027', 'intake_month', 7, 'intake_year', 2027), 'checks', chk),
         jsonb_build_object('ordinal', 4, 'fact', jsonb_build_object('date', '2027-01-21', 'quote', 'Start year 2027 (February) applications due 21 January 2027', 'intake_month', 2, 'intake_year', 2027), 'checks', chk),
         jsonb_build_object('ordinal', 5, 'fact', jsonb_build_object('date', '2027-05-18', 'quote', 'Mid-year 2028 (July) applications due 18 May 2027', 'intake_month', 7, 'intake_year', 2028), 'checks', chk))))))),
   (ev2, 'fields_v1', 'fx', j, 'ok', 'sha-s1996b', now(), jsonb_build_object('d74_proof', jsonb_build_object('version', 'fx', 'year', 2027, 'rows', jsonb_build_array(
     jsonb_build_object('field', 'deadline', 'portable', true, 'legacy', false, 'date', null, 'quote', null, 'checks', chk || '{"scoped_config": true}',
       'rows', jsonb_build_array(jsonb_build_object('ordinal', 2, 'fact', jsonb_build_object('date', '2027-05-18', 'quote', 'Mid-year 2027 (July) applications due 18 May 2027', 'intake_month', 7, 'intake_year', 2027), 'checks', chk))))))),
   (ev3, 'fields_v1', 'fx', j, 'ok', 'sha-s1996c', now(), jsonb_build_object('d74_proof', jsonb_build_object('version', 'fx', 'year', 2027, 'rows', jsonb_build_array(
     jsonb_build_object('field', 'deadline', 'portable', true, 'date', '2027-01-02', 'quote', 'applications close 2 January 2027', 'checks', chk)))));

  select count(*) into n from pipeline.d74_proved_rows c where c.evidence_id = ev and c.field = 'deadline';
  if n = 5 and (select count(*) from pipeline.d74_proved_rows c where c.evidence_id = ev2 and c.field = 'deadline') = 1
     and exists (select from pipeline.d74_proved_rows c where c.evidence_id = ev and c.ordinal = 3 and c.value->>'intake_month' = '7' and c.value->>'date' = '2027-05-18')
    then raise notice 'PASS 3 each scoped clause is its own candidate; a reading with no page date stores no unscoped row'; else raise notice 'FAIL 3 %', n; end if;

  create temp table s1996_out on commit drop as select * from security.d74_deadline_proofs_from_candidates_v1(p, j, 2027);
  if exists (select from s1996_out o where o.evidence_id = ev and o.row_number = 1 and o.reason = 'DEADLINE_NOT_SCOPED_TO_INTAKE')
    then raise notice 'PASS 4 a configured page''s unscoped date is never bound by the nearest start'; else raise notice 'FAIL 4'; end if;
  if exists (select from s1996_out o where o.evidence_id = ev and o.row_number = 2001 and o.intake_id = i_mar and o.deadline = '2027-01-02' and o.reason = 'ROW_VERIFIED')
     and exists (select from s1996_out o where o.evidence_id = ev and o.row_number = 3001 and o.intake_id = i_jul and o.deadline = '2027-05-18' and o.reason = 'ROW_VERIFIED')
    then raise notice 'PASS 5 the March clause binds the March intake and the July clause the July intake'; else raise notice 'FAIL 5'; end if;
  if exists (select from s1996_out o where o.evidence_id = ev and o.row_number = 4001 and o.intake_id is null and o.reason = 'DEADLINE_INTAKE_NOT_HELD')
     and exists (select from s1996_out o where o.evidence_id = ev and o.row_number = 5001 and o.intake_id is null and o.reason = 'DEADLINE_INTAKE_YEAR_NOT_TARGET')
    then raise notice 'PASS 6 a round for an intake not held, or another year, binds nothing'; else raise notice 'FAIL 6'; end if;
  if exists (select from s1996_out o where o.evidence_id = ev2 and o.intake_id is null and o.reason = 'DEADLINE_INTAKE_AMBIGUOUS')
     and not exists (select from s1996_out o where o.evidence_id = ev2 and o.intake_id is not null)
    then raise notice 'PASS 7 two intakes in the stated month (campus unknown) are never a wildcard'; else raise notice 'FAIL 7'; end if;
  if exists (select from s1996_out o where o.evidence_id = ev3 and o.row_number = 1 and o.intake_id = i_mar and o.reason = 'ROW_VERIFIED')
    then raise notice 'PASS 8 an unconfigured reading is judged exactly as before (next start)'; else raise notice 'FAIL 8'; end if;
  if (select count(*) from s1996_out) = (select count(distinct (o.evidence_id, o.row_number)) from s1996_out o)
    then raise notice 'PASS 9 every row number is unique on its page'; else raise notice 'FAIL 9'; end if;
end $t$;
rollback;
