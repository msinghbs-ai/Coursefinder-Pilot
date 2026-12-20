-- CF-247 s2076 UI-OnDemandRunNow, rolled back: as a signed Pipeline Operator (rank 4), a stored-pages-only request previews as runnable and runs:
-- the request is recorded with its route, the on-demand window opens no Firecrawl or OpenRouter toolset, and one university run starts with exactly the
-- chosen steps; a request with the fetch step previews as not runnable and is refused to run; the route names fees and intakes on the container and
-- holds links, deadlines and fee schedules with a typed reason. The university is the one with the most active courses and no open run (chosen live).
-- Ends with CF-DBTEST-PASSED.
do $t$
declare v_user uuid; v_pid uuid; v jsonb; v_req uuid; v_run uuid; v_tools text[]; n int;
begin
  select ur.user_id into v_user from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) = 4 and (ur.expires_at is null or ur.expires_at > now())
     and not exists (select 1 from security.user_roles u2 join security.roles r2 on r2.code = u2.role_code
                      where u2.user_id = ur.user_id and r2.status = 'active' and coalesce(r2.access_rank, r2.rank) > 4 and (u2.expires_at is null or u2.expires_at > now()))
   limit 1;
  if v_user is null then raise exception 'fixture: no Pipeline Operator (rank 4)'; end if;
  select c.provider_id into v_pid from catalogue.courses c
   where c.lifecycle_status = 'active'
     and not exists (select 1 from pipeline.university_runs u where u.provider_id = c.provider_id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
   group by 1 order by count(*) desc limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  -- (1) stored-only preview: runnable at rank 4, with the route
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(v_pid)), array['read', 'admit', 'validate', 'publish'], 'preview');
  if (v->>'can_run')::boolean is distinct from true then raise exception '(1) a stored-only preview is not runnable at rank 4: %', left(v::text, 300); end if;
  if (v->>'stored_only')::boolean is distinct from true then raise exception '(1) not marked stored-only'; end if;
  if jsonb_path_query_array(v, '$.route.container[*].field') <> '["fees", "intakes"]'::jsonb then raise exception '(1) container fields %', v->'route'->'container'; end if;
  if jsonb_path_query_array(v, '$.route.held[*].field') <> '["links", "deadlines", "fee_schedules"]'::jsonb
     or exists (select 1 from jsonb_array_elements(v->'route'->'held') h where h->>'hold' <> 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE') then
    raise exception '(1) held fields %', v->'route'->'held'; end if;
  -- (2) a fetch step: not runnable at rank 4, and refused
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(v_pid)), array['fetch', 'read', 'admit'], 'preview');
  if (v->>'can_run')::boolean is distinct from false then raise exception '(2) a fetch preview is runnable at rank 4'; end if;
  begin
    perform public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(v_pid)), array['fetch', 'read', 'admit'], 'run');
    raise exception '(2) a fetch run was accepted at rank 4';
  exception when sqlstate '42501' then null; end;
  -- (3) the stored-only run: recorded, no toolset opened, one run with exactly the chosen steps
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(v_pid)), array['read', 'admit', 'validate', 'publish'], 'run');
  execute 'reset role';
  v_req := (v->>'request')::uuid;
  if v_req is null or jsonb_array_length(v->'runs') <> 1 or jsonb_array_length(v->'refused') <> 0 then raise exception '(3) run answer %', left(v::text, 400); end if;
  v_run := (v->'runs'->>0)::uuid;
  if (select r.requested_by from pipeline.ondemand_requests r where r.id = v_req) is distinct from v_user then raise exception '(3) actor not recorded'; end if;
  if (select r.preview->'route' from pipeline.ondemand_requests r where r.id = v_req) is null then raise exception '(3) route not recorded'; end if;
  select o.toolsets into v_tools from pipeline.on_demand_requests o where o.id = (v->'window'->>'id')::uuid;
  if v_tools is null or cardinality(v_tools) <> 0 then raise exception '(3) the window opened toolsets %', v_tools; end if;
  if (select u.stage_state #> '{ondemand,steps}' from pipeline.university_runs u where u.id = v_run) <> '["read", "admit", "validate", "publish", "report"]'::jsonb then
    raise exception '(3) run steps %', (select u.stage_state #> '{ondemand,steps}' from pipeline.university_runs u where u.id = v_run); end if;
  select count(*) into n from pipeline.admin_control_events e where e.area = 'on_demand' and e.action = 'run' and e.detail->>'request' = v_req::text;
  if n <> 1 then raise exception '(3) % control events', n; end if;
  -- (4) the request list shows the route
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  v := public.admin_ondemand_requests_v1(v_req);
  execute 'reset role';
  if v->'requests'->0->'route' is null or (v->'requests'->0->>'stored_only')::boolean is distinct from true then raise exception '(4) list %', left(v::text, 300); end if;
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception '(5) validator md5 changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2076: rank 4 stored-only preview and run, no toolset, route recorded; fetch refused at rank 4';
end $t$;
