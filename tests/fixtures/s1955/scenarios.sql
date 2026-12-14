-- Guards: Engine-AdmissionDecisionConsolidation and Engine-NoDecisionRequeue (Platform Admin, 14 Dec 2026, PC-V73-20261214-25 and -26).
-- CF-247 s1955 fixture cases. The same frozen inputs run on the "before" build (s1954, as live) and the "after" build (s1954 then migration
-- 20261217140000). Each case resets the fixture, seeds one situation, runs the real tick and returns one line: state/reason/settled_by, "+wait"
-- when a new offer is scheduled, the offers, and the diagnosis verdict. Fixed ids: university P (and P2, another university), jobs J1 (current)
-- and J0 (earlier), page E1, courses C1 and C2 (active), C3 (inactive) and C9 (of P2).

insert into ref.countries values (1, 'AU');
insert into ref.provider_types values (1, 'university');
insert into catalogue.providers values ('10000000-0000-0000-0000-000000000001', 'active', 1, 1), ('10000000-0000-0000-0000-000000000002', 'active', 1, 1);
insert into catalogue.courses (id, provider_id, lifecycle_status, course_code) values
 ('40000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'active', 'C1'),
 ('40000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', 'active', 'C2'),
 ('40000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', 'inactive', 'C3'),
 ('40000000-0000-0000-0000-000000000009', '10000000-0000-0000-0000-000000000002', 'active', 'C9');
insert into catalogue.course_registrations values
 ('40000000-0000-0000-0000-000000000001', 'CRICOS', ' aaa111 '),   -- stored with spaces and lower case
 ('40000000-0000-0000-0000-000000000002', 'cricos', 'BBB222'),
 ('40000000-0000-0000-0000-000000000001', 'cricos', 'DUP999'),     -- one code, two active courses: no identity
 ('40000000-0000-0000-0000-000000000002', 'cricos', 'DUP999'),
 ('40000000-0000-0000-0000-000000000003', 'cricos', 'INA000'),     -- an inactive course does not count
 ('40000000-0000-0000-0000-000000000001', 'cricos', 'INA000'),
 ('40000000-0000-0000-0000-000000000009', 'cricos', 'OTH900'),     -- another university's course
 ('40000000-0000-0000-0000-000000000002', 'uni_code', 'AAA111');   -- another scheme never matches

create function fixture.k(p text) returns uuid language sql immutable as $f$
  select case p when 'P' then '10000000-0000-0000-0000-000000000001' when 'P2' then '10000000-0000-0000-0000-000000000002'
                when 'J1' then '20000000-0000-0000-0000-000000000001' when 'J0' then '20000000-0000-0000-0000-000000000000'
                when 'J2' then '20000000-0000-0000-0000-000000000002'
                when 'E1' then '30000000-0000-0000-0000-000000000001' when 'C1' then '40000000-0000-0000-0000-000000000001'
                when 'C2' then '40000000-0000-0000-0000-000000000002' when 'C3' then '40000000-0000-0000-0000-000000000003'
                when 'C9' then '40000000-0000-0000-0000-000000000009' end::uuid $f$;

create function fixture.reset() returns void language plpgsql as $f$
begin
  truncate pipeline.admit_ready_items, pipeline.admit_ready_runs, pipeline.d74_row_dispositions, pipeline.d74_field_batches cascade;
  truncate pipeline.d74_row_judgements, pipeline.d74_proof_claims, pipeline.reader_job_item_results, pipeline.coverage_course_pages, pipeline.admit_ready_job_timings;
  truncate fixture.filled, fixture.writer_plan, fixture.writer_rows, fixture.writer_calls, fixture.proofs_fail, pipeline.admit_stage_trace;
  update fixture.clock set left_s = null;
  begin alter table pipeline.d74_row_dispositions alter column reason set not null; exception when others then null; end;
end $f$;

-- one queue key (intakes ordinal by default) for course C1 on page E1 of job J1, already identified
create function fixture.item(p_field text default 'intakes', p_ordinal integer default 2, p_course text default 'C1', p_job text default 'J1',
                             p_checked boolean default true, p_offers integer default 0) returns bigint language sql as $f$
  insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, ordinal, course_id, course_checked, offers, proof_at)
  values (fixture.k('P'), fixture.k(p_job), p_field, 2027, fixture.k('E1'), case when p_field = 'intakes' and p_ordinal is not null then 'proved_row' else 'candidate' end,
          (select coalesce(max(source_row_id), 0) + 1 from pipeline.admit_ready_items), case when p_field = 'intakes' then p_ordinal end, fixture.k(p_course), p_checked, p_offers,
          now() - interval '1 hour')
  returning id $f$;

