-- CF-247 s1661 integration fixture (COORD-20261206-186; validator v8). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack (now 41 cases, with corrected_receipt and source_from_after) passes on v8.
-- T2: live invalid receipts that a later receipt on the same row corrects (AER corrects_event, English original_write_event) are judged with the
--     correction applied: checks.correction names the correcting event, and they are no longer invalid for the part the correction supplies.
-- T3: live receipt_incomplete (source) receipts whose own after writes a registered source_id are no longer receipt_incomplete for the source.
-- T4: the write switches stay 0.

do $t1$
declare r jsonb;
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v8%' then
    raise exception 'T1.0 validate_v1 is not v8';
  end if;
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
  if (r->>'cases')::int < 41 then raise exception 'T1.2 expected at least 41 cases, got %', r->>'cases'; end if;
end $t1$;

do $t2$
declare s record; v jsonb; n int := 0; v_kinds text[] := '{}';
begin
  for s in
    select o.receipt_event_id ev, o.reason, c.id cfx, case when c.detail ? 'corrects_event' then 'corrects_event' else 'original_write_event' end kind
      from pipeline.pilot_write_outcomes_latest_v1 o
      join lateral (select x.id, x.detail from pipeline.admin_control_events x
                     where x.id > o.receipt_event_id and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
                       and (x.detail->>'corrects_event' = o.receipt_event_id::text or x.detail->>'original_write_event' = o.receipt_event_id::text)
                       and x.detail->>'row_id' = o.target_row
                     order by x.id desc limit 1) c on true
     where o.state = 'invalid' and o.reason in ('source_missing', 'value_differs') and o.receipt_event_id in (95904, 95905, 93810, 93811)
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, true);
    if (v->'checks'->'correction'->>'event')::bigint is distinct from s.cfx then
      raise exception 'T2.1 receipt % correction % not applied (checks %)', s.ev, s.cfx, v->'checks';
    end if;
    if v->>'state' = 'invalid' then raise exception 'T2.2 corrected receipt % still invalid: % (checks %)', s.ev, v->>'reason', v->'checks'; end if;
    v_kinds := v_kinds || s.kind; n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 none of the named corrected receipts was found invalid; the case was not exercised'; end if;
end $t2$;

do $t3$
declare s record; v jsonb; n int := 0;
begin
  for s in
    select o.receipt_event_id ev
      from pipeline.pilot_write_outcomes_latest_v1 o join pipeline.admin_control_events e on e.id = o.receipt_event_id
     where o.reason = 'receipt_incomplete' and o.missing = '{source}' and coalesce(e.detail->>'source_id', '') = ''
       and exists (select 1 from pipeline.sources src where src.id::text = e.detail->'after'->>'source_id')
     order by o.receipt_event_id desc limit 3
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, true);
    if v->>'reason' = 'receipt_incomplete' and v->'missing' ? 'source' then raise exception 'T3.1 receipt % still misses its source (checks %)', s.ev, v->'checks'; end if;
    if v->'checks'->>'source' is distinct from 'exists' then raise exception 'T3.2 receipt % source check %', s.ev, v->'checks'->>'source'; end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T3.0 no live receipt met the preconditions; the case was not exercised'; end if;
end $t3$;

do $t4$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T4.1 a validator write switch is on';
  end if;
end $t4$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1661 (T1 qualification pack 41 on v8, T2 corrected receipts judged with their correction, T3 source from the receipt''s own after, T4 switches off)'; end $done$;
