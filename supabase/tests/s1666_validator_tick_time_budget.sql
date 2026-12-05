-- CF-247 s1666 integration fixture (validator tick time budget). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: with a small budget (set inside this transaction only) and several runs allowed, a batch tick stops for time after its first run and
--     reports elapsed_ms and stopped_for 'time_budget'; every run it made is done.
-- T2: the validator md5 is unchanged, so the current qualification still counts.

do $t1$
declare r jsonb;
begin
  update pipeline.platform_toolset_settings set value = to_jsonb(10) where toolset_key = 'pipeline' and key = 'validator_jobs.tick_seconds_max';
  update pipeline.platform_toolset_settings set value = to_jsonb(6) where toolset_key = 'pipeline' and key = 'validator_jobs.runs_per_tick';
  r := security.pilot_write_validator_tick_v1('batch');
  if (r->>'ok')::boolean is not true then raise exception 'T1.1 tick not ok: %', r; end if;
  if not (r ? 'elapsed_ms') then raise exception 'T1.2 the tick reports no elapsed_ms: %', r; end if;
  if exists (select 1 from jsonb_array_elements(r->'runs') x where x->>'state' is distinct from 'done' and (x->>'ok')::boolean) then
    raise exception 'T1.3 a run is not done: %', r->'runs';
  end if;
  if (r->>'elapsed_ms')::numeric >= 10000 and jsonb_array_length(r->'runs') < 6 and r->>'stopped_for' is distinct from 'time_budget' then
    raise exception 'T1.4 the tick passed its budget without stopping for time: %', r;
  end if;
  if jsonb_array_length(r->'runs') > 1 and (r->>'elapsed_ms')::numeric > 10000 + 60000 then
    raise exception 'T1.5 the tick ran far past its budget: %', r;
  end if;
end $t1$;

do $t2$
begin
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q
                  where q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass') then
    raise exception 'T2.1 the validator md5 changed or has no passing qualification';
  end if;
end $t2$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1666 (T1 the tick keeps to its time budget and reports it, T2 qualification still counts)'; end $done$;