-- an earlier writer decision on page E1
create function fixture.prior(p_job text, p_year integer, p_row bigint, p_course text, p_reason text, p_age interval default interval '2 hours',
                              p_receipt bigint default null, p_field text default 'intakes') returns void language plpgsql as $f$
declare b uuid;
begin
  insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, created_at) values (fixture.k('P'), fixture.k(p_job), p_field, p_year, now() - p_age) returning id into b;
  insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, reason, receipt_id) values (b, fixture.k('E1'), p_row, fixture.k(p_course), p_reason, p_receipt);
end $f$;

-- the writer's current row on E1 for job J1
create function fixture.row(p_row bigint, p_course text default 'C1', p_reason text default null, p_job text default 'J1') returns void language sql as $f$
  insert into fixture.writer_rows values (fixture.k(p_job), fixture.k('E1'), p_row, fixture.k(p_course), p_reason) $f$;

create function fixture.plan(p_seq integer, p_result jsonb, p_decisions jsonb default '[]'::jsonb, p_job text default 'J1') returns void language sql as $f$
  insert into fixture.writer_plan (job_id, seq, result, decisions) values (fixture.k(p_job), p_seq, p_result, p_decisions) $f$;

create function fixture.line(p_id bigint) returns text language plpgsql as $f$
declare i record; v text;
begin
  select * into i from pipeline.admit_ready_items where id = p_id;
  begin v := security.admission_item_diagnose_v1(p_id)->>'first_failed'; exception when others then v := 'diagnose_error'; end;
  return i.state || '/' || coalesce(i.reason, '-') || '/' || coalesce(i.settled_by, '-') || case when i.next_at > now() then '+wait' else '' end
         || ' offers=' || i.offers || case when i.receipt_ids is not null then ' receipts=' || array_to_string(i.receipt_ids, ',') else '' end || ' | ' || coalesce(v, '-');
end $f$;

create function fixture.tick() returns jsonb language sql as $f$ select security.admit_ready_tick_v1() $f$;

