-- CF-247 s2205 FeeSchedule-PublishOrder (COORD-S1 release 266 §2), rolled back. No university, source, row id, address, code or amount is written here:
-- the fixture is an open fee list source whose whole cohort passes the proof today, found by query; its gate row is removed inside this transaction
-- so it stands for a new source. The real validator runs in the real order; no outcome is injected.
--   (A) receipt -> validator: cannot_validate, missing only consumer_showing -> the trigger's pre-publication proof opens the gate, records it and
--       queues the courses -> refresh (stands for the minute worker) -> validator: valid on both consumers; a second proof changes nothing;
--   (B) a wrong amount on the row: the validator says invalid, the gate stays shut, and the proof names the row;
--   (C) a blocked gate stays blocked: nothing opened, nothing recorded;
--   (D) one healthy and one held row: the healthy receipt's outcome keeps the gate shut, the held row is named once; a second run records nothing new;
--   (E) check only, every fee list source with no gate row today: the answer is reported, nothing is written.
--   (I) s2206 (release 271 section 7): rows relabelled after their write through the label route: each gets its own schedule-verified receipt, so no row
--       fails changed_after_receipt; until the validator judges the new receipts the rows are not_validated; once it has, the proof opens the gate.
-- Part 2 (release 267 sections 1 and 2):
--   (F) a row withdrawn and written again (a withdrawal receipt, then the list's own receipt again) keeps the cohort healthy: the real validator on the
--       new receipt opens the gate through the proof;
--   (G) a row whose latest receipt is a withdrawal is named latest_receipt_withdrawal and keeps the gate shut while it is still active; part 3:
--       once its status is not active it is named withdrawn_not_shown and leaves the cohort;
--   (H) the registered basis is compared by family: the registration's label turned to the other annual-family label still passes; a basis of
--       another family is named basis_not_as_registered.
-- Part 3 (release 278 sections 1 and 2, release 280 section 1). Cases (A) to (I) set the end-of-run trigger to immediate, so each receipt stands for a
-- whole run as before; (L) and (M) keep it deferred and end the run with SET CONSTRAINTS ... IMMEDIATE, as the commit of a validator firing does:
--   (J) one withdrawn row (withdrawal receipt, status not active) leaves the cohort: the proof opens the gate on the others and names it withdrawn_not_shown;
--   (K) a restore (restore receipt, status active again) puts the row back in the cohort and it is judged again: named, gate shut;
--   (L) every cohort receipt validated in one run writes one proof event at the end of the run, and the gate opens;
--   (M) a sibling turning invalid in the same run keeps the gate shut: the one proof reads that run's outcomes and names the sibling;
--   (T) the check-only proof timed on the largest fee list (rows and milliseconds reported against the 110 s limit).
-- Part 4 (release 283 section 1): only a withdrawal by contract (fees.cohort_withdrawal_actions) leaves the cohort; (J) and (K) still hold:
--   (N) an unverified row whose latest receipt is a re-verification blocks as held_row_unverified;
--   (O) a basis-correction receipt with no after.status on a row that is not active blocks as held_row_<status>;
--   (P) with the setting empty, even a genuine withdrawal keeps the row blocking (which actions count is the setting, not code).
-- Part 5 (release 286 sections 1 and 2):
--   (Q) a list row that is inactive or superseded while its latest receipt is still its own write is named held_row_<status>_own_write and blocks;
--   (R) a row superseded by a governed supersession (slot replacement naming it in superseded_row_ids, or a year relabel) leaves the cohort, named
--       superseded_not_shown, and the gate opens on the others;
--   (S) a supersession receipt on a row still active changes nothing; a receipt after it makes the row judged again; with fees.cohort_supersession_actions
--       empty the superseded row blocks (which actions count is the setting, not code);
--   (U) s2207: the apply's year-context test reads an underscore as a word separator ("Fees_<year>" passes D-4); a context with no year still fails it.
-- Each case is undone by its own raised marker; the whole run ends with CF-DBTEST-PASSED (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
set constraints pipeline.fee_schedule_gate_after_run immediate;  -- (A) to (I): each receipt stands for a whole run; (L) and (M) defer it again
do $t$
declare c record; src uuid; v_t0 timestamptz; v_cohort jsonb; v_courses uuid[]; v_rows uuid[]; v_sched text; v_basis text; v_x jsonb; rc bigint; rc2 bigint; crs uuid; fid uuid; sib uuid; r jsonb; v_n0 bigint; v_n1 bigint; v_gate text; v_e text := '';
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2205 (0): the validator md5 changed'; end if;

  -- fixture: an approved fee list source with at least two active rows whose cohort passes the proof once its gate row is gone
  for c in select s.id from pipeline.sources s
             join search.enrichment_source_gates g on g.source_id = s.id and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition'
                                                  and g.gate_status = 'approved'
            where s.source_type = 'provider_fee_schedule' and s.status = 'active'
              and (select count(*) from catalogue.course_fees f where f.source_id = s.id and f.status = 'active' and f.fee_type = 'provider_current_tuition') >= 2
            order by s.id loop
    begin
      delete from search.enrichment_source_gates where source_id = c.id and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
      r := security.fee_schedule_prepublication_proof_v1(c.id, null, 's2205 test', false);
      raise exception 's2205-undo:%', r->>'outcome';
    exception when others then
      if sqlerrm = 's2205-undo:passed' then src := c.id; exit; end if;
      if sqlerrm not like 's2205-undo:%' then raise; end if;
    end;
  end loop;
  if src is null then raise exception 's2205: no open fee list source with two rows passes the proof today (fixture)'; end if;
  select array_agg(distinct f.course_id) into v_courses from catalogue.course_fees f where f.source_id = src and f.status = 'active' and f.fee_type = 'provider_current_tuition';
  select e.id, (e.detail->>'course_id')::uuid, f.id into rc, crs, fid
    from pipeline.admin_control_events e join catalogue.course_fees f on f.id::text = e.detail->>'row_id' and f.status = 'active'
   where e.action = 'pilot_write_v1' and e.area = 'fees' and e.detail->>'method' = 'schedule_verified' and e.detail->>'source_id' = src::text
   order by e.id desc limit 1;
  select f.id into sib from catalogue.course_fees f where f.source_id = src and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.id <> fid order by f.id limit 1;

  -- (A) the real order for a source with no gate row
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);  -- the projection a new source has: no fee from a source with no gate
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    r := security.pilot_write_validate_v1(rc);
    if r->>'state' is distinct from 'cannot_validate' or r->>'reason' is distinct from 'consumer_not_showing' or r->'missing' is distinct from '["consumer_showing"]'::jsonb then
      raise exception 's2205 (A1): with no gate the receipt is not missing only consumer_showing: %', r; end if;
    select g.gate_status into v_gate from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
    if v_gate is distinct from 'approved' then raise exception 's2205 (A2): the pre-publication proof did not open the gate (%)', v_gate; end if;
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    if v_n1 <> v_n0 + 1 then raise exception 's2205 (A2): the opening was not recorded once (% -> %)', v_n0, v_n1; end if;
    if exists (select 1 from unnest(v_courses) x where not exists (select 1 from search.course_refresh_requests q where q.course_id = x and q.requested_at >= now())) then
      raise exception 's2205 (A2): a cohort course was not queued for the refresh'; end if;
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);  -- stands for the minute refresh worker
    r := security.pilot_write_validate_v1(rc);
    if r->>'state' is distinct from 'valid' then raise exception 's2205 (A3): after the refresh the final verdict is not valid: %', r; end if;
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    if r->>'outcome' is distinct from 'gate_approved' or v_n0 <> v_n1 then raise exception 's2205 (A4): a second run changed something: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (B) a wrong amount: invalid, the gate stays shut, the row is named
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    update catalogue.course_fees set amount = amount + 1 where id = fid;  -- test only: stands for a wrong amount
    r := security.pilot_write_validate_v1(rc);
    if r->>'state' is distinct from 'invalid' then raise exception 's2205 (B): a wrong amount was not invalid: %', r; end if;
    if exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      raise exception 's2205 (B): an invalid receipt opened the gate'; end if;
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text) then
      raise exception 's2205 (B): the proof did not hold the source on the wrong row: %', r; end if;
    if exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      raise exception 's2205 (B): a held proof opened the gate'; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (C) a blocked gate stays blocked
  begin
    update search.enrichment_source_gates set gate_status = 'blocked' where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    r := security.pilot_write_validate_v1(rc);
    select g.gate_status into v_gate from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    if v_gate is distinct from 'blocked' or v_n1 <> v_n0 then raise exception 's2205 (C): a blocked gate was changed or recorded (%, % -> %; %)', v_gate, v_n0, v_n1, r; end if;
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    if r->>'outcome' is distinct from 'gate_blocked' then raise exception 's2205 (C): the proof did not report the blocked gate: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (D) one healthy and one held row
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    update catalogue.course_fees set status = 'unverified' where id = sib;  -- test only: stands for a held sibling
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    r := security.pilot_write_validate_v1(rc);
    if exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      raise exception 's2205 (D): a source with a held row was opened (%)', r; end if;
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    if v_n1 <> v_n0 + 1 or not exists (select 1 from pipeline.admin_control_events e where e.area = 'fees' and e.action = 'fee_schedule_prepublication_proof'
                                            and e.target = src::text and e.detail->>'outcome' = 'held'
                                            and exists (select 1 from jsonb_array_elements(e.detail->'blocking') b where b->>'fee_id' = sib::text and b->>'reason' = 'held_row_unverified')) then
      raise exception 's2205 (D): the held row was not named once (% -> %; %)', v_n0, v_n1, r; end if;
    r := security.pilot_write_validate_v1(rc);
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    if v_n0 <> v_n1 or r->>'outcome' is distinct from 'held' then raise exception 's2205 (D): a second run recorded again or changed (% -> %; %)', v_n1, v_n0, r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (I) relabelled after the write (s2206 label route), in the real order
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);
    select e.detail->>'schedule' into v_sched from pipeline.admin_control_events e where e.id = rc;
    select r0.basis into v_basis from pipeline.fee_schedule_registrations r0 where r0.schedule_key = v_sched and r0.state = 'active' order by r0.updated_at desc limit 1;
    if security.fee_basis_family_v1(v_basis) is distinct from 'annual' then
      raise exception 's2205-undo-skip:%', coalesce(v_basis, 'none');
    end if;
    update pipeline.fee_schedule_registrations set basis = case when lower(v_basis) = 'annual' then 'indicative_annual' else 'annual' end
     where schedule_key = v_sched and state = 'active';  -- test only: the list's rows now carry the other label of the family
    select array_agg(f.id order by f.id) into v_rows from catalogue.course_fees f
     where f.source_id = src and f.status = 'active' and f.fee_type = 'provider_current_tuition'
       and (select e.detail->>'schedule' from pipeline.admin_control_events e where e.action = 'pilot_write_v1' and e.area = 'fees' and e.detail->>'row_id' = f.id::text order by e.id desc limit 1) = v_sched;
    r := security.fee_schedule_basis_as_registered_v1(v_rows, 's2205 test', true, 's2205 test');
    if (r->>'corrected')::int <> cardinality(v_rows) then raise exception 's2205 (I): the label route did not correct every row: %', r; end if;
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'reason' = 'changed_after_receipt') then
      raise exception 's2205 (I): a relabelled row failed changed_after_receipt: %', r; end if;
    if not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'not_validated') then
      raise exception 's2205 (I): before the validator the relabelled row is not not_validated: %', r; end if;
    for v_x in select * from jsonb_array_elements((security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false))->'cohort') loop
      perform security.pilot_write_validate_v1((v_x->>'receipt')::bigint);  -- the validator judges each new receipt; its trigger runs the proof
    end loop;
    select g.gate_status into v_gate from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
    if v_gate is distinct from 'approved' then
      raise exception 's2205 (I): after the validator judged the relabelled rows the gate did not open (%): %', v_gate, security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false); end if;
    raise exception 's2205-undo';
  exception when others then
    if sqlerrm like 's2205-undo-skip:%' then v_e := v_e || ' | (I) fixture list not annual family (' || substr(sqlerrm, 17) || ')';
    elsif sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (F) withdrawn and written again: judged by the latest receipt, the cohort is healthy and the real order opens the gate
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a withdrawal of the row
    values ('fees', 'value_withdraw', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'after', jsonb_build_object('status', 'inactive'),
                                                                   'reason', 's2205 test'));
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'latest_receipt_withdrawal') then
      raise exception 's2205 (F): between the withdrawal and the new write the row was not named: %', r; end if;
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for the list writing the same row again
    select e.area, e.action, e.target, e.detail from pipeline.admin_control_events e where e.id = rc returning id into rc2;
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' <> 'not_validated') then
      raise exception 's2205 (F): a row withdrawn and written again was not judged by its latest receipt: %', r; end if;
    r := security.pilot_write_validate_v1(rc2);
    select g.gate_status into v_gate from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
    if v_gate is distinct from 'approved' then raise exception 's2205 (F): withdrawn and written again kept the gate shut (%; %)', v_gate, r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (G) the latest receipt is a withdrawal: named, gate shut; the row stays in the cohort when its status is retired
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a withdrawal of the row
    values ('fees', 'value_withdraw', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'after', jsonb_build_object('status', 'inactive'),
                                                                   'reason', 's2205 test'));
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'latest_receipt_withdrawal') then
      raise exception 's2205 (G): an active row whose latest receipt is a withdrawal was not named: %', r; end if;
    if exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      raise exception 's2205 (G): a held proof opened the gate'; end if;
    update catalogue.course_fees set status = 'inactive' where id = fid;  -- test only: the withdrawal's own status
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text)
       or not exists (select 1 from jsonb_array_elements(r->'withdrawn_not_shown') w where w->>'fee_id' = fid::text) then
      raise exception 's2205 (G): part 3: a withdrawn row that is not shown still blocks or is not named withdrawn_not_shown: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (H) the basis by family
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    select e.detail->>'schedule' into v_sched from pipeline.admin_control_events e where e.id = rc;
    select r0.basis into v_basis from pipeline.fee_schedule_registrations r0 where r0.schedule_key = v_sched and r0.state = 'active' order by r0.updated_at desc limit 1;
    if security.fee_basis_family_v1(v_basis) is distinct from 'annual' then
      v_e := v_e || ' | (H) fixture list not annual family (' || coalesce(v_basis, 'none') || '): family test by label only';
      if security.fee_basis_family_v1('indicative_annual') is distinct from security.fee_basis_family_v1('annual') then
        raise exception 's2205 (H): annual and indicative_annual are not one family'; end if;
    else
      update pipeline.fee_schedule_registrations set basis = case when lower(v_basis) = 'annual' then 'indicative_annual' else 'annual' end
       where schedule_key = v_sched and state = 'active';  -- test only: the other annual-family label
      r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
      if r->>'outcome' is distinct from 'passed' then raise exception 's2205 (H): the other annual-family label did not pass: %', r; end if;
      update pipeline.fee_schedule_registrations set basis = 'total' where schedule_key = v_sched and state = 'active';  -- test only: another family
      r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
      if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'reason' = 'basis_not_as_registered') then
        raise exception 's2205 (H): a basis of another family was not named: %', r; end if;
    end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (J) part 3: one withdrawn row that is not shown leaves the cohort; the gate opens on the others; the row is named
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    select (security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false)->>'rows')::bigint into v_n0;
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a withdrawal of the row
    values ('fees', 'value_withdraw', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'after', jsonb_build_object('status', 'inactive'),
                                                                   'reason', 's2205 test'));
    update catalogue.course_fees set status = 'inactive' where id = fid;  -- test only: the withdrawal's own status
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'passed' or (r->>'rows')::bigint <> v_n0 - 1
       or not exists (select 1 from jsonb_array_elements(r->'withdrawn_not_shown') w where w->>'fee_id' = fid::text)
       or exists (select 1 from jsonb_array_elements(r->'cohort') x where x->>'fee_id' = fid::text) then
      raise exception 's2205 (J): the withdrawn row did not leave the cohort, named (% rows before): %', v_n0, r; end if;
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    select g.gate_status into v_gate from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
    if r->>'outcome' is distinct from 'opened' or v_gate is distinct from 'approved'
       or not exists (select 1 from pipeline.admin_control_events e where e.id = (r->>'recorded')::bigint
                        and exists (select 1 from jsonb_array_elements(e.detail->'withdrawn_not_shown') w where w->>'fee_id' = fid::text)) then
      raise exception 's2205 (J): the gate did not open on the % others with the withdrawn row named (%): %', v_n0 - 1, v_gate, r; end if;
    v_e := v_e || ' | (J) opened on ' || (r->>'rows') || ' of ' || v_n0;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (K) part 3: a restore puts the row back in the cohort and it is judged again
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a withdrawal of the row
    values ('fees', 'value_withdraw', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'after', jsonb_build_object('status', 'inactive'),
                                                                   'reason', 's2205 test'));
    update catalogue.course_fees set status = 'inactive' where id = fid;  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a restore of the row
    values ('fees', 'value_restore', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'after', jsonb_build_object('status', 'active'),
                                                                  'reason', 's2205 test'));
    update catalogue.course_fees set status = 'active' where id = fid;  -- test only: the restore's own status
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text)
       or exists (select 1 from jsonb_array_elements(r->'withdrawn_not_shown') w where w->>'fee_id' = fid::text) then
      raise exception 's2205 (K): a restored row was not back in the cohort and judged: %', r; end if;
    v_e := v_e || ' | (K) restored row judged ' || (select b->>'reason' from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text limit 1);
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (N) part 4 (release 283 section 1): an unverified row whose latest receipt is a re-verification (after unverified) blocks as held_row_unverified
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a re-verification that held the row
    values ('fees', 'fee_identity_reverify', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'after', jsonb_build_object('status', 'unverified'),
                                                                          'reason', 's2205 test'));
    update catalogue.course_fees set status = 'unverified' where id = fid;  -- test only
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'held_row_unverified')
       or exists (select 1 from jsonb_array_elements(r->'withdrawn_not_shown') w where w->>'fee_id' = fid::text)
       or exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      raise exception 's2205 (N): an unverified row after a re-verification did not block as held_row_unverified: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (O) part 4: a basis-correction receipt with no after.status on a row that is not active blocks as held_row_<status>
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a basis correction (no after.status)
    values ('fees', 'fee_short_course_basis_correct', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'reason', 's2205 test'));
    update catalogue.course_fees set status = 'inactive' where id = fid;  -- test only
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'held_row_inactive')
       or exists (select 1 from jsonb_array_elements(r->'withdrawn_not_shown') w where w->>'fee_id' = fid::text) then
      raise exception 's2205 (O): a basis correction with no after.status did not block: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (P) part 4: which actions withdraw is the setting: with fees.cohort_withdrawal_actions empty, even a genuine withdrawal keeps the row blocking
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    update pipeline.platform_toolset_settings set value = '[]'::jsonb where toolset_key = 'pipeline' and key = 'fees.cohort_withdrawal_actions';  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a withdrawal of the row
    values ('fees', 'value_withdraw', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'after', jsonb_build_object('status', 'inactive'),
                                                                   'reason', 's2205 test'));
    update catalogue.course_fees set status = 'inactive' where id = fid;  -- test only
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'held_row_inactive') then
      raise exception 's2205 (P): with no withdrawal action set, a withdrawn row left the cohort: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (Q) part 5 (release 286 section 1 (a)): a list row that is inactive or superseded while its latest receipt is still its own write is named and blocks
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    update catalogue.course_fees set status = 'inactive' where id = fid;  -- test only: no receipt, so the latest receipt is still the list's own write
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'held_row_inactive_own_write')
       or exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      raise exception 's2205 (Q): an inactive row whose latest receipt is its own write was not named held_row_inactive_own_write: %', r; end if;
    update catalogue.course_fees set status = 'superseded' where id = fid;  -- test only
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'held_row_superseded_own_write') then
      raise exception 's2205 (Q): a superseded row whose latest receipt is its own write was not named held_row_superseded_own_write: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (R) part 5 (release 286 section 1 (b)): a row superseded by the slot replacement route (the receipt names it in superseded_row_ids) leaves the cohort,
  -- named superseded_not_shown, and the gate opens on the others; the year relabel route (the receipt is the row's own) does the same
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    select (security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false)->>'rows')::bigint into v_n0;
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a slot replacement whose new row is outside this list
    values ('fees', 'fee_slot_replace', fid::text, jsonb_build_object('contract', 'pilot_write_v1', 'method', 'slot_supersede', 'table', 'catalogue.course_fees',
                                                                      'row_id', gen_random_uuid(), 'superseded_row_ids', jsonb_build_array(fid), 'reason', 's2205 test'));
    update catalogue.course_fees set status = 'superseded' where id = fid;  -- test only: the route's own status for the old row
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'passed' or (r->>'rows')::bigint <> v_n0 - 1
       or not exists (select 1 from jsonb_array_elements(r->'superseded_not_shown') w where w->>'fee_id' = fid::text and w->>'action' = 'fee_slot_replace')
       or exists (select 1 from jsonb_array_elements(r->'cohort') x where x->>'fee_id' = fid::text) then
      raise exception 's2205 (R): a row superseded by a slot replacement did not leave the cohort, named (% rows before): %', v_n0, r; end if;
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', true);
    select g.gate_status into v_gate from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
    if r->>'outcome' is distinct from 'opened' or v_gate is distinct from 'approved'
       or not exists (select 1 from pipeline.admin_control_events e where e.id = (r->>'recorded')::bigint
                        and exists (select 1 from jsonb_array_elements(e.detail->'superseded_not_shown') w where w->>'fee_id' = fid::text)) then
      raise exception 's2205 (R): the gate did not open on the % others with the superseded row named (%): %', v_n0 - 1, v_gate, r; end if;
    v_e := v_e || ' | (R) opened on ' || (r->>'rows') || ' of ' || v_n0;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a governed year relabel of the row (no after.status)
    values ('fees', 'course_fee_year_relabel', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'field', 'fee_year', 'reason', 's2205 test'));
    update catalogue.course_fees set status = 'superseded' where id = fid;  -- test only
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'passed'
       or not exists (select 1 from jsonb_array_elements(r->'superseded_not_shown') w where w->>'fee_id' = fid::text and w->>'action' = 'course_fee_year_relabel') then
      raise exception 's2205 (R): a row superseded by a year relabel did not leave the cohort, named: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (S) part 5: which supersessions leave is the setting: with fees.cohort_supersession_actions empty the superseded row blocks; a row still active keeps
  -- being judged; a receipt after the supersession (a restore) makes the row judged again
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a slot replacement
    values ('fees', 'fee_slot_replace', fid::text, jsonb_build_object('contract', 'pilot_write_v1', 'method', 'slot_supersede', 'table', 'catalogue.course_fees',
                                                                      'row_id', gen_random_uuid(), 'superseded_row_ids', jsonb_build_array(fid), 'reason', 's2205 test'));
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);  -- the row is still active: judged as before
    if exists (select 1 from jsonb_array_elements(r->'superseded_not_shown') w where w->>'fee_id' = fid::text) then
      raise exception 's2205 (S): an active row left the cohort on a supersession receipt: %', r; end if;
    update catalogue.course_fees set status = 'superseded' where id = fid;  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a restore after the supersession
    values ('fees', 'value_restore', fid::text, jsonb_build_object('row_id', fid, 'table', 'catalogue.course_fees', 'after', jsonb_build_object('status', 'active'),
                                                                  'reason', 's2205 test'));
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'held_row_superseded') then
      raise exception 's2205 (S): a receipt after the supersession did not make the row judged again: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;
  begin
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    update pipeline.platform_toolset_settings set value = '[]'::jsonb where toolset_key = 'pipeline' and key = 'fees.cohort_supersession_actions';  -- test only
    insert into pipeline.admin_control_events (area, action, target, detail)  -- test only: stands for a slot replacement
    values ('fees', 'fee_slot_replace', fid::text, jsonb_build_object('contract', 'pilot_write_v1', 'method', 'slot_supersede', 'table', 'catalogue.course_fees',
                                                                      'row_id', gen_random_uuid(), 'superseded_row_ids', jsonb_build_array(fid), 'reason', 's2205 test'));
    update catalogue.course_fees set status = 'superseded' where id = fid;  -- test only
    r := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false);
    if r->>'outcome' is distinct from 'held' or not exists (select 1 from jsonb_array_elements(r->'blocking') b where b->>'fee_id' = fid::text and b->>'reason' = 'held_row_superseded_own_write') then
      raise exception 's2205 (S): with no supersession action set, a superseded row left the cohort: %', r; end if;
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (U) s2207 (release 286 section 2): the apply's year-context test reads an underscore as a word separator, as the reader does: a context whose fee word
  -- and year are joined by an underscore passes D-4; a context with no year still fails it. Any registration of the list kind; the call is rolled back.
  declare v_reg pipeline.fee_schedule_registrations; v_ctx text; v_msg text;
  begin
    select * into v_reg from pipeline.fee_schedule_registrations r0 where r0.state = 'active' and not r0.capture_only and r0.basis in ('annual', 'indicative_annual')
     order by r0.updated_at desc limit 1;
    if v_reg.schedule_key is null then raise exception 's2205 (U): no active list registration (fixture)'; end if;
    v_ctx := 'International Course Fees_' || v_reg.fee_year;
    if v_ctx ~* '\m(tuition|fees?)\M' then raise exception 's2205 (U): the case does not exercise the underscore'; end if;
    begin
      perform public.svc_fee_schedule_apply_verified_v1(v_reg.provider_cricos, v_reg.fee_year, v_reg.schedule_key, gen_random_uuid(), repeat('0', 64), v_ctx, '[]'::jsonb);
      raise exception 's2205-undo-call:returned';
    exception when others then v_msg := sqlerrm;
    end;
    if v_msg like 'D-4: missing retained year%' then raise exception 's2205 (U): an underscore-joined fee word and year still fail D-4'; end if;
    begin
      perform public.svc_fee_schedule_apply_verified_v1(v_reg.provider_cricos, v_reg.fee_year, v_reg.schedule_key, gen_random_uuid(), repeat('0', 64), 'International Course Fees_', '[]'::jsonb);
      raise exception 's2205-undo-call:returned';
    exception when others then
      if sqlerrm not like 'D-4: missing retained year%' then raise exception 's2205 (U): a context with no year passed D-4 (%)', sqlerrm; end if;
    end;
    v_e := v_e || ' | (U) underscore passes D-4 (next: ' || left(v_msg, 60) || ')';
  end;

  -- (L) part 3: one run validates every cohort receipt; one proof event at the end of the run; the gate opens
  begin
    set constraints pipeline.fee_schedule_gate_after_run deferred;  -- the end-of-run trigger as it runs live
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);
    v_cohort := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false)->'cohort';
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    for v_x in select * from jsonb_array_elements(v_cohort) loop
      perform security.pilot_write_validate_v1((v_x->>'receipt')::bigint);
    end loop;
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    if v_n1 <> v_n0 or exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      raise exception 's2205 (L): a proof ran part way through the run (% -> %)', v_n0, v_n1; end if;
    set constraints pipeline.fee_schedule_gate_after_run immediate;  -- stands for the commit at the end of the validator firing
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    select g.gate_status into v_gate from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
    if v_n1 <> v_n0 + 1 or v_gate is distinct from 'approved' then
      raise exception 's2205 (L): % receipts in one run wrote % proof events (gate %), not one that opened it', jsonb_array_length(v_cohort), v_n1 - v_n0, v_gate; end if;
    v_e := v_e || ' | (L) ' || jsonb_array_length(v_cohort) || ' receipts, 1 proof';
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (M) release 280 section 1: a sibling turning invalid in the same run keeps the gate shut; the one proof names it
  begin
    set constraints pipeline.fee_schedule_gate_after_run deferred;
    delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    perform search.refresh_course_enrichment_scoped_v1(v_courses, true);
    v_cohort := security.fee_schedule_prepublication_proof_v1(src, null, 's2205 test', false)->'cohort';
    -- test only: the sibling row and its receipt stay as they are (so every check before the outcome passes); its course gains a registered total equal
    -- to its annual fee over a multi-year duration, so only this run's validator outcome (plausibility) can hold it; the previous outcome passed
    if security.fee_basis_family_v1((select f.basis from catalogue.course_fees f where f.id = sib)) is distinct from 'annual' then
      raise exception 's2205-undo-skip:%', (select f.basis from catalogue.course_fees f where f.id = sib); end if;
    insert into catalogue.course_fees
    select (jsonb_populate_record(null::catalogue.course_fees, to_jsonb(f) || jsonb_build_object('id', gen_random_uuid(), 'fee_type', 'tuition',
                                                                                                 'basis', 'registered_total_course', 'source_fee_key', 's2205 test registered total',
                                                                                                 'created_at', now(), 'updated_at', now()))).*
      from catalogue.course_fees f where f.id = sib;
    update catalogue.courses set duration_value = 3, duration_unit = 'years' where id = (select f.course_id from catalogue.course_fees f where f.id = sib);
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    for v_x in select * from jsonb_array_elements(v_cohort) loop
      perform security.pilot_write_validate_v1((v_x->>'receipt')::bigint);
    end loop;
    set constraints pipeline.fee_schedule_gate_after_run immediate;  -- the end of the run
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof' and target = src::text;
    if exists (select 1 from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      raise exception 's2205 (M): a run with a sibling turned invalid opened the gate'; end if;
    if v_n1 <> v_n0 + 1 or not exists (select 1 from pipeline.admin_control_events e where e.area = 'fees' and e.action = 'fee_schedule_prepublication_proof'
                                            and e.target = src::text and e.detail->>'outcome' = 'held'
                                            and exists (select 1 from jsonb_array_elements(e.detail->'blocking') b where b->>'fee_id' = sib::text and b->>'reason' like 'held\_%')) then
      raise exception 's2205 (M): the one proof did not name the sibling from this run''s outcome (% -> %): %', v_n0, v_n1,
        (select e.detail from pipeline.admin_control_events e where e.area = 'fees' and e.action = 'fee_schedule_prepublication_proof' and e.target = src::text order by e.id desc limit 1); end if;
    v_e := v_e || ' | (M) sibling held by this run: ' || (select b->>'reason' from pipeline.admin_control_events e, jsonb_array_elements(e.detail->'blocking') b
                                                         where e.area = 'fees' and e.action = 'fee_schedule_prepublication_proof' and e.target = src::text and b->>'fee_id' = sib::text
                                                         order by e.id desc limit 1);
    raise exception 's2205-undo';
  exception when others then
    if sqlerrm like 's2205-undo-skip:%' then v_e := v_e || ' | (M) sibling not annual family (' || substr(sqlerrm, 17) || ')';
    elsif sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (T) the check-only proof timed on the largest fee list (release 278 section 1: against the 110 s limit)
  begin
    select f.source_id, count(*) into c from catalogue.course_fees f join pipeline.sources s on s.id = f.source_id and s.source_type = 'provider_fee_schedule' and s.status = 'active'
     where f.fee_type = 'provider_current_tuition' group by 1 order by 2 desc, 1 limit 1;
    delete from search.enrichment_source_gates where source_id = c.source_id and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
    v_t0 := clock_timestamp();
    r := security.fee_schedule_prepublication_proof_v1(c.source_id, null, 's2205 test', false);
    if r->>'outcome' is null or r->>'outcome' like 'gate_%' then raise exception 's2205 (T): the largest list was not proved: %', r; end if;
    v_e := v_e || ' | (T) ' || coalesce(r->>'rows', '0') || ' rows in ' || round(extract(epoch from clock_timestamp() - v_t0) * 1000) || ' ms';
    raise exception 's2205-undo';
  exception when others then if sqlerrm <> 's2205-undo' then raise; end if;
  end;

  -- (E) check only, each fee list source with no gate row today
  select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof';
  for c in select s.id from pipeline.sources s where s.source_type = 'provider_fee_schedule' and s.status = 'active'
              and not exists (select 1 from search.enrichment_source_gates g where g.source_id = s.id and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition')
            order by s.id loop
    r := security.fee_schedule_prepublication_proof_v1(c.id, null, 's2205 test', false);
    v_e := v_e || ' | ' || left(c.id::text, 8) || ' ' || coalesce(r->>'outcome', '?') || ' rows ' || coalesce(r->>'rows', '0')
           || coalesce(' ' || (select string_agg(left(b->>'fee_id', 8) || ':' || (b->>'reason'), ', ') from jsonb_array_elements(r->'blocking') b), '');
  end loop;
  select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_prepublication_proof';
  if v_n1 <> v_n0 then raise exception 's2205 (E): a check-only proof wrote a row'; end if;

  raise exception 'CF-DBTEST-PASSED s2205 (fixture source %, % courses; ungated now:%)', left(src::text, 8), cardinality(v_courses), v_e;
end $t$;
