-- CF-247 s2163 stale planned run and Admit now (S3-Build QA HOLD #2480 22 Dec 04:20:52, first item; COORD-S1 release 122 §7), rolled back.
-- The university is picked at run time (no fixed id): an active university of 20 to 250 active courses with an active module, a completed
-- controller cycle and no open run. Everything is planted here and rolled back.
--   (1) preview: an overdue planned scheduled run (started 14 hours ago, its next step 13 hours overdue, no on-demand state) is named
--       'stops the open run and starts a run' with the governed stop, never 'joins the open run'; totals joins 0, stops 1. Controls on two other
--       universities: an open on-demand run with the same steps is 'joins the open run'; with other steps 'refused: ...'; an ended planned run
--       only (history) is 'starts a run' with no open run.
--   (2) Admit now (fees) by a signed Pipeline Operator: the admit-now target, within its own tick budget, queues the unit's fresh read.
--   (3) the workflow dispatcher (security.workflow_dispatch_tick_v1, the controller as the scheduler runs it, with its tick budget set to 15 s
--       inside this test) starts the read: the overdue planned run is ended (failed, ended_at, stop 'SUPERSEDED by run <new run>', stopped state
--       planned), one run_stopped receipt binds it to the new run, the request's start is 'started' (not 'joined'), the new run is an open
--       on-demand run, and no other open run of the university remains; the tick returns inside the test's 95 s limit.
--   (4) the container reads outside this transaction, so (as admit_now.sql) the university's latest completed controller cycle is bound to the new
--       run as its read and the request is closed; the admit-now target then takes the read and its governed admission (phase read, fees counts
--       in the Admit now shape) and the Admit now request settles done.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_pid uuid; v_p2 uuid; v_p3 uuid; v_op uuid; v_ev bigint; v_stale uuid; v_od uuid; v_end uuid; v jsonb; pv jsonb; x jsonb; s jsonb;
        v_steps text[] := security.ondemand_steps_v1(array['read', 'admit', 'validate', 'publish']); v_other text[];
        v_req uuid; v_unit pipeline.admit_now_units; q pipeline.ondemand_requests; v_new uuid; v_cyc uuid; v_ticks int := 0; v_t0 timestamptz; v_secs numeric;
        v_budget numeric; v_dsecs numeric; st pipeline.ondemand_request_starts; r pipeline.university_runs;
begin
  select coalesce(max(id), 0) into v_ev from pipeline.admin_control_events;
  -- the university: active module, a completed controller cycle, 20 to 250 active courses, no open run (fewest courses first, so the tick is short)
  select pr.id into v_pid from catalogue.providers pr
   where pr.lifecycle_status = 'active' and coalesce(pr.website, '') <> ''
     and exists (select 1 from pipeline.mapping_module_state m where m.provider_id = pr.id and m.module = 'fees' and m.active_version is not null)
     and exists (select 1 from pipeline.mdg_cycles y where pr.id = any (y.provider_ids) and y.state = 'ended')
     and not exists (select 1 from pipeline.university_runs u where u.provider_id = pr.id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
     and (select count(*) from catalogue.courses c where c.provider_id = pr.id and c.lifecycle_status = 'active') between 20 and 250
   order by (select count(*) from catalogue.courses c where c.provider_id = pr.id and c.lifecycle_status = 'active'), pr.id limit 1;
  if v_pid is null then raise exception 'test setup: no university with an active fees module, a completed cycle and no open run'; end if;
  select array_agg(x.id order by x.id) into v_other from (
    select pr.id from catalogue.providers pr
     where pr.lifecycle_status = 'active' and pr.id <> v_pid
       and not exists (select 1 from pipeline.university_runs u where u.provider_id = pr.id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
     order by pr.id limit 2) x;
  v_p2 := v_other[1]; v_p3 := v_other[2];
  if v_p3 is null then raise exception 'test setup: no two other universities with no open run'; end if;
  select ur.user_id into v_op from security.user_roles ur join security.roles ro on ro.code = ur.role_code
   where ro.status = 'active' and coalesce(ro.access_rank, ro.rank) = 4 and (ur.expires_at is null or ur.expires_at > now()) order by ur.user_id limit 1;
  if v_op is null then raise exception 'test setup: no Pipeline Operator (rank 4)'; end if;

  -- (1) the overdue planned run (as UNSW's UniScout refresh run of 21 Dec 12:55: planned, no stage, no on-demand state)
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, next_at, template_key, stage_state)
  values (v_pid, 'scheduled', 's2163 test overdue planned run', 's2163-test', 'planned', now() - interval '14 hours', now() - interval '13 hours',
          'university.standard', '{}'::jsonb)
  returning id into v_stale;
  -- controls: an open on-demand run of the same steps (p2), and an ended planned run only (p3, history)
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, next_at, template_key, stage_state)
  values (v_p2, 'on_demand', 's2163 test open on-demand run', 's2163-test', 'reading', now() - interval '10 minutes', now() + interval '1 hour',
          'university.standard', jsonb_build_object('ondemand', jsonb_build_object('request', gen_random_uuid(), 'override', true,
                                                                               'steps', to_jsonb(array_remove(v_steps, 'currency_validator')))))
  returning id into v_od;
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, ended_at, template_key, stage_state)
  values (v_p3, 'scheduled', 's2163 test ended planned run', 's2163-test', 'planned', now() - interval '3 days', now() - interval '2 days', 'university.standard', '{}'::jsonb)
  returning id into v_end;

  pv := security.ondemand_preview_v1(array[v_pid, v_p2, v_p3], v_steps);
  select e into x from jsonb_array_elements(pv->'universities') e where e->>'provider_id' = v_pid::text;
  if x->>'action' is distinct from 'stops the open run and starts a run' or x#>>'{open_run,run_id}' is distinct from v_stale::text
     or x#>>'{open_run,stop}' is distinct from 'governed stop (SUPERSEDED)' or (x#>>'{open_run,on_demand}')::boolean then
    raise exception '(1) the overdue planned run is not named for the governed stop: % %', x->>'action', x->'open_run'; end if;
  select e into x from jsonb_array_elements(pv->'universities') e where e->>'provider_id' = v_p2::text;
  if x->>'action' is distinct from 'joins the open run' or x#>>'{open_run,run_id}' is distinct from v_od::text then
    raise exception '(1) the open on-demand run of the same steps is not joined: % %', x->>'action', x->'open_run'; end if;
  select e into x from jsonb_array_elements(pv->'universities') e where e->>'provider_id' = v_p3::text;
  if x->>'action' is distinct from 'starts a run' or (x->'open_run' is not null and x->'open_run' <> 'null'::jsonb) then
    raise exception '(1) an ended run is read as open: % %', x->>'action', x->'open_run'; end if;
  if (pv#>>'{totals,joins}')::int <> 1 or (pv#>>'{totals,stops}')::int <> 1 or (pv#>>'{totals,refused}')::int <> 0 then
    raise exception '(1) totals: %', pv->'totals'; end if;
  x := security.ondemand_preview_v1(array[v_p2], security.ondemand_steps_v1(array['read', 'admit']))->'universities'->0;
  if x->>'action' is distinct from 'refused: the open on-demand run runs other steps' then
    raise exception '(1) an open on-demand run of other steps is not named refused: %', x->>'action'; end if;
  -- the controls are not part of the Admit now run
  update pipeline.university_runs set state = 'done', ended_at = now() where id = v_od;

  -- (2) Admit now (fees) as the button calls it, then the admit-now target as the scheduler runs it (no signed user), each tick in its budget
  update pipeline.platform_toolset_settings set value = to_jsonb(15) where toolset_key = 'pipeline' and key = 'admit_now.tick_seconds';
  update pipeline.platform_toolset_settings set value = to_jsonb(15) where toolset_key = 'pipeline' and key = 'workflow.dispatch_tick_seconds_max';
  v_budget := security.pipeline_num_v1('admit_now.tick_seconds', 40);
  perform set_config('request.jwt.claims', json_build_object('sub', v_op, 'role', 'authenticated')::text, true);
  v := public.admin_basic_admit_now_v1(jsonb_build_object('universities', jsonb_build_array(v_pid), 'fields', jsonb_build_array('fees')));
  v_req := (v->>'request_id')::uuid;
  if v_req is null or v->>'state' <> 'running' then raise exception '(2) Admit now was not queued: %', v; end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claim.role', '', true);
  while v_ticks < 10 loop
    v_t0 := clock_timestamp();
    perform security.admit_now_tick_v1(); v_ticks := v_ticks + 1;
    v_secs := extract(epoch from clock_timestamp() - v_t0);
    if v_secs > v_budget + 15 then raise exception '(2) an admit-now tick ran % s past its % s budget', round(v_secs, 1), v_budget; end if;
    select u2.* into v_unit from pipeline.admit_now_units u2 join pipeline.admit_now_request_units ru on ru.unit_id = u2.id where ru.request_id = v_req;
    exit when (v_unit.phase = 'read' and v_unit.detail ? 'read_request') or v_unit.state <> 'running';
  end loop;
  if v_unit.phase is distinct from 'read' or not (v_unit.detail ? 'read_request') then
    raise exception '(2) the fresh read was not queued: % % %', v_unit.state, v_unit.phase, v_unit.detail; end if;
  select * into q from pipeline.ondemand_requests rq where rq.id = (v_unit.detail->>'read_request')::uuid;
  if (q.preview->'universities'->0->>'action') is distinct from 'stops the open run and starts a run' then
    raise exception '(2) the request''s stored preview says %', q.preview->'universities'->0->>'action'; end if;

  -- (3) the controller: the workflow dispatcher's tick starts the read (pending starts first) and stops the overdue run
  v_t0 := clock_timestamp();
  v := security.workflow_dispatch_tick_v1();
  v_dsecs := extract(epoch from clock_timestamp() - v_t0);
  if v->>'ok' is distinct from 'true' then raise exception '(3) the dispatcher tick did not run: %', left(v::text, 400); end if;
  select * into st from pipeline.ondemand_request_starts s where s.request_id = q.id and s.provider_id = v_pid;
  if st.state is distinct from 'started' or st.run_id is null then raise exception '(3) the start is % (%): %', st.state, st.reason, left(v::text, 400); end if;
  v_new := st.run_id;
  select * into r from pipeline.university_runs u where u.id = v_stale;
  if r.state <> 'failed' or r.ended_at is null or r.next_at is not null or r.report->>'stop' is distinct from 'SUPERSEDED by run ' || v_new
     or r.report->>'stopped_state' is distinct from 'planned' or r.report->>'stopped_by_run' is distinct from v_new::text then
    raise exception '(3) the overdue planned run was not ended with its reason: % % %', r.state, r.ended_at, r.report; end if;
  if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.action = 'run_stopped' and e.target = v_stale::text
        and e.detail->>'stopped_by_run' = v_new::text and e.detail->>'stopped_state' = 'planned') <> 1 then
    raise exception '(3) no single run_stopped receipt binds the overdue run to the new run'; end if;
  select * into q from pipeline.ondemand_requests rq where rq.id = q.id;
  if v_stale = any (coalesce(q.joined_run_ids, '{}')) or not (v_new = any (coalesce(q.run_ids, '{}'))) then
    raise exception '(3) the request joined the overdue run or did not start its own: % %', q.run_ids, q.joined_run_ids; end if;
  select * into r from pipeline.university_runs u where u.id = v_new;
  if r.trigger <> 'on_demand' or r.ended_at is not null or jsonb_typeof(r.stage_state->'ondemand') <> 'object' then
    raise exception '(3) the new run is not an open on-demand run: % % %', r.trigger, r.ended_at, r.stage_state; end if;
  if exists (select 1 from pipeline.university_runs u where u.provider_id = v_pid and not u.sandbox and u.ended_at is null
               and u.state not in ('done', 'failed', 'refused') and u.id <> v_new) then
    raise exception '(3) another open run of the university remains'; end if;

  -- (4) the read, bound as admit_now.sql binds it, then the admit-now target takes it and the request settles
  select y.id into v_cyc from pipeline.mdg_cycles y where v_pid = any (y.provider_ids) and y.state = 'ended' order by y.started_at desc limit 1;
  update pipeline.university_runs u set stage_state = coalesce(u.stage_state, '{}'::jsonb) || jsonb_build_object('cycle', v_cyc), state = 'done' where u.id = v_new;
  update pipeline.ondemand_requests rq set state = 'closed', closed_at = now() where rq.id = q.id;
  update pipeline.admit_now_units set next_check_at = null where id = v_unit.id;
  v_ticks := 0;
  while (select q2.state from pipeline.admit_now_requests q2 where q2.id = v_req) = 'running' and v_ticks < 10 loop
    v_t0 := clock_timestamp();
    perform security.admit_now_tick_v1(); v_ticks := v_ticks + 1;
    v_secs := extract(epoch from clock_timestamp() - v_t0);
    if v_secs > v_budget + 15 then raise exception '(4) an admit-now tick ran % s past its % s budget', round(v_secs, 1), v_budget; end if;
  end loop;
  select * into v_unit from pipeline.admit_now_units where id = v_unit.id;
  s := public.admit_now_status_v1(v_req);
  if s->>'state' <> 'done' or v_unit.state <> 'done' or not (v_unit.counts ? 'fees')
     or not ((v_unit.counts->'fees') ?& array['read', 'filled', 'replaced', 'held', 'unchanged'])
     or v_unit.detail->>'read_run' is distinct from v_new::text then
    raise exception '(4) the unit did not reach its admission and settle: request % unit % % counts % detail %', s->>'state', v_unit.state, v_unit.phase,
      v_unit.counts, v_unit.detail; end if;

  raise exception 'CF-DBTEST-PASSED s2163: overdue planned run % stopped by % (dispatcher tick % s); preview stops 1 joins 1; Admit now % settled %, fees %',
    v_stale, v_new, round(v_dsecs, 1), v_req, s->>'state', v_unit.counts->'fees';
end $t$;
