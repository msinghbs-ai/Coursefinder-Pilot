-- CF-247 s2086 held cycles never block a read (COORD-S1 release 84), rolled back. Fixture cycles on one university that has no open controller
-- cycle (chosen from the catalogue at run time):
--   A. held, nothing admitted, older than mdg.held_cycle_close_hours, no open run  -> ended; report.stop kept; report.closed; event logged
--   B. held, nothing admitted, younger than the setting                             -> stays held
--   C. held, admitted                                                                -> stays held
--   D. held, nothing admitted, old, its workflow run still open                      -> stays held
--   E. reading (running)                                                             -> stays reading, and is the only kind the read stage waits on
-- Then the live definitions: the read stage waits only on reading/admitted and ends due held cycles first; mdg-evaluate ends due held cycles.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_pid uuid; v_cty uuid; v_h numeric := greatest(security.pipeline_num_v1('mdg.held_cycle_close_hours', 1), 1);
        a uuid; b uuid; c uuid; d uuid; e uuid; v_run uuid; v jsonb; y pipeline.mdg_cycles; v_def text;
begin
  select p.id into v_pid from catalogue.providers p
   where not exists (select 1 from pipeline.mdg_cycles x where p.id = any (x.provider_ids) and x.state <> 'ended')
     and exists (select 1 from pipeline.mdg_cycles x where p.id = any (x.provider_ids))
   order by p.id limit 1;
  if v_pid is null then raise exception 'test setup: no university with an ended cycle and none open'; end if;
  select x.country_id into v_cty from pipeline.mdg_cycles x where v_pid = any (x.provider_ids) order by x.started_at desc limit 1;

  -- D's run: an open workflow run of the university (copied from its latest run, made open)
  insert into pipeline.university_runs (provider_id, trigger, reason, build, state, requested_by, started_at)
  values (v_pid, 'on_demand', 's2086 test: an open run', security.reader_build_intended_v1()->>'build', 'reading', 's2086-test', now())
  returning id into v_run;

  insert into pipeline.mdg_cycles (country_id, provider_ids, state, report, reason, started_at)
  values (v_cty, array[v_pid], 'held', jsonb_build_object('stop', 'HELD:INCOMPLETE_RECEIPT (s2086 test A)'), 's2086 test A', now() - make_interval(secs => ((v_h + 1) * 3600)::int))
  returning id into a;
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, report, reason, started_at)
  values (v_cty, array[v_pid], 'held', jsonb_build_object('stop', 'HELD:NO_READ_RESULT (s2086 test B)'), 's2086 test B', now() - interval '5 minutes')
  returning id into b;
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, report, reason, started_at, admitted_at)
  values (v_cty, array[v_pid], 'held', jsonb_build_object('stop', 'HELD:REVISION (s2086 test C)'), 's2086 test C', now() - make_interval(secs => ((v_h + 1) * 3600)::int), now() - interval '1 hour')
  returning id into c;
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, report, reason, started_at, requested_by)
  values (v_cty, array[v_pid], 'held', jsonb_build_object('stop', 'HELD:INCOMPLETE_RECEIPT (s2086 test D)'), 's2086 test D', now() - make_interval(secs => ((v_h + 1) * 3600)::int), 'workflow:' || v_run)
  returning id into d;
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, reason, started_at)
  values (v_cty, array[v_pid], 'reading', 's2086 test E', now() - make_interval(secs => ((v_h + 1) * 3600)::int))
  returning id into e;

  v := security.mdg_held_cycle_close_v1(v_pid);
  if (v->>'closed')::int <> 1 or v->'cycles' <> jsonb_build_array(a) then raise exception 'close: expected only A, got %', v; end if;
  select * into y from pipeline.mdg_cycles where id = a;
  if y.state <> 'ended' or y.ended_at is null or y.report->>'stop' <> 'HELD:INCOMPLETE_RECEIPT (s2086 test A)'
     or y.report->'closed'->>'held_reason' <> 'HELD:INCOMPLETE_RECEIPT (s2086 test A)' then raise exception 'A not ended with its reason: %', to_jsonb(y); end if;
  if not exists (select 1 from pipeline.admin_control_events where area = 'engine' and action = 'held_cycle_closed' and target = a::text
                   and detail->>'held_reason' = 'HELD:INCOMPLETE_RECEIPT (s2086 test A)') then raise exception 'A: no event logged'; end if;
  if (select state from pipeline.mdg_cycles where id = b) <> 'held' then raise exception 'B (young) was ended'; end if;
  if (select state from pipeline.mdg_cycles where id = c) <> 'held' then raise exception 'C (admitted) was ended'; end if;
  if (select state from pipeline.mdg_cycles where id = d) <> 'held' then raise exception 'D (run open) was ended'; end if;
  if (select state from pipeline.mdg_cycles where id = e) <> 'reading' then raise exception 'E (running) changed'; end if;

  -- D closes once its run has ended
  update pipeline.university_runs set state = 'failed', ended_at = now() where id = v_run;
  v := security.mdg_held_cycle_close_v1(v_pid);
  if v->'cycles' <> jsonb_build_array(d) then raise exception 'D after its run ended: %', v; end if;

  -- the read stage's wait: held (B, C) never count; the running cycle E does
  if not exists (select 1 from pipeline.mdg_cycles x where v_pid = any (x.provider_ids) and x.state in ('reading', 'admitted')) then
    raise exception 'E should hold the university'; end if;
  update pipeline.mdg_cycles set state = 'ended', ended_at = now() where id = e;
  if exists (select 1 from pipeline.mdg_cycles x where v_pid = any (x.provider_ids) and x.state in ('reading', 'admitted')) then
    raise exception 'only held cycles are left, and they must not hold the university'; end if;

  v_def := pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
  if strpos(v_def, 'perform security.mdg_held_cycle_close_v1(r.provider_id);') = 0 or strpos(v_def, $x$y.state in ('reading', 'admitted')) then$x$) = 0
     or strpos(v_def, $x$y.state not in ('ended')) then$x$) > 0 then raise exception 'the read stage definition is not the s2086 one'; end if;
  if strpos(pg_get_functiondef('security.mdg_evaluate_tick_v1()'::regprocedure), 'mdg_held_cycle_close_v1(null)') = 0 then
    raise exception 'mdg-evaluate does not end due held cycles'; end if;

  raise exception 'CF-DBTEST-PASSED s2086: held A ended with its reason and logged; young B, admitted C and run-open D kept (D ended after its run); running E holds the read; setting % h',
    v_h;
end $t$;
