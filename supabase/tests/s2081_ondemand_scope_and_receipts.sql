-- CF-247 s2081 on-demand scope and receipts, rolled back (SS-Programme-Control 20 Dec 2026 12:16 P0 and 13:16 #3986). Planted rows only; no university is
-- read or admitted. Ends with CF-DBTEST-PASSED.
--   (A) join scope, as a signed Pipeline Operator (rank 4), through the dispatcher's start (s2083 async start): an open run with other steps and a
--       whole-workflow on-demand run are refused with INCOMPATIBLE_OPEN_RUN and are not changed; an open run with exactly the same steps is joined,
--       keeps its steps, owner request and override, and lists the request in joined_requests; an open scheduled (non on-demand) run is stopped
--       through the governed stop and a new run starts (s2103, release 93 §2).
--   (B) per-field receipts: a cycle with an intakes job that returned one ok result for a course with a written row and a refresh revision in the cycle,
--       a fees job whose items are all missing but whose report claims admissions (contradictory), a job for both fields, and an unrelated overlapping
--       cycle: intakes admitted 1 with the written row as its receipt; fees admitted 0, unchanged 0, failed 2, no receipt; job ids only under jobs;
--       the shared job only under shared_read; the unrelated cycle's rows absent; route holds with an unknown (null) count.
--   (C) run fails on a failed read: the persisted run ends failed with closed_held HELD:NO_READ_RESULT through security.workflow_advance_v1 and no row
--       is written; a cycle with cohort keys and no job is held NO_READ_RESULT; a partial callback (incomplete receipt) is held INCOMPLETE_RECEIPT.
do $t$
declare v_user uuid; v_pid uuid; v_run uuid; v_au uuid; v jsonb; v_st jsonb; ok boolean; v_req uuid;
        j_int uuid; j_fee uuid; j_both uuid; j_other uuid; v_cycle uuid; v_cycle2 uuid; v_ev uuid; v_course uuid; v_row uuid; v_burst uuid; v_c3 uuid; v_c4 uuid; j_part uuid;
        v_route jsonb := jsonb_build_object('container', jsonb_build_array(jsonb_build_object('field', 'fees'), jsonb_build_object('field', 'intakes')),
                                            'held', jsonb_build_array(jsonb_build_object('field', 'links', 'hold', 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE')));
begin
  select c.id into v_au from ref.countries c where c.iso_alpha2 = 'AU';
  select ur.user_id into v_user from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) = 4 and (ur.expires_at is null or ur.expires_at > now())
     and not exists (select 1 from security.user_roles u2 join security.roles r2 on r2.code = u2.role_code
                      where u2.user_id = ur.user_id and r2.status = 'active' and coalesce(r2.access_rank, r2.rank) > 4 and (u2.expires_at is null or u2.expires_at > now()))
   limit 1;
  select c.provider_id into v_pid from catalogue.courses c
   where c.lifecycle_status = 'active'
     and not exists (select 1 from pipeline.university_runs u where u.provider_id = c.provider_id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
   group by 1 order by count(*) desc limit 1;
  select u.id into v_run from pipeline.university_runs u where u.template_key = 'university.standard' and not u.sandbox and u.state in ('done', 'failed') order by u.started_at desc limit 1;
  if v_user is null or v_pid is null or v_run is null then raise exception 'fixture: operator %, university %, run %', v_user, v_pid, v_run; end if;
  -- (A) the borrowed run becomes this university's open on-demand run with four stored-only steps
  update pipeline.university_runs set provider_id = v_pid, state = 'admitting', ended_at = null, lease_until = null, next_at = now() + interval '1 hour',
         stage_state = jsonb_build_object('ondemand', jsonb_build_object('request', gen_random_uuid(), 'override', true, 'steps', jsonb_build_array('read', 'admit', 'validate', 'publish', 'report')))
   where id = v_run;
  select stage_state into v_st from pipeline.university_runs where id = v_run;
  -- each request is answered with a pending start (s2083); the dispatcher's start (security.ondemand_start_one_v1) decides join, start or refusal
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(v_pid)), array['read', 'admit'], 'run');
  v := security.ondemand_start_one_v1((v->>'request')::uuid, v_pid);
  if v->>'state' is distinct from 'refused' or coalesce(v->>'refused', '') not like 'INCOMPATIBLE_OPEN_RUN:%' then raise exception '(A1) narrower steps joined: %', left(v::text, 300); end if;
  if (select stage_state from pipeline.university_runs where id = v_run) <> v_st then raise exception '(A1) the open run changed'; end if;
  update pipeline.university_runs set stage_state = jsonb_build_object('ondemand', jsonb_build_object('request', gen_random_uuid(), 'override', true)) where id = v_run;
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(v_pid)), array['read', 'admit', 'validate', 'publish'], 'run');
  v := security.ondemand_start_one_v1((v->>'request')::uuid, v_pid);
  if v->>'state' is distinct from 'refused' or coalesce(v->>'refused', '') not like 'INCOMPATIBLE_OPEN_RUN:%' then raise exception '(A2) a whole-workflow run was joined at rank 4: %', left(v::text, 300); end if;
  update pipeline.university_runs set stage_state = v_st where id = v_run;
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(v_pid)), array['publish', 'validate', 'admit', 'read'], 'run');
  v_req := (v->>'request')::uuid;
  v := security.ondemand_start_one_v1(v_req, v_pid);
  if v->>'state' is distinct from 'joined' or v->>'run' is distinct from v_run::text then raise exception '(A4) the same steps were not joined: %', left(v::text, 300); end if;
  select stage_state into v from pipeline.university_runs where id = v_run;
  if v->'ondemand'->'steps' <> v_st->'ondemand'->'steps' or v->'ondemand'->>'request' <> v_st->'ondemand'->>'request' or v->'ondemand'->'override' <> 'true'::jsonb
     or v->'ondemand'->'joined_requests' <> jsonb_build_array(v_req) then raise exception '(A4) the joined run lost its scope: %', v; end if;
  -- (A3) an open automatic (scheduled) run working an hour ago is not joined: it is stopped through the governed stop and a new run starts (s2103)
  update pipeline.university_runs set trigger = 'scheduled', started_at = now() - interval '1 hour', stage_state = '{}'::jsonb where id = v_run;
  v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(v_pid)), array['read', 'admit', 'validate', 'publish'], 'run');
  v := security.ondemand_start_one_v1((v->>'request')::uuid, v_pid);
  if v->>'state' is distinct from 'started' or v->>'run' = v_run::text then raise exception '(A3) a scheduled run was joined: %', left(v::text, 300); end if;
  if (select state || ':' || coalesce(report->>'stop', '') from pipeline.university_runs where id = v_run) is distinct from 'failed:SUPERSEDED by run ' || (v->>'run') then
    raise exception '(A3) the scheduled run was not stopped through the governed stop'; end if;
  perform set_config('request.jwt.claims', '', true);

  -- (B) per-field receipts on planted cycles
  select ci.evidence_id, ci.course_id, ci.id into v_ev, v_course, v_row from catalogue.course_intakes ci where ci.status = 'active' and ci.evidence_id is not null limit 1;
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 1, 1, 'done', 'fixture', 's2081') returning id into j_int;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt) values (j_int, v_ev, 'fields_v1', 'fixture', 'new', 'ok', 'result');
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, items_failed, items_missing, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 2, 2, 2, 2, 'failed', 'fixture', 's2081') returning id into j_fee;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  select j_fee, gen_random_uuid(), 'fields_v1', 'none', 'new', 'failed', 'missing' from generate_series(1, 2);
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 1, 1, 'failed', 'fixture', 's2081') returning id into j_both;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt) values (j_both, gen_random_uuid(), 'fields_v1', 'none', 'new', 'failed', 'missing');
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, job_domains, report, requested_by, reason, started_at)
  values (v_au, array[v_pid], 'fields-v1@000000000000', 'ended', jsonb_build_array(j_int::text, j_fee::text, j_both::text),
          jsonb_build_object(j_int::text, 'intakes', j_fee::text, 'fees'),
          jsonb_build_object('fees', jsonb_build_array(jsonb_build_object('job', j_fee, 'held', 0, 'counts', jsonb_build_object('admitted', 5, 'unchanged', 4))),
                             'intakes', jsonb_build_array(jsonb_build_object('job', j_int, 'held', 0, 'counts', jsonb_build_object('admitted', 9, 'unchanged', 2)))),
          'fixture', 's2081', now() - interval '1 minute')
  returning id into v_cycle;
  insert into pipeline.refresh_revisions (course_id, projection_contract, scope_key, input_revision, state, requested_at)
  values (v_course, 'courses', 'intakes', 9000000000000 + (extract(epoch from clock_timestamp()) * 1000)::bigint, 'pending', now());
  -- an unrelated overlapping cycle of another run, on other evidence
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 1, 1, 'done', 'fixture', 's2081 other') returning id into j_other;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  select j_other, ci.evidence_id, 'fields_v1', 'fixture', 'new', 'ok', 'result' from catalogue.course_intakes ci where ci.status = 'active' and ci.evidence_id is not null and ci.evidence_id <> v_ev limit 1;
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, job_domains, requested_by, reason, started_at)
  values (v_au, array[v_pid], 'fields-v1@000000000000', 'ended', jsonb_build_array(j_other::text), jsonb_build_object(j_other::text, 'intakes'), 'fixture', 's2081 other', now() - interval '1 minute')
  returning id into v_cycle2;
  update pipeline.university_runs set stage_state = stage_state || jsonb_build_object('cycle', v_cycle), state = 'done', ended_at = now() where id = v_run;
  v := security.ondemand_run_fields_v1(v_run, v_route);
  if (v #>> '{intakes,admitted}')::int <> 1 or jsonb_array_length(v #> '{intakes,receipts}') <> 1 or v #>> '{intakes,receipts,0,receipt_id}' <> 'intakes:' || v_row
     or (v #>> '{intakes,unchanged}')::int <> 2 then raise exception '(B1) intakes %', v->'intakes'; end if;
  if (v #>> '{intakes,first_fill}')::int + (v #>> '{intakes,refreshed}')::int <> 1 then raise exception '(B1) first fill and refresh do not add up: %', v->'intakes'; end if;
  if (v #>> '{fees,admitted}')::int <> 0 or (v #>> '{fees,unchanged}')::int <> 0 or (v #>> '{fees,failed}')::int <> 2 or jsonb_array_length(v #> '{fees,receipts}') <> 0 then
    raise exception '(B2) the contradictory fees report produced counts: %', v->'fees'; end if;
  if v::text like '%' || j_both || '%' then raise exception '(B3) the shared job appears inside a field'; end if;
  if jsonb_array_length(v #> '{intakes,jobs}') <> 1 or v #>> '{intakes,jobs,0,job_id}' <> j_int::text or v #> '{intakes,receipts}' @> jsonb_build_array(jsonb_build_object('receipt_id', j_int::text)) then
    raise exception '(B4) job ids and receipts are mixed: %', v->'intakes'; end if;
  if v::text like '%' || j_other || '%' then raise exception '(B5) the unrelated cycle leaked in'; end if;
  if not (v #> '{links,held_by_reason}' ? 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE') or v #> '{links,held_by_reason,HELD:FIELD_NOT_ON_CONTAINER_ROUTE}' <> 'null'::jsonb then
    raise exception '(B6) a route hold has a count: %', v->'links'; end if;
  v := security.ondemand_run_shared_read_v1(v_run);
  if jsonb_array_length(v) <> 1 or v->0->>'job_id' <> j_both::text or (v->0->>'missing')::int <> 1 then raise exception '(B3) shared_read %', v; end if;

  -- (C1) a persisted run on an all-missing cycle ends failed through the workflow
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, job_domains, requested_by, reason)
  values (v_au, array[v_pid], 'fields-v1@000000000000', 'reading', jsonb_build_array(j_fee::text), jsonb_build_object(j_fee::text, 'fees'), 'fixture', 's2081 c1')
  returning id into v_c3;
  update pipeline.university_runs set state = 'admitting', ended_at = null, lease_until = null, next_at = now() - interval '1 second',
         stage_seq = (select w.seq from pipeline.workflow_stages w join pipeline.university_runs r on r.template_key = w.template_key and r.template_version = w.version
                       where r.id = v_run and coalesce(w.engine_kind, w.stage_kind) = 'admit'),
         stage_state = jsonb_build_object('cycle', v_c3, 'ondemand', v_st->'ondemand'), report = coalesce(report, '{}'::jsonb) - 'closed_held'
   where id = v_run;
  perform security.workflow_advance_v1(v_run);
  update pipeline.university_runs set lease_until = null, next_at = now() - interval '1 second' where id = v_run and state not in ('done', 'failed', 'refused');
  perform security.workflow_advance_v1(v_run);
  select to_jsonb(r) into v from pipeline.university_runs r where r.id = v_run;
  if v->>'state' <> 'failed' or v #>> '{report,closed_held,reason}' not like 'HELD:NO_READ_RESULT%' then
    raise exception '(C1) the run did not end failed on a failed read: state %, closed %', v->>'state', v #> '{report,closed_held}'; end if;
  if (select state from pipeline.mdg_cycles where id = v_c3) <> 'held' or exists (select 1 from pipeline.mdg_cycle_admitted_rows_v1 a where a.cycle_id = v_c3) then
    raise exception '(C1) the failed cycle wrote or was not held'; end if;
  -- (C2) cohort keys with no job
  insert into pipeline.mdg_bursts (domain, state, watermark, cohort_size, started_at, max_until) values ('intakes', 'steady', now(), 2, now(), now() + interval '1 hour') returning id into v_burst;
  insert into pipeline.mdg_burst_cohort (burst_id, entity_type, entity_id, domain, scope_key, start_revision, state)
  select v_burst, 'course', c.id, 'intakes', 'x', 0, 'pending' from catalogue.courses c where c.provider_id = v_pid and c.lifecycle_status = 'active' limit 2;
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, bursts, requested_by, reason)
  values (v_au, array[v_pid], 'fields-v1@000000000000', 'reading', '[]'::jsonb, jsonb_build_object('intakes', jsonb_build_object('burst_id', v_burst)), 'fixture', 's2081 c2')
  returning id into v_c4;
  perform security.mdg_cycle_admit_v1(v_c4);
  if (select report->>'stop' from pipeline.mdg_cycles where id = v_c4) not like 'HELD:NO_READ_RESULT%' then raise exception '(C2) cohort keys with no job were not held'; end if;
  -- (C3) a partial callback: 3 items, 2 recorded
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason)
  values ('fields_v1', 'fields-v1@000000000000', 'fixture', 3, 2, 'failed', 'fixture', 's2081 c3') returning id into j_part;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  select j_part, gen_random_uuid(), 'fields_v1', 'none', 'new', 'failed', 'missing' from generate_series(1, 2);
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, jobs, requested_by, reason)
  values (v_au, array[v_pid], 'fields-v1@000000000000', 'reading', jsonb_build_array(j_part::text), 'fixture', 's2081 c3') returning id into v_c4;
  perform security.mdg_cycle_admit_v1(v_c4);
  if (select report->>'stop' from pipeline.mdg_cycles where id = v_c4) not like 'HELD:INCOMPLETE_RECEIPT%' then raise exception '(C3) a partial callback was not held incomplete'; end if;
  raise exception 'CF-DBTEST-PASSED s2081: join scope kept or refused, per-field receipts bound to the cycle, failed reads end failed';
end $t$;
