-- CF-247 s1649 integration fixture (ruling C70; validator v6). Run by scripts/ci/db-test.sh inside one transaction that always ends in an exception,
-- so nothing is kept (no outcome row, no qualification row). It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack (now with the two C70 (c) cases) passes on the v6 validator.
-- T2 (C70 b): live withdrawal receipts (fees set superseded or inactive) whose consumers independently show them withdrawn validate.
-- T3 (C70 a): live pilot course writes with no refresh revision since the receipt, whose stored items were rebuilt after the write and whose
--     consumers independently show them, validate; the outcome records refresh no_revision and stored_rebuilt true.
-- T4: the write switches stay 0 and no receipt or live row is written apart from outcome rows (rolled back).
-- Each live sample is chosen by preconditions computed here, not by the validator, so the validator must agree with an independent reading.

do $t1$
declare r jsonb;
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v6%' then
    raise exception 'T1.0 validate_v1 is not v6';
  end if;
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
  if (r->>'cases')::int < 39 then raise exception 'T1.2 expected at least 39 cases (37 + 2 for C70 c), got %', r->>'cases'; end if;
end $t1$;

do $t2$
declare s record; v jsonb; n int := 0;
begin
  for s in
    with cand as materialized (
      select e.id ev, f.id fee, f.course_id
        from pipeline.pilot_write_outcomes_latest_v1 o
        join pipeline.admin_control_events e on e.id = o.receipt_event_id
        join catalogue.course_fees f on f.id::text = o.target_row
       where o.state = 'cannot_validate' and o.reason = 'consumer_not_showing' and o.target_table = 'catalogue.course_fees'
         and e.detail->'after'->>'status' in ('superseded', 'inactive') and f.status in ('superseded', 'inactive')
         and o.mismatched_keys = '{}'
       order by e.id desc limit 8)  -- fixed: read-backs only for a few candidates, inside the API's time limit
    select c.ev from cand c cross join lateral security.sync_item_readback_v1(array[c.course_id]) x
     where (security.fee_readback_v2(c.fee))->>'class' = 'not_admitted'
       and x.website in ('showing', 'not_published') and x.zoho in ('showing', 'not_in_scope')
     order by c.ev desc limit 2
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, true);
    if v->>'state' not in ('valid', 'recovered') then raise exception 'T2.1 withdrawal receipt % gave %/% (checks %)', s.ev, v->>'state', v->>'reason', v->'checks'; end if;
    if v->'checks'->>'refresh' is distinct from 'not_required_withdrawal' then raise exception 'T2.2 receipt % refresh check %', s.ev, v->'checks'->>'refresh'; end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 no live withdrawal receipt met the preconditions; the case was not exercised'; end if;
end $t2$;

do $t3$
declare s record; v jsonb; n int := 0;
begin
  for s in
    with cand as materialized (
      select e.id ev, e.created_at, i.id intake, i.course_id
        from pipeline.pilot_write_outcomes_latest_v1 o
        join pipeline.admin_control_events e on e.id = o.receipt_event_id
        join catalogue.course_intakes i on i.id::text = o.target_row
       where o.state = 'cannot_validate' and o.reason = 'refresh_not_acknowledged' and o.target_table = 'catalogue.course_intakes'
         and e.detail->'after'->>'status' = 'active' and i.status = 'active' and o.mismatched_keys = '{}'
         and not exists (select 1 from pipeline.refresh_revisions r where r.course_id = i.course_id and r.requested_at >= e.created_at)
       order by e.id desc limit 8)  -- fixed: read-backs only for a few candidates, inside the API's time limit
    select c.ev from cand c cross join lateral security.sync_item_readback_v1(array[c.course_id]) x
     where x.website = 'showing' and x.zoho = 'showing' and x.website_stored_at >= c.created_at and x.zoho_stored_at >= c.created_at
       and (security.intake_readback_v1(c.intake))->>'class' = 'showing'
     order by c.ev desc limit 2
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, true);
    if v->>'state' not in ('valid', 'recovered') then raise exception 'T3.1 intake receipt % gave %/% (checks %)', s.ev, v->>'state', v->>'reason', v->'checks'; end if;
    if v->'checks'->>'refresh' is distinct from 'no_revision' or v->'checks'->>'stored_rebuilt' is distinct from 'true' then
      raise exception 'T3.2 receipt % checks %', s.ev, v->'checks';
    end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T3.0 no live intake receipt met the preconditions; the case was not exercised'; end if;
end $t3$;

do $t4$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T4.1 a validator write switch is on';
  end if;
  if exists (select 1 from pipeline.pilot_write_validator_fixtures) or exists (select 1 from pipeline.pilot_write_validator_key_fixtures) then
    raise exception 'T4.2 fixture rows survived';
  end if;
end $t4$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1649 (T1 qualification pack with C70 c, T2 withdrawals validate, T3 no-revision writes validate on rebuilt stored items, T4 switches off)'; end $done$;
