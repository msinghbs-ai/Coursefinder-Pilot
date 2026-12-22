-- CF-247 s2083 on-demand request starts asynchronously, rolled back (COORD-S1 release 72). As a signed Pipeline Operator (rank 4):
--   (1) a 10-university stored-only request is recorded and answered at once (under 8 seconds) with 10 pending starts and no run started yet;
--   (2) while a start is pending the request is not settled;
--   (3) the dispatcher's per-university start (security.ondemand_start_one_v1), one subtransaction each: all 10 universities start; the tenth's
--       planted open automatic (scheduled) run is first stopped through the governed stop, bound to its new run (s2103, release 93 §2); a second
--       call for a done start changes nothing;
--   (4) a second request with the same steps: 9 universities join their open on-demand run (the same run ids); the tenth, whose open on-demand run
--       now runs other steps, is refused with INCOMPATIBLE_OPEN_RUN and its run is not changed: 9 joins and 1 refusal.
-- Planted and started rows are rolled back; nothing is dispatched. Ends with CF-DBTEST-PASSED.
do $t$
declare v_user uuid; v_pids uuid[]; v_busy uuid; v_run uuid; v jsonb; v_req uuid; t0 timestamptz; v_ms numeric; r record; n int; v_st jsonb;
        v_req2 uuid; v_runs1 uuid[]; v_new uuid;
