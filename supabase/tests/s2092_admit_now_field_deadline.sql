-- CF-247 s2092 AdmitNow-Field-Deadline, rolled back.
--   (1) The request takes "deadline"; no fields keeps links, fees and intakes; an unknown field is refused. The fresh read runs for deadline.
--   (2) Counting one governed closing-date batch (synthetic rows on a live intake that holds a closing date): ADMITTED filled, FIELD_ALREADY_FILLED
--       unchanged, NATIVE_ROW_REFUSED failed, another reason held; DEADLINE_CONFLICT replaces the date with a receipt that keeps the old value.
--       Counted again, the replaced row is unchanged. A manual lock holds the replacement. Outside the chosen courses nothing counts (s2096).
--   (3) The step: a unit in the deadline field step with no fresh read is held NOT_READ and finishes done; the status names the field.
--   (4) A live read cycle: a job whose closing-date proof is not the container's own read is held with that reason; nothing is written for it.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_pid uuid; v_course uuid; v_other uuid; v_intake uuid; v_old date; v_ev uuid; v_sha text; v_job uuid; v_unit uuid; v_batch uuid; r jsonb; v_req jsonb;
        v_now date; v_rid bigint; v_cycle uuid; v_events bigint; v_unit2 uuid; v_src text; v_unit3 uuid;
