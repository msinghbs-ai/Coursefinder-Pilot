-- CF-247 s1663 integration fixture (ruling C82; validator v9). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack passes on v9.
-- T2: live English follow-up receipts that were consumer_not_showing only because the stored items predate the receipt, while the items were
--     rebuilt after the write the receipt cites, now pass the delivery check: checks.rebuilt_against names the cited event, stored_rebuilt true.
-- T3: the write switches stay 0.

do $t1$
declare r jsonb;
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v9%' then
    raise exception 'T1.0 validate_v1 is not v9';
  end if;
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
end $t1$;

do $t2$
declare s record; v jsonb; n int := 0;
begin
  for s in
    with cand as materialized (
      select o.receipt_event_id ev, (o.consumer->>'website_stored_at')::timestamptz ws, (o.consumer->>'zoho_stored_at')::timestamptz zs, e.created_at rcpt,
             (select max(x.created_at) from pipeline.admin_control_events x
               where x.id < e.id and x.id = any (array_remove(array[
                 case when coalesce(e.detail->>'original_write_event', '') ~ '^[0-9]+$' then (e.detail->>'original_write_event')::bigint end,
                 case when coalesce(e.detail->>'follow_up_of', '') ~ '^[0-9]+$' then (e.detail->>'follow_up_of')::bigint end], null))) cited_at
        from pipeline.pilot_write_outcomes o join pipeline.admin_control_events e on e.id = o.receipt_event_id
       where o.reason = 'consumer_not_showing' and o.action = 'eng_receipt_fix' and o.run_id >= 170
         and o.consumer->>'website' = 'showing' and o.consumer->>'zoho' = 'showing' and o.checks->>'stored_rebuilt' = 'false'
       order by o.receipt_event_id desc limit 6)
    select c.ev from cand c where c.cited_at is not null and c.ws < c.rcpt and c.ws >= c.cited_at and c.zs >= c.cited_at limit 3
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, true);
    if v->'checks'->'rebuilt_against'->>'event' is null then raise exception 'T2.1 receipt % has no rebuilt_against (checks %)', s.ev, v->'checks'; end if;
    if v->'checks'->>'stored_rebuilt' is distinct from 'true' then raise exception 'T2.2 receipt % stored_rebuilt % (checks %)', s.ev, v->'checks'->>'stored_rebuilt', v->'checks'; end if;
    if v->>'reason' = 'consumer_not_showing' then raise exception 'T2.3 receipt % still consumer_not_showing (consumer %)', s.ev, v->'consumer'; end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 no live follow-up receipt met the preconditions; the case was not exercised'; end if;
end $t2$;

do $t3$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T3.1 a validator write switch is on';
  end if;
end $t3$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1663 (T1 qualification pack on v9, T2 follow-up receipts judged against the write they cite, T3 switches off)'; end $done$;