begin
  select ur.user_id into v_user from security.user_roles ur join security.roles x on x.code = ur.role_code
   where x.status = 'active' and coalesce(x.access_rank, x.rank) = 4 and (ur.expires_at is null or ur.expires_at > now())
     and not exists (select 1 from security.user_roles u2 join security.roles r2 on r2.code = u2.role_code
                      where u2.user_id = ur.user_id and r2.status = 'active' and coalesce(r2.access_rank, r2.rank) > 4 and (u2.expires_at is null or u2.expires_at > now()))
   limit 1;
  select array_agg(p) into v_pids from (
    select c.provider_id p from catalogue.courses c
     where c.lifecycle_status = 'active'
       and not exists (select 1 from pipeline.university_runs u where u.provider_id = c.provider_id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
     group by 1 order by count(*) desc limit 10) x;
  if v_user is null or cardinality(v_pids) <> 10 then raise exception 'fixture: operator % universities %', v_user, cardinality(v_pids); end if;
  -- the tenth university gets a planted open automatic run (scheduled, no on-demand object), admitting an hour ago
  v_busy := v_pids[10];
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, template_key, stage_state, next_at)
  values (v_busy, 'scheduled', 's2083 test open automatic run', 's2083-test', 'admitting', now() - interval '1 hour', 'university.standard', '{}'::jsonb, now() + interval '1 hour')
  returning id into v_run;
  -- (1)
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  t0 := clock_timestamp();
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', to_jsonb(v_pids)), array['read', 'admit', 'validate', 'publish'], 'run');
  v_ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  perform set_config('request.jwt.claims', '', true);
  v_req := (v->>'request')::uuid;
  if v_req is null or jsonb_array_length(v->'starting') <> 10 or jsonb_array_length(v->'runs') <> 0 then raise exception '(1) answer %', left(v::text, 400); end if;
  if v_ms > 8000 then raise exception '(1) the request took % ms', v_ms; end if;
  if (select count(*) from pipeline.ondemand_request_starts s where s.request_id = v_req and s.state = 'pending') <> 10 then raise exception '(1) pending starts'; end if;
  if (select cardinality(run_ids) from pipeline.ondemand_requests where id = v_req) <> 0 then raise exception '(1) a run started inside the request'; end if;
  -- (2)
  perform security.ondemand_settle_v1(v_req);
  if (select state from pipeline.ondemand_requests where id = v_req) <> 'running' then raise exception '(2) settled with starts pending'; end if;
  -- (3) the dispatcher's start, one subtransaction each
  for r in select s.provider_id from pipeline.ondemand_request_starts s where s.request_id = v_req and s.state = 'pending' order by s.queued_at, s.provider_id loop
    begin
      perform security.ondemand_start_one_v1(v_req, r.provider_id);
    exception when others then raise exception '(3) a start raised instead of recording: %', sqlerrm;
    end;
  end loop;
  select count(*) into n from pipeline.ondemand_request_starts s where s.request_id = v_req and s.state = 'started' and s.run_id is not null;
  if n <> 10 then raise exception '(3) % started of 10: %', n, (select jsonb_agg(jsonb_build_object('p', s.provider_id, 's', s.state, 'r', s.reason)) from pipeline.ondemand_request_starts s where s.request_id = v_req); end if;
  select s.run_id into v_new from pipeline.ondemand_request_starts s where s.request_id = v_req and s.provider_id = v_busy;
  if (select state || ':' || coalesce(report->>'stop', '') || ':' || coalesce(report->>'stopped_by_run', '') from pipeline.university_runs where id = v_run)
     is distinct from 'failed:SUPERSEDED by run ' || v_new || ':' || v_new then raise exception '(3) the automatic run was not stopped through the governed stop'; end if;
  if (select count(*) from pipeline.admin_control_events c where c.area = 'engine' and c.action = 'run_stopped' and c.target = v_run::text and c.detail->>'stopped_by_run' = v_new::text) <> 1 then
    raise exception '(3) no stop receipt bound to the new run'; end if;
  if (select cardinality(run_ids) from pipeline.ondemand_requests where id = v_req) <> 10 or (select jsonb_array_length(refused) from pipeline.ondemand_requests where id = v_req) <> 0 then
    raise exception '(3) the request does not list 10 runs and no refusal'; end if;
  v := security.ondemand_start_one_v1(v_req, v_pids[1]);
  if v->>'skipped' is distinct from 'not pending' or (select cardinality(run_ids) from pipeline.ondemand_requests where id = v_req) <> 10 then raise exception '(3) a repeated start changed something'; end if;
  -- (4) the same steps join the same runs; the tenth's open on-demand run now runs other steps and is refused unchanged
  select run_ids into v_runs1 from pipeline.ondemand_requests where id = v_req;
  update pipeline.university_runs u set stage_state = jsonb_set(u.stage_state, '{ondemand,steps}', jsonb_build_array('s2083-other-step')) where u.id = v_new;
  select stage_state into v_st from pipeline.university_runs where id = v_new;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', to_jsonb(v_pids)), array['read', 'admit', 'validate', 'publish'], 'run');
  perform set_config('request.jwt.claims', '', true);
  v_req2 := (v->>'request')::uuid;
  for r in select s.provider_id from pipeline.ondemand_request_starts s where s.request_id = v_req2 and s.state = 'pending' order by s.queued_at, s.provider_id loop
    perform security.ondemand_start_one_v1(v_req2, r.provider_id);
  end loop;
  if (select count(*) from pipeline.ondemand_request_starts s where s.request_id = v_req2 and s.state = 'joined' and s.run_id = any (v_runs1)) <> 9
     or (select count(*) from pipeline.ondemand_request_starts s where s.request_id = v_req2 and s.state = 'started') <> 0 then
    raise exception '(4) the same steps did not join the same 9 runs: %', (select jsonb_agg(jsonb_build_object('p', s.provider_id, 's', s.state, 'r', s.reason)) from pipeline.ondemand_request_starts s where s.request_id = v_req2); end if;
  if (select state || ':' || coalesce(reason, '') from pipeline.ondemand_request_starts s where s.request_id = v_req2 and s.provider_id = v_busy) not like 'refused:INCOMPATIBLE_OPEN_RUN:%' then
    raise exception '(4) the busy university was not refused'; end if;
  if (select stage_state from pipeline.university_runs where id = v_new) <> v_st then raise exception '(4) the refused on-demand run changed'; end if;
  if (select cardinality(joined_run_ids) from pipeline.ondemand_requests where id = v_req2) <> 9 or (select jsonb_array_length(refused) from pipeline.ondemand_requests where id = v_req2) <> 1 then
    raise exception '(4) the request does not list 9 joins and 1 refusal'; end if;
  raise exception 'CF-DBTEST-PASSED s2083: 10-university request answered in % ms; 10 started after a verified stop; then 9 joined, 1 refused, one per subtransaction', v_ms;
end $t$;
