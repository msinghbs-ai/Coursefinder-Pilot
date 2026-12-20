-- CF-247 s2083 on-demand request starts asynchronously, rolled back (COORD-S1 release 72). As a signed Pipeline Operator (rank 4):
--   (1) a 10-university stored-only request is recorded and answered at once (under 8 seconds) with 10 pending starts and no run started yet;
--   (2) while a start is pending the request is not settled;
--   (3) the dispatcher's per-university start (security.ondemand_start_one_v1), one subtransaction each: 9 universities start; the tenth, whose open
--       run is a scheduled (not on-demand) run, is refused with INCOMPATIBLE_OPEN_RUN and its run is not changed; the request lists 9 runs and 1 refusal;
--       a second call for a done start changes nothing.
-- Planted and started rows are rolled back; nothing is dispatched. Ends with CF-DBTEST-PASSED.
do $t$
declare v_user uuid; v_pids uuid[]; v_busy uuid; v_run uuid; v jsonb; v_req uuid; t0 timestamptz; v_ms numeric; r record; n int; v_st jsonb;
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
  -- the tenth university gets a scheduled open run (no on-demand object)
  v_busy := v_pids[10];
  select u.id into v_run from pipeline.university_runs u where u.template_key = 'university.standard' and not u.sandbox and u.state in ('done', 'failed') order by u.started_at desc limit 1;
  update pipeline.university_runs set provider_id = v_busy, state = 'admitting', ended_at = null, lease_until = null, next_at = now() + interval '1 hour', stage_state = '{}'::jsonb where id = v_run;
  select stage_state into v_st from pipeline.university_runs where id = v_run;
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
  if n <> 9 then raise exception '(3) % started of 9: %', n, (select jsonb_agg(jsonb_build_object('p', s.provider_id, 's', s.state, 'r', s.reason)) from pipeline.ondemand_request_starts s where s.request_id = v_req); end if;
  if (select state || ':' || coalesce(reason, '') from pipeline.ondemand_request_starts s where s.request_id = v_req and s.provider_id = v_busy) not like 'refused:INCOMPATIBLE_OPEN_RUN:%' then
    raise exception '(3) the busy university was not refused'; end if;
  if (select stage_state from pipeline.university_runs where id = v_run) <> v_st then raise exception '(3) the scheduled run changed'; end if;
  if (select cardinality(run_ids) from pipeline.ondemand_requests where id = v_req) <> 9 or (select jsonb_array_length(refused) from pipeline.ondemand_requests where id = v_req) <> 1 then
    raise exception '(3) the request does not list 9 runs and 1 refusal'; end if;
  v := security.ondemand_start_one_v1(v_req, v_pids[1]);
  if v->>'skipped' is distinct from 'not pending' or (select cardinality(run_ids) from pipeline.ondemand_requests where id = v_req) <> 9 then raise exception '(3) a repeated start changed something'; end if;
  raise exception 'CF-DBTEST-PASSED s2083: 10-university request answered in % ms; 9 started, 1 refused, one per subtransaction', v_ms;
end $t$;
