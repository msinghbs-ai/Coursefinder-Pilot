-- Guards: CF-247 s2261 MDG-EvaluateSkipLocked (COORD-S1 release 430 section 2). Run after its migration in one transaction, then rolled back.
--   (A) with the new body, one run steps the admitted cycles nobody else holds, each once, oldest first, and answers with the same keys as before;
--   (B) no cycle outside the admitted ones is named; (C) the step function, the schedule and the validator are as they were.
-- The two-session proof (a held cycle is left for the next tick; the old body deadlocks) needs a second session and is
-- tests/fixtures/s2261/two-sessions.sh on a local PostgreSQL. Ends with CF-DBTEST-PASSED. Everything is rolled back. No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare v_adm uuid[]; v_free uuid[]; v_step text := md5(pg_get_functiondef('security.mdg_cycle_step_v1(uuid)'::regprocedure)); v_val text := security.pilot_write_validator_md5_v1();
        v_cron text; r jsonb; v_got uuid[];
begin
  select md5(string_agg(j.jobid || j.schedule || j.command || j.active, '|' order by j.jobid)) into v_cron from cron.job j;
  v_adm := array(select y.id from pipeline.mdg_cycles y where y.state = 'admitted' order by y.started_at);
  if cardinality(v_adm) = 0 then  -- none admitted now: the newest ended cycle stands in, inside this rolled-back transaction
    update pipeline.mdg_cycles set state = 'admitted', ended_at = null where id = (select y.id from pipeline.mdg_cycles y where y.state = 'ended' order by y.started_at desc limit 1 for update skip locked);
    v_adm := array(select y.id from pipeline.mdg_cycles y where y.state = 'admitted' order by y.started_at);
  end if;
  v_free := array(select z.id from (select y.id, y.started_at from pipeline.mdg_cycles y where y.id = any (v_adm) for update skip locked) z order by z.started_at);
  if cardinality(v_free) = 0 then raise exception 's2261: every admitted cycle is held by another session now; run again'; end if;
  r := security.mdg_evaluate_tick_v1();
  if r ? 'skipped' then raise exception 's2261: another evaluate run is active; run again'; end if;
  v_got := array(select (x->>'cycle')::uuid from jsonb_array_elements(r->'cycles_stepped') with ordinality z(x, n) order by z.n);
  if v_got is distinct from v_free then raise exception 's2261 (A): stepped % of the free %', v_got, v_free; end if;
  if (select array_agg(k order by k) from jsonb_object_keys(r) k) is distinct from string_to_array('cycles_stepped fees held_closed intakes ok', ' ') then
    raise exception 's2261 (A): the answer''s keys changed: %', r; end if;
  if not (v_got <@ v_adm) then raise exception 's2261 (B): a cycle that was not admitted was stepped'; end if;
  if v_step is distinct from md5(pg_get_functiondef('security.mdg_cycle_step_v1(uuid)'::regprocedure)) or v_val is distinct from security.pilot_write_validator_md5_v1()
     or v_cron is distinct from (select md5(string_agg(j.jobid || j.schedule || j.command || j.active, '|' order by j.jobid)) from cron.job j) then
    raise exception 's2261 (C): the step function, the validator or a schedule changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2261: % admitted, % free, % stepped in order; fees % and intakes % keys examined', cardinality(v_adm), cardinality(v_free), cardinality(v_got),
    r #>> '{fees,examined}', r #>> '{intakes,examined}';
end $t$;
