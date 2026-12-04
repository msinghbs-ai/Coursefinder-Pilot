-- CF-247 s1619 (S2-Build, 5 Dec 2026 overnight, Chat A; COORD-20261204-119 item (4), PR-B): controller completion and recovery. Needs s1618 (077000).
--   (a) security.mdg_cycle_admit_v1 judges the cycle by the C23 criteria (COORD-20261204-081 (4)) and writes their counts into the report:
--       receipts: every job of the cycle has a complete receipt (pipeline.reader_job_receipts_v1, s1618); otherwise the cycle is held
--       HELD:INCOMPLETE_RECEIPT before anything is admitted; source outcomes: every cohort key of the cycle's bursts has one (recorded at start);
--       refresh revisions: every admitted course's revision is acknowledged by the publisher; read-back: nothing admitted that the consumers do not show
--       (HELD:WRONG_WRITE, unchanged). The cycle is 'admitted' only when all hold; otherwise 'held' with the first failing reason.
--   (b) security.reader_job_stop_v1(job, reason) stops one running reader job: it is marked stopped (with its reason), its receipt is completed at once
--       through the s1618 finish (missing items recorded as failed; the worker claim stays until the gateway's stop proof), and the gateway is asked to
--       restart the slot's container, whose next callback is answered stop. (Review 5 Dec: a container stopped by a results answer, or a dead one, never
--       calls finish, so the receipt would stay incomplete.)
--   (c) security.reader_job_silent_sweep_v1(), every 5 minutes (job reader-silent-sweep): a job with no heartbeat for reader.silent_minutes is restarted,
--       at most reader.silent_restarts_max times and no sooner than reader.silent_minutes after its last restart; after that it is reported as exhausted
--       and left for a person (the sweep never stops a job itself; COORD-119 bounded restart, pilots' jobs are not altered beyond it); a closed job whose
--       worker claim is still active gets a stop-proof probe from the gateway (at most reader.stop_probe_batch a sweep). Switch: reader.silent_sweep_on.
-- Replaces: security.mdg_cycle_admit_v1 (md5 c3632c6b…), in place: exact replacements, each found once.
-- Retires: judging a cycle by read-back alone; silent reader jobs waiting unnoticed; no way to stop one reader job.
-- Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure)) <> 'c3632c6b5f873cd138133de014c0f6b7' then
    raise exception 's1619 pre-check: security.mdg_cycle_admit_v1'; end if;
  if to_regclass('pipeline.reader_job_receipts_v1') is null then raise exception 's1619 pre-check: s1618 (reader_job_receipts_v1) is not applied'; end if;
  if to_regprocedure('public.svc_reader_job_restart_v1(uuid,text)') is null then raise exception 's1619 pre-check: svc_reader_job_restart_v1'; end if;
end $pre$;

alter table pipeline.reader_jobs add column if not exists stopped_reason text;
alter table pipeline.reader_jobs add column if not exists restarted_at timestamptz;
comment on column pipeline.reader_jobs.stopped_reason is 'CF-247 s1619: why the job was stopped (security.reader_job_stop_v1: a person, or the silent-job sweep)';
comment on column pipeline.reader_jobs.restarted_at is 'CF-247 s1619: when the silent-job sweep last restarted the job';

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'reader.silent_sweep_on', 'Reader jobs: restart silent jobs', 'Lets the silent-job sweep restart, and after its restarts stop, a reader job with no heartbeat, and ask the gateway for stop proofs.',
   'number', to_jsonb(1), 0, 1, 'switch', 3480, 'Job sizes', 'security.reader_job_silent_sweep_v1 (s1619)', 'CF-247 s1619 (PR-B, overnight 5 Dec)'),
  ('pipeline', 'reader.silent_minutes', 'Reader jobs: minutes without a heartbeat', 'A running reader job with no heartbeat for this long is restarted; a restarted job is not restarted again sooner.',
   'number', to_jsonb(10), 3, 120, 'minutes', 3481, 'Job sizes', 'security.reader_job_silent_sweep_v1 (s1619)', 'CF-247 s1619 (PR-B, overnight 5 Dec)'),
  ('pipeline', 'reader.silent_restarts_max', 'Reader jobs: restarts of a silent job', 'A silent reader job is restarted at most this many times; after that the sweep reports it and a person decides (Stop job).',
   'number', to_jsonb(2), 0, 5, 'restarts', 3482, 'Job sizes', 'security.reader_job_silent_sweep_v1 (s1619)', 'CF-247 s1619 (PR-B, overnight 5 Dec)'),
  ('pipeline', 'reader.stop_probe_batch', 'Reader jobs: stop-proof probes a sweep', 'Closed reader jobs whose worker claim is still active get a stop-proof probe from the gateway, at most this many a sweep.',
   'number', to_jsonb(10), 1, 50, 'jobs', 3483, 'Job sizes', 'security.reader_job_silent_sweep_v1 (s1619)', 'CF-247 s1619 (PR-B, overnight 5 Dec)')
