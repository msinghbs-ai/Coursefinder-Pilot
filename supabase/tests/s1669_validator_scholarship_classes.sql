-- CF-247 s1669 integration fixture (COORD-20261206-227; validator v13). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack passes on v13.
-- T2: S4-SCH's C82 hold follow-ups 99624 to 99639 (writes_row false, before = after) are cannot_validate / not_a_row_write.
-- T3: ACU Industry PhD 99642 (published) is read back by stable key on both consumers; no readback_unavailable.
-- T4: Auckland held value write 99644 is not machine_check_failed; checks.machine_check is held_value_only.
-- T5: hold-reason correction 99645 is no longer target_not_registered.
-- T6: the write switches stay 0.

do $t1$
declare r jsonb;
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v13%' then
    raise exception 'T1.0 validate_v1 is not v13';
  end if;
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
end $t1$;

do $t2$
declare i bigint; v jsonb; n int := 0;
begin
  for i in select x.id from pipeline.admin_control_events x where x.id between 99624 and 99639 and x.detail->>'writes_row' = 'false' order by x.id limit 5 loop
    v := security.pilot_write_validate_v1(i, 0, true);
    if (v->>'state') || '/' || (v->>'reason') is distinct from 'cannot_validate/not_a_row_write' then
      raise exception 'T2.1 receipt % gave %/%', i, v->>'state', v->>'reason';
    end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 no hold follow-up found'; end if;
end $t2$;

do $t3$
declare v jsonb; c jsonb;
begin
  v := security.pilot_write_validate_v1(99642, 0, true);
  if v->>'reason' = 'readback_unavailable' then raise exception 'T3.1 99642 still readback_unavailable'; end if;
  select o.consumer into c from pipeline.pilot_write_outcomes o where o.id = (v->>'outcome_id')::bigint;
  if c->>'website' is distinct from 'showing' or c->>'zoho' is distinct from 'showing' then
    raise exception 'T3.2 99642 consumers % (state %/%)', c, v->>'state', v->>'reason';
  end if;
end $t3$;

do $t4$
declare v jsonb; k jsonb;
begin
  v := security.pilot_write_validate_v1(99644, 0, true);
  if v->>'reason' = 'machine_check_failed' then raise exception 'T4.1 99644 still machine_check_failed'; end if;
  select o.checks into k from pipeline.pilot_write_outcomes o where o.id = (v->>'outcome_id')::bigint;
  if k->>'machine_check' is distinct from 'held_value_only' then
    raise exception 'T4.2 99644 machine check % (state %/%)', k->>'machine_check', v->>'state', v->>'reason';
  end if;
end $t4$;

do $t5$
declare v jsonb;
begin
  v := security.pilot_write_validate_v1(99645, 0, true);
  if v->>'reason' = 'target_not_registered' then raise exception 'T5.1 99645 still target_not_registered'; end if;
end $t5$;

do $t6$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T6.1 a validator write switch is on';
  end if;
end $t6$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1669 (T1 qualification on v13, T2 hold follow-ups not_a_row_write, T3 stable-key read-back, T4 held_value_only, T5 holds target registered, T6 switches off)'; end $done$;
