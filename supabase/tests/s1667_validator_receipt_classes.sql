-- CF-247 s1667 integration fixture (COORD-20261206-211 and -212; validator v11). Run by scripts/ci/db-test.sh inside one transaction that always
-- ends in an exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack passes on v11 (44 cases).
-- T2: live receipts whose action is a declared non-write (no row named) are cannot_validate / not_a_row_write; FI 75617 (holds only) too.
-- T3: FI 75600 and 75616 (counts, no rows) are cannot_validate / summary_without_rows.
-- T4: live receipt_incomplete receipts on entry rows now retired (not since completed by a follow-up or correction), with a later receipt
--     naming the row, are row_retired_later naming that receipt; those with no later receipt stay receipt_incomplete.
-- T5: the write switches stay 0.

do $t1$
declare r jsonb;
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v11%' then
    raise exception 'T1.0 validate_v1 is not v11';
  end if;
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
  if coalesce((r->>'cases')::int, 0) < 44 then raise exception 'T1.2 expected at least 44 cases, got %', r->>'cases'; end if;
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q where q.id = (r->>'qualification_id')::bigint) then
    raise exception 'T1.3 the qualification was not recorded';
  end if;
end $t1$;

do $t2$
declare s record; v jsonb; n int := 0;
begin
  for s in
    select distinct on (o.receipt_event_id) o.receipt_event_id ev
      from pipeline.pilot_write_outcomes o
     where o.reason = 'no_row_named' and o.action in ('course_lifecycle_proposal', 'course_lifecycle_decided', 'eng_hold', 'eng_mapping_draft')
     order by o.receipt_event_id desc limit 4
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, false);
    if (v->>'state') || '/' || (v->>'reason') is distinct from 'cannot_validate/not_a_row_write' then
      raise exception 'T2.1 receipt % gave %/%', s.ev, v->>'state', v->>'reason';
    end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 no live non-write receipt found; the case was not exercised'; end if;
  v := security.pilot_write_validate_v1(75617, 0, false);
  if (v->>'state') || '/' || (v->>'reason') is distinct from 'cannot_validate/not_a_row_write' then
    raise exception 'T2.2 FI 75617 gave %/%', v->>'state', v->>'reason';
  end if;
end $t2$;

do $t3$
declare i bigint; v jsonb;
begin
  foreach i in array array[75600, 75616]::bigint[] loop
    v := security.pilot_write_validate_v1(i, 0, false);
    if (v->>'state') || '/' || (v->>'reason') is distinct from 'cannot_validate/summary_without_rows' then
      raise exception 'T3.1 receipt % gave %/%', i, v->>'state', v->>'reason';
    end if;
  end loop;
end $t3$;

do $t4$
declare s record; v jsonb; v_later boolean; n_ret int := 0; n_inc int := 0;
begin
  for s in
    select l.ev, l.target_row
      from (select distinct on (o.receipt_event_id) o.receipt_event_id ev, o.target_row, o.reason, o.target_table
              from pipeline.pilot_write_outcomes o
             where o.target_table = 'catalogue.course_entry_requirements'
             order by o.receipt_event_id, o.id desc) l
      join catalogue.course_entry_requirements er on er.id::text = l.target_row and er.status in ('inactive', 'superseded')
     where l.reason = 'receipt_incomplete'
       -- a receipt a lane has since completed by a follow-up or correction is judged on that, not here
       and not exists (select 1 from pipeline.admin_control_events c where c.id > l.ev
                         and l.ev::text in (c.detail->>'corrects_event', c.detail->>'follow_up_of', c.detail->>'original_write_event'))
     order by l.ev limit 12
  loop
    v_later := exists (select 1 from pipeline.admin_control_events x
                        where x.id > s.ev and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
                          and (x.detail->>'row_id' = s.target_row or x.detail->>'entity_id' = s.target_row
                               or (jsonb_typeof(x.detail->'superseded_row_ids') = 'array' and x.detail->'superseded_row_ids' ? s.target_row)));
    v := security.pilot_write_validate_v1(s.ev, 0, false);
    if v_later then
      if (v->>'state') || '/' || (v->>'reason') is distinct from 'cannot_validate/row_retired_later' then
        raise exception 'T4.1 receipt % (later receipt exists) gave %/%', s.ev, v->>'state', v->>'reason';
      end if;
      if not exists (select 1 from pipeline.pilot_write_outcomes o where o.id = (v->>'outcome_id')::bigint and o.superseded_by_event_id > s.ev) then
        raise exception 'T4.2 receipt % names no later receipt', s.ev;
      end if;
      n_ret := n_ret + 1;
    else
      if (v->>'state') || '/' || (v->>'reason') is distinct from 'cannot_validate/receipt_incomplete' then
        raise exception 'T4.3 receipt % (no later receipt) gave %/%', s.ev, v->>'state', v->>'reason';
      end if;
      n_inc := n_inc + 1;
    end if;
  end loop;
  if n_ret = 0 then raise exception 'T4.0 no retired row with a later receipt found; the case was not exercised'; end if;
end $t4$;

do $t5$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T5.1 a validator write switch is on';
  end if;
end $t5$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1667 (T1 qualification pack on v11, T2 not_a_row_write, T3 summary_without_rows, T4 row_retired_later, T5 switches off)'; end $done$;
