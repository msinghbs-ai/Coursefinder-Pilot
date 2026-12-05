-- CF-247 s1662 integration fixture (recheck reads back like a batch). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept (no run row, no outcome). It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: a recheck run on the live invalid receipts reconciles (state done): every receipt counted as validated has an outcome of this run, and
--     receipts left for want of read-back budget are reported as deferred, not validated.
-- T2: the validator md5 is unchanged by this release (run_v1 is outside it), so the current qualification still counts; switches stay 0.

do $t1$
declare r jsonb; v_out int;
begin
  if not exists (select 1 from pipeline.pilot_write_outcomes_latest_v1 where state = 'invalid' and validated_at < now() - interval '1 minute') then
    raise exception 'T1.0 no invalid receipt to recheck; the case was not exercised';
  end if;
  r := security.pilot_write_validator_run_v1('recheck', 60);
  if (r->>'ok')::boolean is not true then raise exception 'T1.1 recheck refused: %', r; end if;
  if r->>'state' is distinct from 'done' then raise exception 'T1.2 recheck run % is %: %', r->>'run', r->>'state', r; end if;
  if not (r->'result' ? 'deferred') then raise exception 'T1.3 the recheck result carries no deferred count: %', r->'result'; end if;
  select count(*) into v_out from pipeline.pilot_write_outcomes o where o.run_id = (r->>'run')::bigint;
  if v_out < (r->>'validated')::int then raise exception 'T1.4 % validated but only % outcomes', r->>'validated', v_out; end if;
end $t1$;

do $t2$
begin
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q
                  where q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass') then
    raise exception 'T2.1 the validator md5 changed or has no passing qualification';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T2.2 a validator write switch is on';
  end if;
end $t2$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1662 (T1 recheck reconciles with read-back and reports deferred, T2 qualification still counts, switches off)'; end $done$;