-- the cases
create function fixture.run_case(p_case text) returns text language plpgsql as $f$
declare a bigint; b bigint; n integer; out text;
begin
  perform fixture.reset();
  perform fixture.row(2);   -- by default the writer still reads row 2 for C1 with no hold
  case p_case
    -- the eight cases of the Programme Control admission source map (row 2 of C1 on E1, job J1, 2027)
    when 'm1_no_prior' then a := fixture.item();
    when 'm2_null_reason' then
      alter table pipeline.d74_row_dispositions alter column reason drop not null;   -- live forbids it (reason not null); the settlement is tested anyway
      perform fixture.prior('J1', 2027, 2, 'C1', null); a := fixture.item();
    when 'm3_hold' then perform fixture.prior('J1', 2027, 2, 'C1', 'NATIVE_ROW_REFUSED'); a := fixture.item();
    when 'm4_other_course' then perform fixture.prior('J1', 2027, 2, 'C2', 'NATIVE_ROW_REFUSED'); a := fixture.item();
    when 'm5_other_job' then perform fixture.prior('J0', 2027, 2, 'C1', 'NATIVE_ROW_REFUSED'); a := fixture.item();
    when 'm6_other_ordinal' then perform fixture.prior('J1', 2027, 3, 'C1', 'NATIVE_ROW_REFUSED'); a := fixture.item();
    when 'm7_exact_after_50' then
      perform fixture.prior('J1', 2027, 2, 'C1', 'NATIVE_ROW_REFUSED', interval '3 hours');
      for n in 3..52 loop perform fixture.prior('J1', 2027, n, 'C1', 'NATIVE_ROW_REFUSED', make_interval(mins => n)); end loop;
      a := fixture.item();
    when 'm8_other_year' then perform fixture.prior('J1', 2026, 2, 'C1', 'NATIVE_ROW_REFUSED'); a := fixture.item();
    -- no earlier decision, by the writer's current row
    when 'n1_row_year_hold' then truncate fixture.writer_rows; perform fixture.row(2, 'C1', 'TARGET_YEAR_UNPROVED'); a := fixture.item();
      perform fixture.tick();
      return fixture.line(a) || ' current_row=' || coalesce((select to_jsonb(x)->'settle_detail'->>'current_row' from pipeline.admit_ready_items x where x.id = a), '-');
    when 'n2_row_absent' then truncate fixture.writer_rows; perform fixture.row(1); a := fixture.item();
    when 'n3_row_other_course' then truncate fixture.writer_rows; perform fixture.row(2, 'C2'); a := fixture.item();
    when 'n4_row_unreadable' then insert into fixture.proofs_fail values (true); a := fixture.item();
    when 'n5_fees_no_decision' then a := fixture.item('fees', null);
    when 'n6_two_rows_same_number' then perform fixture.row(2); a := fixture.item();
    when 'n7_no_time_to_measure' then
      insert into pipeline.platform_toolset_settings (toolset_key, key, value) values ('pipeline', 'admit.ready_seconds', '1');
      perform fixture.plan(1, '{"state": "done", "reason": "NO_STRUCTURED_INTAKE_ROWS", "sleep": 1.2}'); a := fixture.item();
      perform fixture.tick();
      delete from pipeline.platform_toolset_settings where key = 'admit.ready_seconds';
      return fixture.line(a) || ' current_row=' || coalesce((select to_jsonb(x)->'settle_detail'->>'current_row' from pipeline.admit_ready_items x where x.id = a), '-');
    -- writer outcomes that settle before step 5b's fallback (unchanged)
    when 'w1_writer_error' then perform fixture.plan(1, '{"raise": true}'); a := fixture.item();
    when 'w2_writer_held' then perform fixture.plan(1, '{"state": "held", "reason": "INVALID_SHARE_STOP"}'); a := fixture.item();
    when 'w3_partial' then perform fixture.plan(1, '{"state": "done", "batch": "fixture-partial"}'); a := fixture.item();
    when 'w4_proof_pending' then perform fixture.plan(1, '{"state": "held", "reason": "PROOF_CHECKPOINT_PENDING"}'); a := fixture.item();
    when 'w5_admitted' then perform fixture.plan(1, '{"state": "awaiting_readback"}', '[{"e": "30000000-0000-0000-0000-000000000001", "n": 2, "c": "40000000-0000-0000-0000-000000000001", "r": "ADMITTED", "receipt": 101}]'); a := fixture.item();
    when 'w6_identical_value' then perform fixture.plan(1, '{"state": "done"}', '[{"e": "30000000-0000-0000-0000-000000000001", "n": 2, "c": "40000000-0000-0000-0000-000000000001", "r": "FIELD_ALREADY_FILLED"}]'); a := fixture.item();
    when 'w7_manual_lock' then perform fixture.prior('J1', 2027, 2, 'C1', 'MANUAL_LOCK'); a := fixture.item();
    -- field-level: a held value (Layer 4 approval or any active intake of the year) parks the proof for the sweep; two intakes of one course
    when 'f1_field_held' then insert into fixture.filled values (fixture.k('C1'), 'intakes'); a := fixture.item();
    when 'f2_two_intakes_one_decided' then
      perform fixture.row(1); a := fixture.item('intakes', 1); b := fixture.item('intakes', 2);
      perform fixture.plan(1, '{"state": "awaiting_readback"}', '[{"e": "30000000-0000-0000-0000-000000000001", "n": 1, "c": "40000000-0000-0000-0000-000000000001", "r": "ADMITTED", "receipt": 201}]');
      perform fixture.tick();
      return fixture.line(a) || ' || ' || fixture.line(b);
    when 'f3_timeout' then update fixture.clock set left_s = 0; a := fixture.item();
    else raise exception 'unknown case %', p_case;
  end case;
  perform fixture.tick();
  return fixture.line(a);
end $f$;

