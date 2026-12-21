-- CF-247 s2103 governed stop, ended runs and settlement (COORD-S1 release 93 §2; S3-Build QA-7 04:20 and QA-8 05:14), rolled back. Every run,
-- cycle and request is planted here on universities picked at run time (no fixed id; no dependence on live open runs). Each start goes through the
-- on-demand start (security.ondemand_start_one_v1), the dispatcher's entry point.
--   (1) ended runs (planned; fetching started an hour ago) are history: the start is not refused and their end and report are kept exactly;
--   (2) an open scheduled run reading an hour ago and (3) an open changed_pages run admitting 25 hours ago are each stopped through the governed
--       stop: failed, ended, stop 'SUPERSEDED by run <the new run>' with the stopped state, one run_stopped receipt bound to the new run, and no
--       other open run of the university;
--   (4) an open run whose admission cycle is still running is not stopped: the start is refused STOP_NOT_VERIFIED and the run is unchanged;
--   (5) an open on-demand run with other steps is refused INCOMPATIBLE_OPEN_RUN, unchanged; with the same steps it is joined (same run id);
--   (6) a request linked to an ended run with no result settles: outcome ended_without_result, counted, nothing admitted; a repeated start changes
--       nothing; (7) a request with a start still pending does not settle.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_tpl pipeline.ondemand_requests; p uuid[]; v_stage text[]; v_all boolean; r jsonb; q uuid; v_new uuid; v_cycle uuid; v_au uuid;
        e1 uuid; e2 uuid; s1 jsonb; s2 jsonb; a2 uuid; a3 uuid; a4 uuid; o5 uuid; v_before jsonb; v_end uuid; i int;
        v_ids uuid[]; v_ctl uuid;  -- s2108 (release 95 §2(d)): the university's complete run id set
