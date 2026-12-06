-- CF-247 s1690 integration fixture (COORD-20261206-227 (d), -230). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack passes with the target changed.
-- T2: S4-SCH's hold-reason corrections 99645 and 99646 are no longer key_target_not_removal or target_not_registered; they are compared with the hold row.
-- T3: the write switches stay 0.

do $t1$
declare r jsonb;
begin
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
end $t1$;

do $t2$
declare i bigint; v jsonb;
begin
  foreach i in array array[99645, 99646]::bigint[] loop
    v := security.pilot_write_validate_v1(i, 0, true);
    if v->>'reason' in ('key_target_not_removal', 'target_not_registered', 'no_row_named') then
      raise exception 'T2.1 receipt % gave %/%', i, v->>'state', v->>'reason';
    end if;
    if not exists (select 1 from pipeline.pilot_write_outcomes o where o.id = (v->>'outcome_id')::bigint and o.target_table = 'pipeline.scholarship_publication_holds'
                     and cardinality(o.compared_keys) > 0) then
      raise exception 'T2.2 receipt % was not compared with the hold row (state %/%)', i, v->>'state', v->>'reason';
    end if;
  end loop;
end $t2$;

do $t3$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T3.1 a validator write switch is on';
  end if;
end $t3$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1690 (T1 qualification, T2 hold corrections compared with the hold row, T3 switches off)'; end $done$;