on conflict do nothing;

create function security.reader_job_stop_v1(p_job uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare j pipeline.reader_jobs%rowtype; v_req bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into j from pipeline.reader_jobs r where r.id = p_job for update;
  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'code', 'JOB_NOT_LIVE', 'state', j.state); end if;
  update pipeline.reader_jobs set state = 'stopped', stopped_reason = left(btrim(p_reason), 300) where id = p_job;
  -- the receipt is completed now (s1618 finish: missing items recorded as failed, counts from the rows); the claim is kept until the stop proof
  perform public.svc_reader_job_finish_v1(p_job, false, null, false);
  -- the slot's container is restarted; its next heartbeat or result is answered stop, so it finishes the job itself (s1618 records the missing items)
  v_req := pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'restart', 'job_id', p_job, 'slot', j.slot, 'reason', 'stop: ' || left(btrim(p_reason), 200)));
  return jsonb_build_object('ok', true, 'job_id', p_job, 'slot', j.slot, 'items_done_before', j.items_done, 'request_id', v_req);
end $function$;
comment on function security.reader_job_stop_v1(uuid, text) is 'CF-247 s1619: stop one running reader job (marked stopped with its reason, receipt completed at once, the slot''s container restarted)';
revoke all on function security.reader_job_stop_v1(uuid, text) from public, anon, authenticated;

create function security.reader_job_silent_sweep_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_min numeric := security.pipeline_num_v1('reader.silent_minutes', 10); v_max int := security.pipeline_num_v1('reader.silent_restarts_max', 2)::int;
        v_probe int := security.pipeline_num_v1('reader.stop_probe_batch', 10)::int; r record; v_restarted int := 0; v_exhausted jsonb := '[]'::jsonb; v_probed int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('reader.silent_sweep_on', 1) < 1 then return jsonb_build_object('ok', true, 'off', true); end if;
  for r in select j.id, j.restarts from pipeline.reader_jobs j
            where j.state in ('open', 'running') and coalesce(j.heartbeat_at, j.created_at) < now() - make_interval(mins => v_min::int)
              and (j.restarted_at is null or j.restarted_at < now() - make_interval(mins => v_min::int))
            order by j.created_at for update skip locked loop
    if r.restarts < v_max then
      perform public.svc_reader_job_restart_v1(r.id, 'automatic: no heartbeat for ' || v_min || ' minutes');
      update pipeline.reader_jobs set restarted_at = now() where id = r.id;
      v_restarted := v_restarted + 1;
    else
      v_exhausted := v_exhausted || to_jsonb(r.id::text);  -- restarts used up: left for a person (security.reader_job_stop_v1), never stopped here
    end if;
  end loop;
  -- a closed job whose worker claim is still active: the gateway's own answer is the stop proof (public.svc_reader_job_stop_proof_v1)
  for r in select j.id, j.slot from pipeline.reader_jobs j
             join pipeline.work_resource_claims c on c.resource_key = 'reader_job:' || j.id::text and c.state = 'active'
            where j.state not in ('open', 'running') and j.slot is not null
            order by j.finished_at nulls first limit v_probe loop
    perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'probe', 'job_id', r.id, 'slot', r.slot));
    v_probed := v_probed + 1;
  end loop;
  return jsonb_build_object('ok', true, 'restarted', v_restarted, 'exhausted', v_exhausted, 'probed', v_probed);
end $function$;
comment on function security.reader_job_silent_sweep_v1() is 'CF-247 s1619: restart a silent reader job (bounded, then reported, never stopped here); ask the gateway for stop proofs of closed jobs still holding a claim';
revoke all on function security.reader_job_silent_sweep_v1() from public, anon, authenticated;