begin
  select * into v_tpl from pipeline.ondemand_requests order by requested_at desc limit 1;
  if v_tpl.id is null then raise exception 'test setup: no on-demand request to copy'; end if;
  v_stage := array_remove(v_tpl.steps, 'currency_validator');
  v_all := v_stage = (select array_remove(security.ondemand_steps_v1(null), 'currency_validator'));
  select c.id into v_au from ref.countries c where c.iso_alpha2 = 'AU';
  -- the universities with the most active courses and no run that is not finished (as s2083 picks them), so each run start can plan
  select array_agg(x.id order by x.n desc, x.id) into p from (
    select pr.id, count(*) n from catalogue.providers pr join catalogue.courses c on c.provider_id = pr.id and c.lifecycle_status = 'active'
     where pr.lifecycle_status = 'active' and coalesce(pr.website, '') <> ''
       and not exists (select 1 from pipeline.university_runs u where u.provider_id = pr.id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
     group by pr.id order by count(*) desc, pr.id limit 6) x;
  if cardinality(p) <> 6 then raise exception 'test setup: % universities with no open run', cardinality(p); end if;

  -- (1) ended runs are history
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, ended_at, template_key, stage_state, report)
  values (p[1], 'scheduled', 's2103 test ended planned', 's2103-test', 'planned', now() - interval '3 days', now() - interval '2 days', 'university.standard', '{}'::jsonb,
          jsonb_build_object('kept', 'prior report'))
  returning id into e1;
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, ended_at, template_key, stage_state)
  values (p[1], 'on_demand', 's2103 test ended fetching', 's2103-test', 'fetching', now() - interval '1 hour', now() - interval '30 minutes', 'university.standard', '{}'::jsonb)
  returning id into e2;
  select to_jsonb(u) into s1 from pipeline.university_runs u where u.id = e1;
  select to_jsonb(u) into s2 from pipeline.university_runs u where u.id = e2;
  insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides) values (v_tpl.scope, array[p[1]], v_tpl.steps, v_tpl.preview, v_tpl.overrides) returning id into q;
  insert into pipeline.ondemand_request_starts (request_id, provider_id) values (q, p[1]);
  r := security.ondemand_start_one_v1(q, p[1]);
  if r->>'state' is distinct from 'started' then raise exception '(1) an ended run refused the on-demand read: %', r; end if;
  if (select to_jsonb(u) from pipeline.university_runs u where u.id = e1) <> s1 or (select to_jsonb(u) from pipeline.university_runs u where u.id = e2) <> s2 then
    raise exception '(1) an ended run was rewritten'; end if;

  -- (2) an open scheduled run reading an hour ago; (3) an open changed_pages run admitting 25 hours ago
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, template_key, stage_state, next_at)
  values (p[2], 'scheduled', 's2103 test open reading', 's2103-test', 'reading', now() - interval '1 hour', 'university.standard', '{}'::jsonb, now() + interval '1 hour')
  returning id into a2;
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, template_key, stage_state, next_at)
  values (p[3], 'changed_pages', 's2103 test open admitting', 's2103-test', 'admitting', now() - interval '25 hours', 'university.standard', '{}'::jsonb, now() + interval '1 hour')
  returning id into a3;
  for i in 2 .. 3 loop
    insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides) values (v_tpl.scope, array[p[i]], v_tpl.steps, v_tpl.preview, v_tpl.overrides) returning id into q;
    insert into pipeline.ondemand_request_starts (request_id, provider_id) values (q, p[i]);
    r := security.ondemand_start_one_v1(q, p[i]);
    v_new := (r->>'run')::uuid;
    if r->>'state' is distinct from 'started' or v_new is null then raise exception '(%) an open automatic run refused the on-demand read: %', i, r; end if;
    select to_jsonb(u) into v_before from pipeline.university_runs u where u.id = case i when 2 then a2 else a3 end;
    if v_before->>'state' <> 'failed' or v_before->>'ended_at' is null or v_before->>'next_at' is not null
       or v_before #>> '{report,stop}' is distinct from 'SUPERSEDED by run ' || v_new or v_before #>> '{report,stopped_by_run}' is distinct from v_new::text
       or v_before #>> '{report,stopped_state}' is distinct from (array['reading', 'admitting'])[i - 1] then
      raise exception '(%) the open run was not stopped through the governed stop: %', i, v_before; end if;
    if (select count(*) from pipeline.admin_control_events c where c.area = 'engine' and c.action = 'run_stopped' and c.target = v_before->>'id'
          and c.detail->>'stopped_by_run' = v_new::text) <> 1 then raise exception '(%) no stop receipt bound to the new run', i; end if;
    if (select count(*) from pipeline.university_runs u where u.provider_id = p[i] and not u.sandbox and u.ended_at is null and u.state not in ('done', 'failed', 'refused')) <> 1
       or not exists (select 1 from pipeline.university_runs u where u.id = v_new and u.ended_at is null) then
      raise exception '(%) more than one open run after the stop', i; end if;
  end loop;

  -- (4) an open run whose admission cycle is still running is not stopped
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, requested_by, reason)
  values (v_au, array[p[4]], 'fields-v1@000000000000', 'reading', '[]'::jsonb, 's2103-test', 's2103 test running cycle') returning id into v_cycle;
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, template_key, stage_state, next_at)
  values (p[4], 'scheduled', 's2103 test open with cycle', 's2103-test', 'admitting', now() - interval '2 hours', 'university.standard', jsonb_build_object('cycle', v_cycle), now() + interval '1 hour')
  returning id into a4;
  select to_jsonb(u) into v_before from pipeline.university_runs u where u.id = a4;
  v_ids := array(select u.id from pipeline.university_runs u where u.provider_id = p[4] order by u.id);
  insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides) values (v_tpl.scope, array[p[4]], v_tpl.steps, v_tpl.preview, v_tpl.overrides) returning id into q;
  insert into pipeline.ondemand_request_starts (request_id, provider_id) values (q, p[4]);
  r := security.ondemand_start_one_v1(q, p[4]);
  if r->>'state' is distinct from 'refused' or coalesce(r->>'refused', '') not like '%STOP_NOT_VERIFIED%' then raise exception '(4) a run with a running cycle was not refused: %', r; end if;
  if (select to_jsonb(u) from pipeline.university_runs u where u.id = a4) <> v_before then raise exception '(4) the run with a running cycle changed'; end if;
  if exists (select 1 from pipeline.university_runs u where u.provider_id = p[4] and u.id <> a4 and (u.reason like '%' || q::text || '%' or u.state not in ('done', 'failed', 'refused'))) then
    raise exception '(4) a second run was written'; end if;
  -- s2108 (release 95 §2(d)): the complete run id set is unchanged, and a closed run without request text would be caught
  if array(select u.id from pipeline.university_runs u where u.provider_id = p[4] order by u.id) is distinct from v_ids then
    raise exception '(4) the university''s run id set changed after the refusal'; end if;
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, ended_at, template_key)
  values (p[4], 'scheduled', 's2108 control closed run', 's2103-test', 'done', now() - interval '1 minute', now(), 'university.standard') returning id into v_ctl;
  if array(select u.id from pipeline.university_runs u where u.provider_id = p[4] order by u.id) is not distinct from v_ids then
    raise exception '(4) the run id set comparison missed a planted closed run'; end if;

  -- (5) an open on-demand run: other steps are refused unchanged; the same steps are joined
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, template_key, stage_state, next_at)
  values (p[5], 'on_demand', 's2103 test open on-demand', 's2103-test', 'admitting', now() - interval '1 hour', 'university.standard',
          jsonb_build_object('ondemand', jsonb_build_object('request', gen_random_uuid(), 'override', true, 'steps', jsonb_build_array('s2103-other-step'))), now() + interval '1 hour')
  returning id into o5;
  select to_jsonb(u) into v_before from pipeline.university_runs u where u.id = o5;
  insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides) values (v_tpl.scope, array[p[5]], v_tpl.steps, v_tpl.preview, v_tpl.overrides) returning id into q;
  insert into pipeline.ondemand_request_starts (request_id, provider_id) values (q, p[5]);
  r := security.ondemand_start_one_v1(q, p[5]);
  if r->>'state' is distinct from 'refused' or coalesce(r->>'refused', '') not like 'INCOMPATIBLE_OPEN_RUN:%' then raise exception '(5) other steps were not refused: %', r; end if;
  if (select to_jsonb(u) from pipeline.university_runs u where u.id = o5) <> v_before then raise exception '(5) the refused open run changed'; end if;
  update pipeline.university_runs u set stage_state = jsonb_build_object('ondemand', jsonb_strip_nulls(jsonb_build_object('request', gen_random_uuid(), 'override', true,
                                                         'steps', case when v_all then null else to_jsonb(v_stage) end))) where u.id = o5;
  insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides) values (v_tpl.scope, array[p[5]], v_tpl.steps, v_tpl.preview, v_tpl.overrides) returning id into q;
  insert into pipeline.ondemand_request_starts (request_id, provider_id) values (q, p[5]);
  r := security.ondemand_start_one_v1(q, p[5]);
  if r->>'state' is distinct from 'joined' or r->>'run' is distinct from o5::text or not (select o5 = any (joined_run_ids) from pipeline.ondemand_requests where id = q) then
    raise exception '(5) the same steps were not joined to the same run: %', r; end if;

  -- (6) a request linked to an ended run with no result settles, counted, nothing admitted
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, started_at, ended_at, template_key, stage_state)
  values (p[6], 'on_demand', 's2103 test ended without result', 's2103-test', 'fetching', now() - interval '2 hours', now() - interval '1 hour', 'university.standard', '{}'::jsonb)
  returning id into v_end;
  insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides, run_ids)
  values (v_tpl.scope, array[p[6]], array_remove(v_tpl.steps, 'currency_validator'), v_tpl.preview, v_tpl.overrides, array[v_end]) returning id into q;
  insert into pipeline.ondemand_request_starts (request_id, provider_id, state, run_id) values (q, p[6], 'started', v_end);
  -- (7) first: while a start is pending the request is not settled
  update pipeline.ondemand_request_starts set state = 'pending' where request_id = q;
  perform security.ondemand_settle_v1(q);
  if (select state from pipeline.ondemand_requests where id = q) <> 'running' then raise exception '(7) settled with a start pending'; end if;
  update pipeline.ondemand_request_starts set state = 'started' where request_id = q;
  perform security.ondemand_settle_v1(q);
  select result into v_before from pipeline.ondemand_requests where id = q and state = 'closed';
  if v_before is null then raise exception '(6) a request linked to an ended run did not settle'; end if;
  if v_before #>> '{runs,0,outcome}' is distinct from 'ended_without_result' or (v_before->>'ended_without_result')::int <> 1
     or (v_before #>> '{admitted,cycle_rows}')::numeric <> 0 or (v_before #>> '{admitted,d74_rows}')::numeric <> 0 then
    raise exception '(6) an ended run without a result was not reported as such: %', left(v_before::text, 600); end if;
  if (select to_jsonb(u) - 'updated_at' from pipeline.university_runs u where u.id = v_end) ->> 'state' <> 'fetching' then raise exception '(6) settlement rewrote the ended run'; end if;
  r := security.ondemand_start_one_v1(q, p[6]);
  if r->>'skipped' is distinct from 'not pending' or (select cardinality(run_ids) from pipeline.ondemand_requests where id = q) <> 1 then
    raise exception '(6) a repeated start changed something: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2103: ended runs kept, open automatic runs stopped with a bound receipt, a running cycle refused, one on-demand writer, ended runs settle as ended_without_result';
end $t$;
