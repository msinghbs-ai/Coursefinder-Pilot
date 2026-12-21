-- CF-247 s2096 AdmitNow-Field-Deadline course scope (COORD-S1 release 89 item 2), rolled back. Rows are picked at run time (no fixed id):
--   (1) counting a governed batch for a unit that chose course A, with an eligible unchosen course B on both paths: B's written fill is not
--       counted, B's verified different closing date is not replaced (B unchanged); A's fill and A's replacement are counted with their real
--       receipt ids; an ADMITTED row with no receipt fails; another reason is held by that reason (a positive held reason);
--   (2) the writer with a scope that names no course of the job takes no row and writes nothing (the explicit no-write negative);
--   (3) the four-argument writer is the same writer with no scope.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_pid uuid; v_a uuid; v_b uuid; v_ia uuid; v_ib uuid; v_olda date; v_oldb date; v_ev uuid; v_sha text; v_job uuid; v_unit uuid; v_batch uuid;
        v_ra bigint; v_rb bigint; r jsonb; v_events bigint; v_disp bigint; b jsonb;
begin
  -- two active courses of one university, each with a live intake holding a closing date, no lock
  select c.provider_id into v_pid from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
   where i.status = 'active' and i.application_deadline is not null and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id)
     and not exists (select 1 from pipeline.module_golden_pages p where p.provider_id = c.provider_id and p.module = 'intakes' and p.retired_at is null and p.held)
   group by c.provider_id having count(distinct i.course_id) >= 2 order by c.provider_id limit 1;
  select i.id, i.course_id, i.application_deadline into v_ia, v_a, v_olda from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
   where c.provider_id = v_pid and i.status = 'active' and i.application_deadline is not null
     and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id) order by i.id limit 1;
  select i.id, i.course_id, i.application_deadline into v_ib, v_b, v_oldb from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
   where c.provider_id = v_pid and i.course_id <> v_a and i.status = 'active' and i.application_deadline is not null
     and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id) order by i.id limit 1;
  if v_ib is null then raise exception 'test setup: no two courses with closing dates'; end if;
  select e.id, e.content_hash into v_ev, v_sha from pipeline.evidence_artifacts e where e.content_hash is not null order by e.id limit 1;
  select j.id into v_job from pipeline.reader_jobs j where j.route = 'fields_v1' order by j.created_at desc limit 1;
  update pipeline.admit_now_units set state = 'done' where provider_id = v_pid and state = 'running';
  insert into pipeline.admit_now_units (provider_id, fields, state, field_step, course_ids) values (v_pid, array['deadline'], 'running', 'deadline', array[v_a]) returning id into v_unit;
  insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, state) values (v_pid, v_job, 'deadline', 2027, 'done') returning id into v_batch;
  insert into pipeline.admin_control_events (area, action, target, detail) values ('intakes', 'pilot_write_v1', v_ia::text, jsonb_build_object('contract', 'pilot_write_v1', 's2096', 'test'))
  returning id into v_ra;
  insert into pipeline.admin_control_events (area, action, target, detail) values ('intakes', 'pilot_write_v1', v_ib::text, jsonb_build_object('contract', 'pilot_write_v1', 's2096', 'test'))
  returning id into v_rb;

  -- (1) A chosen, B not
  insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value) values
    (v_batch, v_ev, 1, v_b, 's2096 test quote', v_sha, 'ADMITTED', v_rb, true, jsonb_build_object('intake_id', v_ib, 'application_deadline', v_oldb, 'reporting_year', 2027)),
    (v_batch, v_ev, 2, v_b, 's2096 test quote', v_sha, 'DEADLINE_CONFLICT', null, false, jsonb_build_object('intake_id', v_ib, 'application_deadline', v_oldb + 5, 'reporting_year', 2027)),
    (v_batch, v_ev, 3, v_a, 's2096 test quote', v_sha, 'ADMITTED', v_ra, true, jsonb_build_object('intake_id', v_ia, 'application_deadline', v_olda, 'reporting_year', 2027)),
    (v_batch, v_ev, 4, v_a, 's2096 test quote', v_sha, 'DEADLINE_CONFLICT', null, false, jsonb_build_object('intake_id', v_ia, 'application_deadline', v_olda + 3, 'reporting_year', 2027)),
    (v_batch, v_ev, 5, v_a, 's2096 test quote', v_sha, 'ADMITTED', null, true, jsonb_build_object('intake_id', v_ia, 'application_deadline', v_olda, 'reporting_year', 2027)),
    (v_batch, v_ev, 6, v_a, 's2096 test quote', v_sha, 'QUOTE_NOT_ON_PAGE', null, false, jsonb_build_object('intake_id', v_ia, 'application_deadline', v_olda, 'reporting_year', 2027));
  r := security.admit_now_deadline_count_v1(v_unit, v_batch, v_job);
  if (r->'counts'->>'filled')::int <> 1 or (r->'counts'->>'replaced')::int <> 1 or (r->'counts'->>'failed')::int <> 1
     or (r->'counts'->'held'->>'QUOTE_NOT_ON_PAGE')::int <> 1 or (r->>'receipts')::int <> 2 or (r->'counts'->>'read')::int <> 4 then
    raise exception 'scoped counts: %', r; end if;
  if (select i.application_deadline from catalogue.course_intakes i where i.id = v_ib) is distinct from v_oldb then raise exception 'the unchosen course B was changed'; end if;
  if (select i.application_deadline from catalogue.course_intakes i where i.id = v_ia) is distinct from v_olda + 3 then raise exception 'the chosen course A was not replaced'; end if;
  if not (r->'receipt_ids' @> jsonb_build_array(v_ra)) or jsonb_array_length(r->'receipt_ids') <> 2
     or not exists (select 1 from pipeline.admin_control_events a where a.id = (r->'receipt_ids'->>1)::bigint and a.action = 'admit_now_deadline_replace' and a.target = v_ia::text) then
    raise exception 'the receipt ids are not the real receipts: %', r->'receipt_ids'; end if;

  -- (2) the writer with a scope naming no course of the job writes nothing
  select count(*) into v_events from pipeline.admin_control_events where action = 'pilot_write_v1' and detail->>'by' = 'D74';
  select count(*) into v_disp from pipeline.d74_row_dispositions;
  b := security.d74_deadline_batch_v1(v_pid, v_job, 2027, 40, array[gen_random_uuid()]);
  if (select count(*) from pipeline.admin_control_events where action = 'pilot_write_v1' and detail->>'by' = 'D74') <> v_events
     or (select count(*) from pipeline.d74_row_dispositions) <> v_disp then
    raise exception 'a scope naming no course still wrote or took rows: %', b; end if;

  -- (3) the four-argument writer is the scoped writer with no scope
  if strpos(pg_get_functiondef('security.d74_deadline_batch_v1(uuid,uuid,integer,integer)'::regprocedure), 'security.d74_deadline_batch_v1(p_provider, p_job, p_year, p_limit, null::uuid[])') = 0 then
    raise exception 'the four-argument writer is not the unscoped writer'; end if;

  raise exception 'CF-DBTEST-PASSED s2096: the unchosen course is neither written nor counted; written rows counted with real receipt ids; a scope with no course writes nothing';
end $t$;
