-- CF-247 s1652 integration fixture (COORD-20261205-181; validator v7). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept (no outcome, qualification, receipt or row change). It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack passes on v7.
-- T2: live aer_policy_row_write receipts whose row quote is found (independently, here) in the page text of the row's own evidence get past the
--     machine check (checks.machine_check quote_on_stored_page; no longer machine_check_unavailable).
-- T3: a row whose quote is not on its page (changed inside this transaction, with a receipt that matches it) is invalid / machine_check_failed
--     (quote_not_on_page).
-- T4: the write switches stay 0.

do $t1$
declare r jsonb;
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v7%' then
    raise exception 'T1.0 validate_v1 is not v7';
  end if;
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
end $t1$;

do $t2$
declare s record; v jsonb; n int := 0;
begin
  for s in
    with cand as materialized (
      select o.receipt_event_id ev, er.quote, er.evidence_id
        from pipeline.pilot_write_outcomes_latest_v1 o
        join catalogue.course_entry_requirements er on er.id::text = o.target_row
       where o.reason = 'machine_check_unavailable' and o.action = 'aer_policy_row_write' and o.mismatched_keys = '{}'
       order by o.receipt_event_id desc limit 6)
    select c.ev from cand c
     where position(lower(regexp_replace(c.quote, '\s+', ' ', 'g')) in lower(regexp_replace(coalesce(
             (select x.output->>'text' from pipeline.reader_job_results x where x.evidence_id = c.evidence_id and x.route = 'page_text_v1' and x.status = 'ok'
               order by x.recorded_at desc limit 1), ''), '\s+', ' ', 'g'))) > 0
     limit 3
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, true);  -- with the read-back, so the outcome (and its checks) is written, not deferred
    if v->'checks'->>'machine_check' is distinct from 'quote_on_stored_page' then
      raise exception 'T2.1 receipt % machine check % (%/%)', s.ev, v->'checks'->>'machine_check', v->>'state', v->>'reason';
    end if;
    if v->>'reason' = 'machine_check_unavailable' then raise exception 'T2.2 receipt % still machine_check_unavailable', s.ev; end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 no live AER receipt met the preconditions; the case was not exercised'; end if;
end $t2$;

do $t3$
declare er catalogue.course_entry_requirements%rowtype; e pipeline.admin_control_events%rowtype; a record; v jsonb; v_id bigint;
begin
  select x.* into er from catalogue.course_entry_requirements x
    join pipeline.pilot_write_outcomes_latest_v1 o on o.target_row = x.id::text
   where o.action = 'aer_policy_row_write' order by o.receipt_event_id desc limit 1;
  select * into e from pipeline.admin_control_events where id = (select o.receipt_event_id from pipeline.pilot_write_outcomes_latest_v1 o
                                                                  where o.target_row = er.id::text order by o.receipt_event_id desc limit 1);
  select id, content_hash, storage_path, source_id into a from pipeline.evidence_artifacts where id = er.evidence_id;
  update catalogue.course_entry_requirements set quote = 'S1652 FIXTURE: this sentence is not on the stored page' where id = er.id;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values (e.area, 'aer_policy_row_write', 's1652-fixture', e.detail || jsonb_build_object(
            'after', (select to_jsonb(x) from catalogue.course_entry_requirements x where x.id = er.id),
            'evidence', jsonb_build_object('id', a.id, 'sha256', a.content_hash, 'storage_path', a.storage_path), 'source_id', coalesce(e.detail->>'source_id', a.source_id::text)))
  returning id into v_id;
  v := security.pilot_write_validate_v1(v_id, 0, false);
  if (v->>'state') || '/' || (v->>'reason') is distinct from 'invalid/machine_check_failed' or v->'checks'->>'machine_check' is distinct from 'quote_not_on_page' then
    raise exception 'T3.1 a quote not on its page gave %/% (machine check %, checks %)', v->>'state', v->>'reason', v->'checks'->>'machine_check', v->'checks';
  end if;
end $t3$;

do $t4$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T4.1 a validator write switch is on';
  end if;
end $t4$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1652 (T1 qualification pack on v7, T2 live AER quotes on their pages pass the machine check, T3 a quote not on its page is invalid, T4 switches off)'; end $done$;
