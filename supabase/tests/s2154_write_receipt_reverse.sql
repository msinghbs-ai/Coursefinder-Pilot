-- CF-247 s2154 The governed receipt reverse route (COORD-S1 release 135 (a), Flinders events 446269 to 446276; release 134 (a)), rolled back.
--   (1) an unrelated receipt (not a listed reversible page write) is refused not_a_reversible_receipt;
--   (2) a slot with a newer row is refused newer_row (undone);
--   (3) a locked course is refused locked (undone);
--   (4) each of the eight fee_slot_replace receipts reverses when the newest signed read of its own bytes no longer gives the written amount
--       (the written row inactive, the prior schedule row active, both consumers answered with the schedule amount and without the written one),
--       and is refused no_fault_proved when it still does (a page not yet re-read under the mapping now in force);
--   (5) a second call on a reversed receipt answers already, with the first reversal's event;
--   (6) the intake fill reversed live under release 141 (446145) answers already (it was refused no_fault_proved until its re-read).
-- A missing prerequisite fails the test (s2154-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r jsonb; v_res text := ''; e record; v_other bigint; v_mode text; fr catalogue.course_fees; n int;
begin
  select count(*) into n from pipeline.admin_control_events where id between 446269 and 446276 and action = 'fee_slot_replace';
  if n <> 8 then raise exception 's2154-setup: the eight fee_slot_replace receipts are not all present (%)', n; end if;
  -- (1)
  select id into v_other from pipeline.admin_control_events where action = 'pilot_write_v1' order by id desc limit 1;
  if v_other is null then select id into v_other from pipeline.admin_control_events where action not in ('fee_slot_replace', 'admit_now_intake_fill') order by id desc limit 1; end if;
  r := security.write_receipt_reverse_v1(v_other, 's2154 rolled-back test', 's1-build-test');
  if r ->> 'refused' is distinct from 'not_a_reversible_receipt' then raise exception '(1) an unrelated receipt was not refused: %', r; end if;
  -- (2)
  begin
    select f.* into fr from catalogue.course_fees f join pipeline.admin_control_events x on x.id = 446270 and f.id = (x.detail ->> 'row_id')::uuid;
    insert into catalogue.course_fees (id, course_id, fee_year, audience, fee_type, amount, currency_code, basis, status, campus_id, created_at, notes)
    values (gen_random_uuid(), fr.course_id, fr.fee_year, fr.audience, fr.fee_type, fr.amount, fr.currency_code, fr.basis, 'inactive', fr.campus_id, now(), 's2154 test');
    r := security.write_receipt_reverse_v1(446270, 's2154 rolled-back test', 's1-build-test');
    if r ->> 'refused' is distinct from 'newer_row' then raise exception '(2) a slot with a newer row was not refused: %', r; end if;
    raise exception using errcode = 'P0002', message = 's2154-undo';
  exception when sqlstate 'P0002' then null;
  end;
  -- (3)
  begin
    select coalesce((select mode from pipeline.manual_locks limit 1), 'lock') into v_mode;
    insert into pipeline.manual_locks (entity, entity_id, field, mode)
    select 'course', (detail ->> 'course_id')::uuid, 'tuition', v_mode from pipeline.admin_control_events where id = 446271;
    r := security.write_receipt_reverse_v1(446271, 's2154 rolled-back test', 's1-build-test');
    if r ->> 'refused' is distinct from 'locked' then raise exception '(3) a locked course was not refused: %', r; end if;
    raise exception using errcode = 'P0002', message = 's2154-undo';
  exception when sqlstate 'P0002' then null;
  end;
  -- (4) each receipt: reversed when the newest signed read of its written row's own bytes no longer gives the written amount; refused
  --     no_fault_proved when it still does (the route never withdraws a value the page still proves)
  for e in select x.id, x.detail,
                  (select r.output ->> 'fee_status' = 'read' and (r.output #>> '{fee,amount}')::numeric = (x.detail #>> '{after,amount}')::numeric
                     from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id and r.evidence_sha256 = a.content_hash
                    where r.evidence_id = (x.detail #>> '{after,evidence_id}')::uuid and r.route = 'fields_v1' and r.status = 'ok'
                      and exists (select 1 from pipeline.reader_job_items it where it.job_id = r.job_id and it.evidence_id = r.evidence_id and it.route = r.route
                                    and it.result_reader_version = r.reader_version and it.fenced)
                    order by r.recorded_at desc limit 1) still_proved
             from pipeline.admin_control_events x where x.id between 446269 and 446276 order by x.id loop
    r := security.write_receipt_reverse_v1(e.id, 's2154 rolled-back test', 's1-build-test');
    if coalesce(e.still_proved, false) then
      if r ->> 'refused' is distinct from 'no_fault_proved' then raise exception '(4) receipt % still proved by its newest read was not refused: %', e.id, r; end if;
      v_res := v_res || e.id || ':held ';
      continue;
    end if;
    if (r ->> 'reversed') is distinct from 'true' then raise exception '(4) receipt % was not reversed: %', e.id, r; end if;
    if (select status from catalogue.course_fees where id = (e.detail ->> 'row_id')::uuid) <> 'inactive' then raise exception '(4) % written row still active', e.id; end if;
    if exists (select 1 from jsonb_array_elements(e.detail #> '{reverse,reactivate}') p join catalogue.course_fees f on f.id = (p ->> 'fee_id')::uuid where f.status <> 'active') then
      raise exception '(4) % prior row not active', e.id;
    end if;
    if (r #>> '{consumers,ok}') is distinct from 'true' then raise exception '(4) % consumers not ok: %', e.id, r -> 'consumers'; end if;
    v_res := v_res || e.id || ':' || (e.detail #>> '{after,amount}') || '->' || (e.detail #>> '{reverse,reactivate,0,amount}') || ' ';
    n := n + 100;
  end loop;
  if n < 100 then raise exception '(4) no receipt was reversed'; end if;
  -- (5)
  r := security.write_receipt_reverse_v1(446269, 's2154 rolled-back test', 's1-build-test');
  if (r ->> 'already') is distinct from 'true' then raise exception '(5) the second call did not answer already: %', r; end if;
  -- (6) the intake fill reversed live under release 141 (its re-read under the switched-on mapping gives no entry for the written date) answers
  --     already, with that reversal's event (before release 141 it was refused no_fault_proved)
  r := security.write_receipt_reverse_v1(446145, 's2154 rolled-back test', 's1-build-test');
  if (r ->> 'already') is distinct from 'true' then raise exception '(6) the reversed intake fill did not answer already: %', r; end if;
  raise exception 'CF-DBTEST-PASSED s2154 %', v_res;
end $t$;