-- course identity (tick step 3): new proofs with no course yet; the run is passed over for time so only identity is measured
create function fixture.identity_case(p_case text) returns text language plpgsql as $f$
declare a bigint;
begin
  perform fixture.reset();
  update fixture.clock set left_s = 0;
  a := fixture.item('intakes', 2, null, 'J1', false);
  insert into pipeline.reader_job_item_results (job_id, evidence_id, status, output)
  select fixture.k('J1'), fixture.k('E1'), 'ok', o from (values
    ('i1_one_code', '{"cricos": "AAA111"}'::jsonb), ('i2_conflicting_codes', '{"cricos": "AAA111"}'), ('i2_conflicting_codes', '{"cricos": "BBB222"}'),
    ('i3_code_two_courses', '{"cricos": "DUP999"}'), ('i4_inactive_course_ignored', '{"cricos": "INA000"}'),
    ('i5_two_results_same_code', '{"cricos": "AAA111"}'), ('i5_two_results_same_code', '{"cricos": "aaa111"}'),
    ('i6_no_cricos_university_code_only', '{"course_code": "AAA111"}'), ('i7_other_university', '{"cricos": "OTH900"}'),
    ('i8_printed_with_spaces', '{"cricos": " AAA111"}'), ('i9_failed_result_ignored', '{"cricos": "AAA111"}')) x(c, o)
  where x.c = p_case;
  if p_case = 'i9_failed_result_ignored' then update pipeline.reader_job_item_results set status = 'error'; end if;
  perform fixture.tick();
  return coalesce((select c.course_code from pipeline.admit_ready_items i join catalogue.courses c on c.id = i.course_id where i.id = a), 'unresolved')
         || ' checked=' || (select course_checked from pipeline.admit_ready_items where id = a);
end $f$;

-- sequences over several runs (the time between runs is skipped by moving next_at)
create function fixture.sequence_case(p_case text) returns text language plpgsql as $f$
declare a bigint; n integer; v text := ''; d1 bigint; d2 bigint;
begin
  perform fixture.reset();
  perform fixture.row(2);
  a := fixture.item();
  if p_case = 's1_eventual_success' then
    perform fixture.plan(1, '{"state": "done", "reason": "NO_STRUCTURED_INTAKE_ROWS"}');
    perform fixture.plan(2, '{"state": "awaiting_readback"}', '[{"e": "30000000-0000-0000-0000-000000000001", "n": 2, "c": "40000000-0000-0000-0000-000000000001", "r": "ADMITTED", "receipt": 301}]');
    perform fixture.tick(); v := fixture.line(a);
    update pipeline.admit_ready_items set next_at = now() - interval '1 second' where id = a and state = 'ready';
    perform fixture.tick(); return v || ' -> ' || fixture.line(a);
  elsif p_case = 's2_exhausted_cap' then
    for n in 1..5 loop
      perform fixture.tick();
      v := v || case when n > 1 then ' -> ' else '' end || (select state || '/' || coalesce(reason, '-') || ' offers=' || offers from pipeline.admit_ready_items where id = a);
      update pipeline.admit_ready_items set next_at = now() - interval '1 second' where id = a and state = 'ready';
    end loop;
    return v || ' writer_calls=' || (select count(*) from fixture.writer_calls);
  elsif p_case = 's3_restart_before_wait' then
    perform fixture.tick(); perform fixture.tick(); perform fixture.tick();   -- runs before the wait ends: not offered again, offers kept
    return fixture.line(a) || ' writer_calls=' || (select count(*) from fixture.writer_calls);
  elsif p_case = 's4_repeat_delivery' then
    perform fixture.plan(1, '{"state": "awaiting_readback"}', '[{"e": "30000000-0000-0000-0000-000000000001", "n": 2, "c": "40000000-0000-0000-0000-000000000001", "r": "ADMITTED", "receipt": 401}]');
    perform fixture.tick(); d1 := (select count(*) from pipeline.d74_row_dispositions where receipt_id is not null);
    perform fixture.tick(); perform fixture.tick(); d2 := (select count(*) from pipeline.d74_row_dispositions where receipt_id is not null);
    return fixture.line(a) || ' receipts_after_first=' || d1 || ' receipts_after_three=' || d2;
  elsif p_case = 's5_no_false_admission' then
    -- every no-decision outcome: no key written, no receipt, no disposition, no judgement written by the settlement
    perform fixture.tick();
    return (select count(*) filter (where state = 'written' or receipt_ids is not null or receipt_id is not null) from pipeline.admit_ready_items)
           || ' admitted; dispositions=' || (select count(*) from pipeline.d74_row_dispositions) || ' judgements=' || (select count(*) from pipeline.d74_row_judgements);
  end if;
  raise exception 'unknown sequence %', p_case;
end $f$;
