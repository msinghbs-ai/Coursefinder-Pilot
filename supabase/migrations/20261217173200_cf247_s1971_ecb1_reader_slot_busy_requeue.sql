-- CF-247 s1971 Engine-ContainerExecutionBoundary, slice ECB-1 first fix (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; COORD-S1 #3276;
-- S2-Build-Reader #3274).
-- What: when the reader gateway answers 409 to a dispatch (no free reader slot, or a slot on another reader build), ondemand-reader-callback finishes
--   the job as failed, and the dispatch queue (security.reader_dispatch_tick_v1) then settles that dispatch as opened, so its pages are never read by
--   any job. Measured over 24 h (COORD #3276): 87 jobs refused with 409, 241 items unread; 0 results lost in delivery.
-- Change: security.reader_job_slot_busy_v1(job) puts a slot-busy dispatch back in the EXISTING dispatch queue as a new job id (a finished job is never
--   reopened): the same items, settings, manifest, item inputs and submission; the body records slot_busy_retry_of and slot_busy_retries. A dispatch is
--   re-queued at most reader.slot_busy_requeues_max times (setting, G2). The old job stays failed with its receipt (no row is changed or deleted but
--   its dispatch row's last_answer, which names the new job). The edge function calls it on a gateway 409 only (public.svc_reader_job_slot_busy_v1).
-- Not changed: the queue, the tick, the gate, the container, the writers; no new cron, job, queue or spend (the items are stored pages).
-- (c) The edge-call harvest (security.edge_invocations_harvest_v1) counted every 2xx answer whose body says "ok": false as a failed call. A status
--   probe's answer that carries its proof object, and a slot-busy dispatch the queue took again ("slot_busy_requeued": true), are normal answers, not
--   failures: they are now 'completed'. A failed re-queue is answered with a failure status by the edge function and stays 'failed'.
--   COORD #3276: 288 of the 366 "failed" calls in 24 h were such probe answers. Telemetry only; nothing else in the harvest changes.
-- (b) One outcome row per receipt: the hourly re-validation chain (prior_outcome_id) is by design; counts read pipeline.pilot_write_outcomes_latest_v1
--   (one row per receipt). No validator function is changed (its fingerprint, and so every qualification and proof, stays as it is).
-- Replaces: security.edge_invocations_harvest_v1(integer) (live md5 6edf9b5861e2edf85c69221cff9b1ba0; one guarded text edit). New functions below;
--   the edge function ondemand-reader-callback v1.5.4 calls them.
-- Retires: nothing.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'reader.slot_busy_requeues_max', 'Reader: times a slot-busy dispatch is queued again',
  'When the reader gateway answers that no slot is free, the dispatch goes back to the dispatch queue as a new job, at most this many times; after that the job stays failed with its receipt (0 stops re-queuing).',
  'number', to_jsonb(20), 0, 100, 'times', 4310, 'Reader', 'security.reader_job_slot_busy_v1 via ondemand-reader-callback (s1971 ECB-1)',
  'CF-247 s1971 ECB-1 (Platform Admin by name, 16 Dec 2026 14:25): 87 slot-busy jobs left 241 items unread in 24 h')
on conflict (toolset_key, key) do nothing;

create function security.reader_job_slot_busy_v1(p_job uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare q pipeline.reader_dispatch_queue%rowtype; v_new uuid; v_n int; v_m jsonb; v_max int := security.pipeline_num_v1('reader.slot_busy_requeues_max', 20)::int;
begin
  select * into q from pipeline.reader_dispatch_queue where job_id = p_job for update;
  if q.job_id is null then return jsonb_build_object('ok', false, 'code', 'NO_DISPATCH'); end if;
  if q.last_answer ? 'slot_busy_requeued_as' then return jsonb_build_object('ok', true, 'already', q.last_answer->'slot_busy_requeued_as'); end if;  -- once per job
  if not exists (select 1 from pipeline.reader_jobs j where j.id = p_job and j.state = 'failed') then return jsonb_build_object('ok', false, 'code', 'JOB_NOT_FAILED'); end if;
  v_n := coalesce((q.body->>'slot_busy_retries')::int, 0) + 1;
  if v_n > v_max then
    update pipeline.reader_dispatch_queue set last_answer = coalesce(last_answer, '{}'::jsonb) || jsonb_build_object('slot_busy_requeue', 'limit', 'retries', v_n - 1) where job_id = p_job;
    return jsonb_build_object('ok', false, 'code', 'REQUEUE_LIMIT', 'retries', v_n - 1);
  end if;
  v_new := gen_random_uuid();
  -- every column of the earlier job's submission, manifest and item inputs is copied (no fixed column list: a column added later, such as typed
  -- requested_fields, is carried as it is); only the job id (and the row's own time) changes
  insert into pipeline.reader_submissions
  select (jsonb_populate_record(null::pipeline.reader_submissions, to_jsonb(s) || jsonb_build_object('job_id', v_new, 'submitted_at', now()))).*
    from pipeline.reader_submissions s where s.job_id = p_job;
  select to_jsonb(m) into v_m from pipeline.reader_job_manifests m where m.job_id = p_job;
  if v_m is not null then
    -- typed field intent (s1966 requested_fields, when present): each entry keeps its evidence, variant, course, year and fields and names the new job
    if jsonb_typeof(v_m->'requested_fields') = 'array' then
      v_m := jsonb_set(v_m, '{requested_fields}', coalesce((select jsonb_agg(case when jsonb_typeof(e) = 'object' then e || jsonb_build_object('job_id', v_new) else e end order by o)
                                                             from jsonb_array_elements(v_m->'requested_fields') with ordinality t(e, o)), '[]'::jsonb));
    end if;
    insert into pipeline.reader_job_manifests
    select (jsonb_populate_record(null::pipeline.reader_job_manifests, v_m || jsonb_build_object('job_id', v_new, 'created_at', now()))).*;
  end if;
  insert into pipeline.reader_item_inputs
  select (jsonb_populate_record(null::pipeline.reader_item_inputs, to_jsonb(i) || jsonb_build_object('job_id', v_new, 'recorded_at', now()))).*
    from pipeline.reader_item_inputs i where i.job_id = p_job
  on conflict (job_id, evidence_id) do nothing;
  insert into pipeline.reader_dispatch_queue (job_id, body)
  values (v_new, q.body || jsonb_build_object('job_id', v_new, 'slot_busy_retry_of', p_job, 'slot_busy_retries', v_n));
  update pipeline.reader_dispatch_queue set last_answer = coalesce(last_answer, '{}'::jsonb) || jsonb_build_object('slot_busy_requeued_as', v_new, 'retries', v_n) where job_id = p_job;
  return jsonb_build_object('ok', true, 'job', v_new, 'retries', v_n);
end $fn$;
revoke all on function security.reader_job_slot_busy_v1(uuid) from public, anon, authenticated;
comment on function security.reader_job_slot_busy_v1(uuid) is 'CF-247 s1971 ECB-1: a dispatch the reader gateway refused with 409 (slot busy) goes back to the existing dispatch queue as a new job (same items, settings, manifest and item inputs), at most reader.slot_busy_requeues_max times; the failed job keeps its receipt.';

create function public.svc_reader_job_slot_busy_v1(p_job uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.reader_job_slot_busy_v1(p_job);
end $fn$;
revoke all on function public.svc_reader_job_slot_busy_v1(uuid) from public, anon, authenticated;
grant execute on function public.svc_reader_job_slot_busy_v1(uuid) to service_role;
comment on function public.svc_reader_job_slot_busy_v1(uuid) is 'CF-247 s1971 ECB-1: service entry for ondemand-reader-callback on a gateway 409 (security.reader_job_slot_busy_v1).';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.reader_job_slot_busy_v1', 'L2 read', 'Reader', 'A slot-busy (409) reader dispatch goes back to the existing dispatch queue as a new job', 'active', '{}'::text[], 's1971 ECB-1', 'Platform Admin by name 16 Dec 2026 14:25')
on conflict do nothing;

do $h$
declare d text := replace(pg_get_functiondef('security.edge_invocations_harvest_v1(integer)'::regprocedure), chr(13), '');
        s_old constant text := $o$when r.got and r.status_code between 200 and 299 and r.content !~* '"ok"\s*:\s*false' then 'completed'$o$;
        s_new constant text := $n$when r.got and r.status_code between 200 and 299 and (r.content !~* '"ok"\s*:\s*false' or r.content ~ '"proof"\s*:\s*\{' or r.content ~ '"slot_busy_requeued"\s*:\s*true') then 'completed'  -- s1971 ECB-1: a status probe's answer (with its proof) or a slot-busy dispatch queued again is not a failure$n$;
begin
  if md5(pg_get_functiondef('security.edge_invocations_harvest_v1(integer)'::regprocedure)) <> '6edf9b5861e2edf85c69221cff9b1ba0' then raise exception 's1971: security.edge_invocations_harvest_v1 is not the reviewed body'; end if;
  if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's1971: harvest anchor not found once'; end if;
  execute replace(d, s_old, s_new);
end $h$;

-- read-back
do $rb$
begin
  if to_regprocedure('security.reader_job_slot_busy_v1(uuid)') is null or to_regprocedure('public.svc_reader_job_slot_busy_v1(uuid)') is null then raise exception 's1971 read-back: functions'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'reader.slot_busy_requeues_max') then raise exception 's1971 read-back: setting'; end if;
  if pg_get_functiondef('security.edge_invocations_harvest_v1(integer)'::regprocedure) !~ 's1971 ECB-1: a status probe' then raise exception 's1971 read-back: harvest'; end if;
end $rb$;
