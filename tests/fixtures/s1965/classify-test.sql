-- S1-Build s1965 first test (local disposable copy only): the settlement label for a writer row whose proof has no course
begin;
-- stub: the writer's current rows (only for this rolled-back test)
create or replace function security.admit_intake_writer_rows_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, reason text) language sql as $$
  values ('e0000000-0000-0000-0000-000000000001'::uuid, 1::bigint, null::uuid, 'OFFICIAL_COURSE_BINDING_MISSING'::text),
         ('e0000000-0000-0000-0000-000000000002'::uuid, 1::bigint, 'c0000000-0000-0000-0000-00000000000b'::uuid, null::text),
         ('e0000000-0000-0000-0000-000000000003'::uuid, 1::bigint, 'c0000000-0000-0000-0000-00000000000a'::uuid, null::text),
         ('e0000000-0000-0000-0000-000000000004'::uuid, 1::bigint, null::uuid, 'DOMESTIC_VIEW_SELECTED'::text),
         ('e0000000-0000-0000-0000-000000000005'::uuid, 1::bigint, null::uuid, null::text) $$;
insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, proof_at, state, run_id, course_id, ordinal, offers)
select 'a0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', 'intakes', 2027, e, 'proved_row', 900000000 + k, now(), 'claimed', 990001,
       'c0000000-0000-0000-0000-00000000000a', 1, 1
  from (values (1, 'e0000000-0000-0000-0000-000000000001'::uuid), (2, 'e0000000-0000-0000-0000-000000000002'), (3, 'e0000000-0000-0000-0000-000000000003'),
               (4, 'e0000000-0000-0000-0000-000000000004'), (5, 'e0000000-0000-0000-0000-000000000005')) v(k, e);
select security.admit_no_decision_settle_v1(990001, 'a0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', 'intakes', 2027,
       '{"state":"done","reason":"NO_STRUCTURED_INTAKE_ROWS"}'::jsonb, now() + interval '1 hour') as result;
select right(evidence_id::text, 1) case_no, state, reason, settle_detail->>'current_row' current_row from pipeline.admit_ready_items where run_id = 990001 or source_row_id between 900000001 and 900000005 order by 1;
rollback;