begin
  -- (1) the request and the phases
  select pr.id into v_pid from catalogue.providers pr where pr.lifecycle_status = 'active' order by pr.id limit 1;
  v_req := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_pid::text), 'fields', jsonb_build_array('deadline')), null, 's2092 test');
  if v_req->'fields' <> '["deadline"]'::jsonb then raise exception 'deadline alone: %', v_req; end if;
  v_req := security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_pid::text)), null, 's2092 test');
  if v_req->'fields' <> '["links", "fees", "intakes"]'::jsonb then raise exception 'no fields is not the three basic fields: %', v_req; end if;
  begin
    perform security.admit_now_enqueue_v1(jsonb_build_object('universities', jsonb_build_array(v_pid::text), 'fields', jsonb_build_array('bogus')), null, 's2092 test');
    raise exception 'an unknown field was taken';
  exception when sqlstate '22023' then null;
  end;
  if security.admit_now_phases_v1(array['deadline']) <> array['read'] or security.admit_now_phases_v1(array['links', 'deadline']) <> array['links', 'read'] then
    raise exception 'the fresh read does not run for deadline'; end if;

  -- (2) a live intake with a closing date, on an active course with no lock
  select i.id, i.course_id, i.application_deadline, c.provider_id into v_intake, v_course, v_old, v_pid
    from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
   where i.status = 'active' and i.application_deadline is not null
     and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id)
   order by i.id limit 1;
  if v_intake is null then raise exception 'test setup: no intake with a closing date'; end if;
  select c.id into v_other from catalogue.courses c where c.provider_id = v_pid and c.id <> v_course order by c.id limit 1;
  select e.id, e.content_hash into v_ev, v_sha from pipeline.evidence_artifacts e where e.content_hash is not null order by e.id limit 1;
  select j.id into v_job from pipeline.reader_jobs j where j.route = 'fields_v1' order by j.created_at desc limit 1;
  insert into pipeline.admit_now_units (provider_id, fields, state, field_step, actor) values (v_pid, array['deadline'], 'running', 'deadline', null) returning id into v_unit;
  insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, state) values (v_pid, v_job, 'deadline', 2027, 'done') returning id into v_batch;
  insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, quote, sha256, reason, proof_ok, proposed_value) values
    (v_batch, v_ev, 1, v_course, 's2092 test quote', v_sha, 'DEADLINE_CONFLICT', false, jsonb_build_object('intake_id', v_intake, 'application_deadline', v_old + 3, 'reporting_year', 2027)),
    (v_batch, v_ev, 2, v_course, 's2092 test quote', v_sha, 'FIELD_ALREADY_FILLED', true, jsonb_build_object('intake_id', v_intake, 'application_deadline', v_old, 'reporting_year', 2027)),
    (v_batch, v_ev, 3, v_course, 's2092 test quote', v_sha, 'QUOTE_NOT_ON_PAGE', false, jsonb_build_object('intake_id', v_intake, 'application_deadline', v_old, 'reporting_year', 2027)),
    (v_batch, v_ev, 4, v_course, 's2092 test quote', v_sha, 'NATIVE_ROW_REFUSED', true, jsonb_build_object('intake_id', v_intake, 'application_deadline', v_old, 'reporting_year', 2027)),
    (v_batch, v_ev, 5, v_course, 's2092 test quote', v_sha, 'ADMITTED', true, jsonb_build_object('intake_id', v_intake, 'application_deadline', v_old, 'reporting_year', 2027));
  -- s2096: a written fill carries its real receipt id (an ADMITTED row without one fails)
  insert into pipeline.admin_control_events (area, action, target, detail) values ('intakes', 'pilot_write_v1', v_intake::text, jsonb_build_object('contract', 'pilot_write_v1', 's2092', 'test'))
  returning id into v_rid;
  update pipeline.d74_row_dispositions set receipt_id = v_rid where batch_id = v_batch and row_number = 5;
  r := security.admit_now_deadline_count_v1(v_unit, v_batch, v_job);
  if (r->'counts'->>'filled')::int <> 1 or (r->'counts'->>'replaced')::int <> 1 or (r->'counts'->>'unchanged')::int <> 1 or (r->'counts'->>'failed')::int <> 1
     or (r->'counts'->'held'->>'QUOTE_NOT_ON_PAGE')::int <> 1 or (r->>'receipts')::int <> 2 or (r->'counts'->>'read')::int <> 5 then
    raise exception 'batch counts: %', r; end if;
  select i.application_deadline into v_now from catalogue.course_intakes i where i.id = v_intake;
  if v_now is distinct from v_old + 3 then raise exception 'the closing date was not replaced (now %, old %)', v_now, v_old; end if;
  if not exists (select 1 from pipeline.admin_control_events a where a.action = 'admit_now_deadline_replace' and a.target = v_intake::text
                   and a.detail->>'contract' = 'pilot_write_v1' and (a.detail->'before'->>'application_deadline')::date = v_old
                   and (a.detail->'after'->>'application_deadline')::date = v_old + 3 and a.detail->>'unit' = v_unit::text) then
    raise exception 'the replacement receipt does not keep the old value'; end if;
  r := security.admit_now_deadline_count_v1(v_unit, v_batch, v_job);
  if (r->'counts'->>'replaced')::int <> 0 or (r->'counts'->>'unchanged')::int <> 2 then raise exception 'counted again: %', r; end if;
  update catalogue.course_intakes set application_deadline = v_old where id = v_intake;
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', v_course, 'application_deadline', 'value');
  r := security.admit_now_deadline_count_v1(v_unit, v_batch, v_job);
  if (r->'counts'->>'replaced')::int <> 0 or (r->'counts'->'held'->>'MANUAL_LOCK')::int <> 1 then raise exception 'a lock did not hold the replacement: %', r; end if;
  if (select i.application_deadline from catalogue.course_intakes i where i.id = v_intake) is distinct from v_old then raise exception 'a locked closing date changed'; end if;
  if v_other is not null then
    update pipeline.admit_now_units set course_ids = array[v_other] where id = v_unit;
    r := security.admit_now_deadline_count_v1(v_unit, v_batch, v_job);
    -- s2096 (COORD-S1 release 89 item 2): a row of a course outside the chosen courses is neither written nor counted, a written fill included
    if (r->'counts'->>'filled')::int <> 0 or (r->'counts'->>'read')::int <> 0 or (r->'counts'->>'unchanged')::int <> 0 or r->'counts'->'held' <> '{}'::jsonb then
      raise exception 'outside the chosen courses: %', r; end if;
  end if;

  -- (3) the step with no fresh read
  update pipeline.admit_now_units set state = 'done' where id = v_unit;  -- one running unit per university
  insert into pipeline.admit_now_units (provider_id, fields, state, field_step, courses) values (v_pid, array['deadline'], 'running', 'deadline', 3) returning id into v_unit2;
  r := security.admit_now_chunk_v1(v_unit2, 10);
  if r->>'state' <> 'done' then raise exception 'step: %', r; end if;
  if not exists (select 1 from pipeline.admit_now_units u where u.id = v_unit2 and u.state = 'done' and u.field_step is null and u.phase is null
                   and (u.counts->'deadline'->'held'->>'NOT_READ')::int = 3) then
    raise exception 'the unit did not finish with NOT_READ: %', (select to_jsonb(u) from pipeline.admit_now_units u where u.id = v_unit2); end if;
  if strpos(pg_get_functiondef('public.admit_now_status_v1(uuid)'::regprocedure), $x$'phase', coalesce(u.phase, u.field_step)$x$) = 0 then
    raise exception 'the status does not name the field step'; end if;

  -- (4) a live read cycle with a job that has readings: held when its proof is not the container's own read
  select y.id, j.job::uuid, y.provider_ids[1] into v_cycle, v_job, v_pid
    from pipeline.mdg_cycles y cross join lateral jsonb_array_elements_text(coalesce(y.jobs, '[]'::jsonb)) with ordinality j(job, n)
   where cardinality(y.provider_ids) = 1 and pg_input_is_valid(j.job, 'uuid') and j.n = 1
     and exists (select 1 from pipeline.reader_job_item_results x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
                  where x.job_id = j.job::uuid and x.status = 'ok')
   order by y.started_at desc limit 1;
  if v_cycle is not null then
    v_src := security.d74_proof_source_v1(v_pid, v_job, 'deadline', security.d74_reporting_year_v1());
    update pipeline.admit_now_units set state = 'done' where provider_id = v_pid and state = 'running' and id in (v_unit, v_unit2);
    insert into pipeline.admit_now_units (provider_id, fields, state, field_step, detail) values (v_pid, array['deadline'], 'running', 'deadline', jsonb_build_object('read_cycle', v_cycle))
    returning id into v_unit3;
    select count(*) into v_events from pipeline.admin_control_events;
    r := security.admit_now_deadline_v1(v_unit3);
    if r->>'state' <> 'more' then raise exception 'live cycle step: %', r; end if;
    if v_src not in ('candidates', 'no_readings') then
      if (r->'counts'->'held'->>('PROOF_NOT_FROM_CONTAINER: ' || upper(v_src))) is null or (r->'detail'->>'deadline_job')::int <> 2 then
        raise exception 'a database proof was not held (%): %', v_src, r; end if;
      if (select count(*) from pipeline.admin_control_events) <> v_events then raise exception 'something was written for a held job'; end if;
    end if;
  end if;

  raise exception 'CF-DBTEST-PASSED s2092: deadline requested and read first; batch counted (filled, replaced with old value kept, unchanged, failed, held), lock held, chosen courses kept; NOT_READ step finishes; database proof held (%)', coalesce(v_src, 'no live cycle');
end $t$;
