-- CF-247 s2078 UI-OnDemandRunNow per-field result, rolled back. Plants a controller cycle (an intakes job with every item missing and a fees job with
-- one ok result, the intakes counts and a fenced hold in the report, fees skipped as a module the university does not have) on an ended workflow
-- run, and a request with the container route; then checks:
--   (1) security.ondemand_run_fields_v1 gives per field admitted, unchanged, failed, held_by_reason and receipts, and the held route fields their hold;
--   (2) security.ondemand_settle_v1 settles the request with result.universities[].fields in that shape;
--   (3) public.admin_ondemand_requests_v1, as a signed Pipeline Operator (rank 4), returns by_university with the same fields.
-- Planted rows only; no university is read or admitted. Ends with CF-DBTEST-PASSED.
do $t$
declare v_user uuid; v_run uuid; v_pid uuid; v_au uuid; v_miss uuid; v_ok uuid; v_cycle uuid; v_req uuid; v_courses int; v jsonb; f jsonb; v_route jsonb;
begin
  v_route := jsonb_build_object(
    'container', jsonb_build_array(jsonb_build_object('field', 'fees'), jsonb_build_object('field', 'intakes')),
    'held', jsonb_build_array(jsonb_build_object('field', 'links', 'hold', 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE', 'c1_order', 1)));
  select c.id into v_au from ref.countries c where c.iso_alpha2 = 'AU';
  select u.id, u.provider_id into v_run, v_pid from pipeline.university_runs u
   where u.template_key is not null and not u.sandbox and u.state in ('done', 'failed') and u.provider_id is not null order by u.started_at desc limit 1;
  if v_run is null then raise exception 'fixture: no ended workflow run to borrow'; end if;
  select count(*) into v_courses from catalogue.courses c where c.provider_id = v_pid and c.lifecycle_status = 'active';
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, items_failed, items_missing, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 2, 2, 2, 2, 'failed', 'fixture', 's2078 fixture') returning id into v_miss;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  select v_miss, gen_random_uuid(), 'fields_v1', 'none', 'new', 'failed', 'missing' from generate_series(1, 2);
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 1, 1, 'done', 'fixture', 's2078 fixture') returning id into v_ok;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  values (v_ok, gen_random_uuid(), 'fields_v1', 'fields-v1#000000000000#0000000000000000', 'new', 'ok', 'result');
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, job_domains, report, requested_by, reason)
  values (v_au, array[v_pid], 'fields-v1@000000000000', 'ended', jsonb_build_array(v_miss::text, v_ok::text),
          jsonb_build_object(v_miss::text, 'intakes', v_ok::text, 'fees'),
          jsonb_build_object('modules', jsonb_build_object(v_pid::text, jsonb_build_object('skipped', jsonb_build_object('fees', 'NOT_ACTIVE'))),
                             'intakes', jsonb_build_array(jsonb_build_object('job', v_miss, 'held', 1, 'counts', jsonb_build_object('admitted', 2, 'unchanged', 3, 'layer4', 1)))),
          'fixture', 's2078 fixture')
  returning id into v_cycle;
  update pipeline.university_runs set stage_state = jsonb_build_object('cycle', v_cycle) where id = v_run;
  -- (1) the helper
  v := security.ondemand_run_fields_v1(v_run, v_route);
  f := v->'fees';
  if (f->'held_by_reason'->>'NOT_ACTIVE')::int is distinct from v_courses or (f->>'admitted')::int <> 0 then raise exception '(1) fees %', f; end if;
  f := v->'intakes';
  if (f->>'admitted')::int <> 2 or (f->>'unchanged')::int <> 3 or (f->>'failed')::int <> 2 then raise exception '(1) intakes counts %', f; end if;
  if (f->'held_by_reason'->>'layer4')::int <> 1 or (f->'held_by_reason'->>'HELD:FENCED')::int <> 1 then raise exception '(1) intakes reasons %', f->'held_by_reason'; end if;
  if jsonb_array_length(f->'receipts') <> 1 or f->'receipts'->0->>'receipt_id' <> v_miss::text then raise exception '(1) intakes receipts %', f->'receipts'; end if;
  f := v->'links';
  if (f->'held_by_reason'->>'HELD:FIELD_NOT_ON_CONTAINER_ROUTE')::int is distinct from v_courses or f->>'state' <> 'settled' then raise exception '(1) links %', f; end if;
  -- (2) settle a planted request on that run
  insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, run_ids, accepted_at, state)
  values ('{}'::jsonb, array[v_pid], array['read', 'admit'], jsonb_build_object('route', v_route, 'stored_only', true), array[v_run], now(), 'running')
  returning id into v_req;
  perform security.ondemand_settle_v1(v_req);
  select r.result into v from pipeline.ondemand_requests r where r.id = v_req and r.state = 'closed';
  if v is null then raise exception '(2) the request did not settle'; end if;
  if jsonb_array_length(v->'universities') <> 1 or v->'universities'->0->>'provider_id' <> v_pid::text
     or (v #>> '{universities,0,fields,intakes,admitted}')::int <> 2 or not (v #> '{universities,0,fields}' ? 'links') then
    raise exception '(2) result.universities %', left((v->'universities')::text, 400); end if;
  -- (3) the operator's read
  select ur.user_id into v_user from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) = 4 and (ur.expires_at is null or ur.expires_at > now()) limit 1;
  if v_user is null then raise exception 'fixture: no Pipeline Operator (rank 4)'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  v := public.admin_ondemand_requests_v1(v_req);
  if (v #>> '{requests,0,by_university,0,fields,intakes,failed}')::int <> 2
     or (v #>> '{requests,0,by_university,0,fields,fees,held_by_reason,NOT_ACTIVE}')::int is distinct from v_courses then
    raise exception '(3) by_university %', left((v #> '{requests,0,by_university}')::text, 400); end if;
  raise exception 'CF-DBTEST-PASSED s2078: per-field result in the helper, the settled result and the operator read';
end $t$;
