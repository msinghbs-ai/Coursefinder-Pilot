-- Guards: CF-247 s2342 FeeList-ChangedCopyHeld (COORD-S1 release 582 section 3). Run after its own migration (and s2335's), then rolled back. Lists, copies and works are picked at run time.
-- The worker is not called: its answers are synthetic rows of net._http_response, and the requests the functions make leave the database only after a commit, which never comes.
--   (A) every live pointer: its own copy answers as security.untether_read_route_v1 says; another copy answers COPY_CHANGED with the copy the switch stands on, also with another registration,
--       other rules, and no confirmed reader build; a question without a copy is never "changed"; a list with no pointer, or one switched back, is read by today's parser as before;
--   (B) the changed list arrives at the engine's own fee step: the newest stored copy is asked for, its answer is held as FEE_SCHEDULE_COPY_CHANGED, and no fee of the university moves;
--   (C) the changed-page refresh holds the same answer by the same name with both copies; another failure keeps its own words.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_say text[] := '{}'; p record; r jsonb; n int := 0; v_other text := repeat('7', 64); v_none text; w pipeline.brain_fee_schedule_work; reg pipeline.fee_schedule_registrations; ev pipeline.evidence_artifacts;
  v_new uuid; v_sha text; v_fees text; v_req bigint; v_body jsonb; run pipeline.monitor_refresh_runs; v_owner uuid; v_build text := security.reader_build_intended_v1()->>'build'; v_ev bigint;
begin
  -- (A)
  for p in select x.* from pipeline.untether_read_pointers x where x.route = 'core' and x.operation = 'fee_schedule_block' loop
    n := n + 1;
    r := public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, p.copy_digest, p.registration, p.rule_set_version);
    if r->>'route' is distinct from security.untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, p.copy_digest, p.registration, p.rule_set_version, v_build) or r ? 'copy_changed' then raise exception '(A) own copy: % %', p.subject_key, r; end if;
    r := public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, upper(p.copy_digest), repeat('1', 64), null);
    if r->>'why' <> 'PROOF_CHANGED' or r ? 'copy_changed' then raise exception '(A) own copy, another registration: % %', p.subject_key, r; end if;
    for v_none in select unnest(array[p.registration, repeat('1', 64), null]) loop
      r := public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, v_other, v_none, p.rule_set_version);
      if r->'copy_changed' is distinct from 'true'::jsonb or r->>'why' <> 'COPY_CHANGED' or r->>'route' <> 'old' or r->>'switched_copy' <> p.copy_digest then raise exception '(A) another copy: % %', p.subject_key, r; end if;
    end loop;
    r := public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, null, null, null);
    if r->>'candidate' <> 'true' or r ? 'copy_changed' then raise exception '(A) no copy asked: % %', p.subject_key, r; end if;
  end loop;
  if n < 1 then raise exception 's2342 setup: no switched fee list'; end if;
  begin
    update pipeline.platform_toolset_settings set value = to_jsonb('another'::text) where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
    select x.* into p from pipeline.untether_read_pointers x where x.route = 'core' and x.operation = 'fee_schedule_block' order by x.subject_key limit 1;
    if public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, p.copy_digest, p.registration, p.rule_set_version)->>'why' <> 'NO_CONFIRMED_READER_BUILD' then raise exception '(A) no confirmed build, own copy'; end if;
    if public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, v_other, p.registration, p.rule_set_version)->>'why' <> 'COPY_CHANGED' then raise exception '(A) no confirmed build, another copy'; end if;
    update pipeline.untether_read_pointers set route = 'old', copy_digest = null, registration = null, rule_set_version = null, reader_build = null where operation = p.operation and subject_kind = p.subject_kind and subject_key = p.subject_key;
    if public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, v_other, p.registration, p.rule_set_version)->>'why' <> 'NO_CORE_POINTER' then raise exception '(A) switched back'; end if;
    raise exception 's2342 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if public.svc_untether_read_route_v1('fee_schedule_block', 'fee_schedule_registration', 'a list nobody switched', v_other, null, null)->>'why' <> 'NO_CORE_POINTER' then raise exception '(A) a list with no pointer'; end if;
  v_say := v_say || format('(A) %s switched lists: own copy as before, another copy held by name, also with no confirmed build; not switched or switched back: as before', n);

  -- (B)
  for p in select k.gap_id, g.provider_id, k.schedule_key, x.copy_digest from pipeline.brain_fee_schedule_work k join pipeline.gap_register g on g.id = k.gap_id and g.state = 'open' and g.scope_kind = 'university'
             join pipeline.untether_read_pointers x on x.route = 'core' and x.operation = 'fee_schedule_block' and x.subject_key = k.schedule_key
            where k.admission is null and g.evidence->>'sha256' is null order by k.gap_id loop
    select * into strict reg from pipeline.fee_schedule_registrations f where f.schedule_key = p.schedule_key;
    select e.* into ev from pipeline.evidence_artifacts e where e.source_url = reg.url and e.content_hash = p.copy_digest and e.storage_path is not null and security.evidence_object_readback_v1(e.id) is null order by e.captured_at desc limit 1;
    continue when ev.id is null or coalesce(reg.authorised_scope_required, false);
    v_sha := encode(sha256(convert_to('s2342 ' || gen_random_uuid(), 'UTF8')), 'hex');
    insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
    values (gen_random_uuid(), ev.entity_id, ev.source_id, ev.evidence_type, ev.source_url, ev.storage_path, v_sha, ev.mime_type, now() + interval '1 second', coalesce(ev.metadata, '{}'::jsonb)) returning id into v_new;
    update pipeline.brain_fee_schedule_work set evidence_id = null, sha256 = null, year_context = null, preview = null, registration = null, request_action = null, request_id = null, lost_retry_of = null where gap_id = p.gap_id;
    r := security.brain_fee_schedule_step_v1(p.gap_id, 'year_context_read');
    exit when r->>'reason' = 'RETAINED_SCHEDULE_REQUESTED';
    v_new := null;
  end loop;
  if v_new is null then raise exception '(B) setup: no open fee work of a switched list reached its request (%)', r; end if;
  select md5(coalesce(jsonb_agg(to_jsonb(f) order by f.id)::text, '')) into v_fees from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = p.provider_id;
  select max(id) into v_ev from pipeline.admin_control_events;
  v_req := (r->>'request_id')::bigint;
  select e.body into v_body from pipeline.edge_invocations e where e.request_id = v_req and e.function_name = 'fee-schedule-etl';
  if v_body->>'expected_sha256' is distinct from v_sha or v_body->>'schedule' is distinct from p.schedule_key then raise exception '(B) the changed copy was not asked for: %', v_body; end if;
  r := public.svc_untether_read_route_v1('fee_schedule_block', 'fee_schedule_registration', p.schedule_key, v_body->>'expected_sha256', null, null);
  if r->'copy_changed' is distinct from 'true'::jsonb then raise exception '(B) the changed copy is not named: %', r; end if;
  insert into net._http_response (id, status_code, content) values (v_req, 409, jsonb_build_object('ok', false, 'mode', 'dry_run', 'reason', 'FEE_SCHEDULE_COPY_CHANGED', 'held', true, 'schedule', p.schedule_key,
    'sha256', v_sha, 'switched_copy', r->>'switched_copy')::text);
  r := security.brain_fee_schedule_step_v1(p.gap_id, 'year_context_read');
  if r->>'status' <> 'failed' or r->>'reason' <> 'FEE_SCHEDULE_COPY_CHANGED' then raise exception '(B) not held by name: %', r; end if;
  if exists (select 1 from pipeline.brain_fee_schedule_work k where k.gap_id = p.gap_id and (k.preview is not null or k.registration is not null or k.admission is not null)) then raise exception '(B) the work kept a reading'; end if;
  if v_fees is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(f) order by f.id)::text, '')) from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = p.provider_id) then raise exception '(B) a fee moved'; end if;
  v_say := v_say || format('(B) %s: the changed copy is asked for and held by name, every fee of the university as it was, %s courses named', p.schedule_key, coalesce(r->>'course_holds', '0'));

  -- (C)
  select pr.id into strict v_owner from catalogue.providers pr where security.zoho_v2_provider_cricos_v1(pr.id) = reg.provider_cricos order by pr.id limit 1;
  select * into strict run from pipeline.monitor_refresh_runs order by run_id limit 1;
  update pipeline.monitor_refresh_runs set registration = reg.schedule_key, url = reg.url, fee_year = reg.fee_year, fee_mode = 'dry_run', fee_request = v_req, fresh_evidence = v_new, preview_sha = null, read_result = null, admission = null where run_id = run.run_id;
  select * into strict run from pipeline.monitor_refresh_runs where run_id = run.run_id;
  r := security.monitor_fee_stage_v1(run, v_owner, 'read');
  if r->>'status' <> 'held' or r->>'reason' <> 'FEE_SCHEDULE_COPY_CHANGED' or r #>> '{detail,copy}' <> v_sha or r #>> '{detail,switched_copy}' <> p.copy_digest then raise exception '(C) not held by name: %', r; end if;
  update net._http_response set content = jsonb_build_object('ok', false, 'reason', 'ANOTHER')::text where id = v_req;
  if security.monitor_fee_stage_v1(run, v_owner, 'read')->>'reason' <> 'Registered schedule reader failed' then raise exception '(C) another failure lost its words'; end if;
  update net._http_response set status_code = 502, content = 'no json' where id = v_req;
  if security.monitor_fee_stage_v1(run, v_owner, 'read')->>'reason' <> 'Registered schedule reader failed' then raise exception '(C) an answer that is not JSON'; end if;
  v_say := v_say || '(C) the changed-page refresh holds it by name with both copies; other failures as before'::text;
  raise exception 'CF-DBTEST-PASSED s2342: %', array_to_string(v_say, ' | ');
end $t$;