do $s1619$
declare d text; o text;
begin
  d := pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure);
  o := $o$v_wrong int := 0; v_step jsonb;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1619: admit declare not found once'; end if;
  d := replace(d, o, $n$v_wrong int := 0; v_step jsonb;
        v_rc jsonb; v_inc int; v_keys int; v_out int; v_pubc int; v_puba int; v_c23 jsonb; v_stop text;$n$);
  o := $o$  if v_open > 0 then return jsonb_build_object('cycle', p_cycle, 'waiting_jobs', v_open); end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1619: admit waiting check not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1619 (C23 receipts): every job of the cycle has a complete receipt (s1618); a job id without a job row counts as incomplete; otherwise nothing is admitted
  select jsonb_build_object('jobs', count(*), 'complete', count(*) filter (where r.complete), 'items', coalesce(sum(r.items_total), 0),
                            'results_ok', coalesce(sum(r.results_ok), 0), 'results_failed', coalesce(sum(r.results_failed), 0),
                            'recorded_missing', coalesce(sum(r.recorded_missing), 0), 'unaccounted', coalesce(sum(r.unaccounted), 0)),
         count(*) filter (where not r.complete)
    into v_rc, v_inc
    from pipeline.reader_job_receipts_v1 r where r.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(cy.jobs) x);
  v_inc := v_inc + (jsonb_array_length(coalesce(cy.jobs, '[]'::jsonb)) - (v_rc->>'jobs')::int);
  if v_inc > 0 then
    update pipeline.mdg_cycles set state = 'held',
           report = report || jsonb_build_object('c23', jsonb_build_object('receipts', v_rc, 'passed', false),
                                                 'stop', 'HELD:INCOMPLETE_RECEIPT (' || v_inc || ' job(s) without a complete receipt; nothing admitted)')
     where id = p_cycle;
    return jsonb_build_object('cycle', p_cycle, 'state', 'held', 'stop', 'HELD:INCOMPLETE_RECEIPT', 'receipts', v_rc);
  end if;$n$);
  o := $o$  update pipeline.mdg_cycles set state = case when v_wrong > 0 then 'held' else 'admitted' end, admitted_at = now(),
         report = report || jsonb_build_object('fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong,
                                               'stop', case when v_wrong > 0 then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)' end)
   where id = p_cycle;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1619: admit report update not found once'; end if;
  d := replace(d, o, $n$  -- s1619 (C23 source outcomes): every cohort key of the cycle's bursts has one (recorded at start, counted in cy.sources)
  select count(*) into v_keys from pipeline.mdg_burst_cohort c
   where c.burst_id in ((cy.bursts->'fees'->>'burst_id')::uuid, (cy.bursts->'intakes'->>'burst_id')::uuid);
  select coalesce(sum(z.value::int), 0) into v_out from jsonb_each_text(coalesce(cy.sources, '{}'::jsonb)) z where z.value ~ '^[0-9]+$';
  -- s1619 (C23 refresh revisions): every admitted course's revision is acknowledged by the publisher
  select coalesce(sum((e->'publish'->>'courses')::int), 0), coalesce(sum((e->'publish'->>'acknowledged')::int), 0) into v_pubc, v_puba
    from jsonb_array_elements(v_fees || v_int) e where jsonb_typeof(e->'publish') = 'object';
  v_stop := case when v_wrong > 0 then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)'
                 when v_out < v_keys then 'HELD:SOURCE_OUTCOME_MISSING (' || (v_keys - v_out) || ' cohort key(s) without a source outcome)'
                 when v_puba < v_pubc then 'HELD:REVISION_UNACKNOWLEDGED (' || (v_pubc - v_puba) || ' admitted course(s) without an acknowledged revision)' end;
  v_c23 := jsonb_build_object('receipts', v_rc, 'source_outcomes', jsonb_build_object('keys', v_keys, 'outcomes', v_out),
                              'revisions', jsonb_build_object('courses', v_pubc, 'acknowledged', v_puba), 'readback_not_showing', v_wrong, 'passed', v_stop is null);
  update pipeline.mdg_cycles set state = case when v_stop is null then 'admitted' else 'held' end, admitted_at = now(),
         report = report || jsonb_build_object('fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'c23', v_c23, 'stop', v_stop)
   where id = p_cycle;$n$);
  o := $o$  return jsonb_build_object('cycle', p_cycle, 'fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'bursts', v_step->'bursts');$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1619: admit return not found once'; end if;
  d := replace(d, o, $n$  return jsonb_build_object('cycle', p_cycle, 'fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'c23', v_c23, 'stop', v_stop, 'bursts', v_step->'bursts');$n$);
  execute d;
end $s1619$;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('reader-silent-sweep', 'Platform upkeep', 13, 'Silent reader jobs', 'Every 5 minutes: restarts a reader job with no heartbeat (at most reader.silent_restarts_max times, then reports it for a person), and asks the gateway for stop proofs of closed jobs still holding a worker claim.', 6, true, null)
on conflict (jobname) do nothing;
select cron.schedule('reader-silent-sweep', '*/5 * * * *', $cmd$select security.reader_job_silent_sweep_v1();$cmd$);
