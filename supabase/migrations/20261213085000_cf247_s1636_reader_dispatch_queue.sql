-- CF-247 s1636 (S2-Build, 5 Dec 2026; COORD-20261205-113, priority 1; lesson T6, queue instead of refuse; COORD-20261205-109 (4)).
--   Issue: six submissions from 12:04 to 12:51 (71e574dd, 6abab7de, d10921e7, 15287847, b4c2f9f2, 6ff7231c) and six of 11:39 sat "submitted" with no
--   reader job, though every slot was free from 12:57. Submit sent its dispatch once. While the 15 jobs of 11:40 held their slots, the open took the
--   no-slot refusal path, whose refused receipt read the whole evidence table (fixed by s1630); the open ran past the gateway's 8 s time-out, rolled
--   back, and the gateway answered GATE. Nothing ever sent the dispatch again.
--   (a) New table pipeline.reader_dispatch_queue: each submission's dispatch, kept until its reader job opens. Submit (public.svc_ondemand_submit_v1)
--       queues the dispatch instead of sending it once, then runs the dispatcher at once, so work starts straight away when a slot is free.
--   (b) New security.reader_dispatch_tick_v1(p_batch): oldest first, sends queued dispatches while reader slots are free (cloudflare_reader.slots less
--       the busy slots and the dispatches still waiting for their open), at most p_batch a run. It marks a dispatch opened (or refused) once its job
--       row exists, sends again a dispatch whose open has not arrived after reader.dispatch_wait_seconds, and after reader.dispatch_max_attempts
--       sends marks it failed for a person. Nothing is sent while the kill switch (cloudflare_reader.on) is off: the work waits, it is not refused.
--   (c) New job reader-dispatch, every minute: security.reader_dispatch_tick_v1(security.pipeline_num_v1('batch.reader_dispatch', 16)) (G1, G2).
--   (d) security.reader_job_open_v2: no free slot is no longer a refusal. Nothing is written (so the job can be opened later), the queued dispatch is
--       marked queued again, and the answer is state 'queued', refused 'HELD:NO_SLOT'. Every other refusal is as before (C47 receipt).
--   (e) public.svc_reader_job_heartbeat_v1 records why it stops a job in stopped_reason (kill switch, claim no longer held, claim renewal refused).
--       The 12 jobs stopped from 12:54:58 to 12:57:59 on 5 Dec were stopped here (claim renewal refused at the claim's lifetime), with no reason.
--   Effective on deploy (no shadow). Submissions already orphaned before this release are not re-sent (their dispatch was never kept); the pilots
--   resubmit them (COORD-20261205-112).
-- Replaces: public.svc_ondemand_submit_v1 (md5 9ef95a72ed40094291738464216736bd), security.reader_job_open_v2 (md5 2f542f1ccc0f5fdf52a70b4158a49596) and
--           public.svc_reader_job_heartbeat_v1 (md5 45d11975430a40fda6427876d5c13ec3), in place: exact replacements, each found once.
-- Retires: the one-shot submit dispatch (lost when its open failed); the HELD:NO_SLOT refused row (a terminal refusal for a passing busy moment).
-- New table pipeline.reader_dispatch_queue; new job reader-dispatch (catalogued); three settings. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) <> '9ef95a72ed40094291738464216736bd' then
    raise exception 's1636 pre-check: public.svc_ondemand_submit_v1'; end if;
  if md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)) <> '2f542f1ccc0f5fdf52a70b4158a49596' then
    raise exception 's1636 pre-check: security.reader_job_open_v2'; end if;
  if md5(pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure)) <> '45d11975430a40fda6427876d5c13ec3' then
    raise exception 's1636 pre-check: public.svc_reader_job_heartbeat_v1'; end if;
end $pre$;

create table if not exists pipeline.reader_dispatch_queue (
  job_id uuid primary key,
  body jsonb not null,
  state text not null default 'queued' check (state in ('queued', 'dispatched', 'opened', 'refused', 'failed')),
  attempts integer not null default 0,
  last_answer jsonb,
  queued_at timestamptz not null default now(),
  dispatched_at timestamptz,
  opened_at timestamptz
);
comment on table pipeline.reader_dispatch_queue is 'CF-247 s1636 (T6): each reader submission''s dispatch, kept and sent by security.reader_dispatch_tick_v1 when a reader slot is free, until its reader job opens';
create index if not exists reader_dispatch_queue_waiting_idx on pipeline.reader_dispatch_queue (queued_at, job_id) where state in ('queued', 'dispatched');
alter table pipeline.reader_dispatch_queue enable row level security;
revoke all on pipeline.reader_dispatch_queue from public, anon, authenticated;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.reader_dispatch', 'Reader dispatch: submissions sent a run', 'The reader-dispatch job sends at most this many queued submissions a run (never more than the free reader slots).',
   'number', to_jsonb(16), 1, 200, 'submissions', 3491, 'Job sizes', 'security.reader_dispatch_tick_v1, job reader-dispatch (s1636)', 'CF-247 s1636 (COORD-20261205-113)'),
  ('pipeline', 'reader.dispatch_wait_seconds', 'Reader dispatch: wait for the open before sending again', 'A sent submission whose reader job has not opened after this long is sent again.',
   'number', to_jsonb(120), 30, 3600, 'seconds', 3492, 'Job sizes', 'security.reader_dispatch_tick_v1 (s1636)', 'CF-247 s1636 (COORD-20261205-113)'),
  ('pipeline', 'reader.dispatch_max_attempts', 'Reader dispatch: sends before it is left for a person', 'A submission sent this many times without its reader job opening is marked failed and left for a person.',
   'number', to_jsonb(30), 1, 1000, 'sends', 3493, 'Job sizes', 'security.reader_dispatch_tick_v1 (s1636)', 'CF-247 s1636 (COORD-20261205-113)')
on conflict do nothing;

create or replace function security.reader_dispatch_tick_v1(p_batch integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_wait int := security.pipeline_num_v1('reader.dispatch_wait_seconds', 120)::int; v_max int := security.pipeline_num_v1('reader.dispatch_max_attempts', 30)::int;
        v_slots int; v_busy int; v_flight int; v_free int; v_sent int := 0; v_settled int := 0; v_again int := 0; r record;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtext('cf247 reader dispatch tick'));  -- one dispatcher run at a time
  -- a dispatch whose reader job exists is settled: opened (or refused, with the job's own C47 receipt)
  update pipeline.reader_dispatch_queue q set state = case when j.state = 'refused' then 'refused' else 'opened' end, opened_at = coalesce(q.opened_at, now()),
         last_answer = coalesce(q.last_answer, '{}'::jsonb) || jsonb_build_object('job_state', j.state, 'refused', j.refused)
    from pipeline.reader_jobs j where j.id = q.job_id and q.state in ('queued', 'dispatched');
  get diagnostics v_settled = row_count;
  -- a sent dispatch whose open has not arrived is sent again (its open failed or its answer was lost), until the send limit
  update pipeline.reader_dispatch_queue q set state = case when q.attempts >= v_max then 'failed' else 'queued' end
   where q.state = 'dispatched' and q.dispatched_at < now() - make_interval(secs => v_wait);
  get diagnostics v_again = row_count;
  if security.pipeline_num_v1('cloudflare_reader.on', 0) < 1 then  -- the kill switch: the work waits, it is not refused
    return jsonb_build_object('ok', true, 'off', true, 'settled', v_settled, 'requeued', v_again, 'sent', 0);
  end if;
  v_slots := greatest(1, least(security.pipeline_num_v1('cloudflare_reader.slots', 16)::int, 16));  -- fixed: the gateway lists 16 slots
  select count(distinct b.slot) into v_busy from security.reader_slot_busy_v1() b
   where b.slot in (select 'reader-' || lpad(s::text, 2, '0') from generate_series(1, v_slots) s);
  select count(*) into v_flight from pipeline.reader_dispatch_queue q where q.state = 'dispatched';
  v_free := greatest(v_slots - v_busy - v_flight, 0);
  for r in select q.job_id, q.body from pipeline.reader_dispatch_queue q where q.state = 'queued'
            order by q.queued_at, q.job_id limit least(v_free, greatest(coalesce(p_batch, 0), 0)) for update skip locked loop
    perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', r.body);
    update pipeline.reader_dispatch_queue set state = 'dispatched', attempts = attempts + 1, dispatched_at = now() where job_id = r.job_id;
    v_sent := v_sent + 1;
  end loop;
  return jsonb_build_object('ok', true, 'slots', v_slots, 'busy', v_busy, 'in_flight', v_flight, 'free', v_free, 'sent', v_sent, 'settled', v_settled, 'requeued', v_again,
                            'waiting', (select count(*) from pipeline.reader_dispatch_queue q where q.state = 'queued'));
end $function$;
comment on function security.reader_dispatch_tick_v1(integer) is
  'CF-247 s1636 (T6): sends queued reader submissions oldest first while reader slots are free (at most p_batch a run); settles, re-sends and gives up as its settings say';
revoke all on function security.reader_dispatch_tick_v1(integer) from public, anon, authenticated;

do $s1636$
declare d text; o text;
begin
  -- (a) submit queues its dispatch, then runs the dispatcher
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  o := $o$    perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', p_route, 'evidence_ids', to_jsonb(v_chunk),
      'settings', v_settings, 'reader_version', v_ver, 'requested_by', 'ondemand-submit', 'reason', p_reason));$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1636: submit dispatch not found once'; end if;
  d := replace(d, o, $n$    -- s1636 (T6): the dispatch is kept and sent by security.reader_dispatch_tick_v1 when a reader slot is free (at once below, or by the job reader-dispatch)
    insert into pipeline.reader_dispatch_queue (job_id, body)
    values (v_job, jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', p_route, 'evidence_ids', to_jsonb(v_chunk),
      'settings', v_settings, 'reader_version', v_ver, 'requested_by', 'ondemand-submit', 'reason', p_reason))
    on conflict (job_id) do nothing;$n$);
  o := $o$  return jsonb_build_object('jobs', v_jobs, 'items',$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1636: submit return not found once'; end if;
  d := replace(d, o, $n$  perform security.reader_dispatch_tick_v1(security.pipeline_num_v1('batch.reader_dispatch', 16)::int);  -- s1636: free slots take the work at once
  return jsonb_build_object('jobs', v_jobs, 'items',$n$);
  execute d;

  -- (d) open: no free slot writes nothing and answers queued
  d := pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure);
  o := $o$    if v_slot is null then v_why := 'HELD:NO_SLOT'; end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1636: open no-slot branch not found once'; end if;
  d := replace(d, o, $n$    if v_slot is null then
      -- s1636 (T6): no free slot is not a refusal. Nothing is written, so the job can still be opened; its queued dispatch waits for the next run
      update pipeline.reader_dispatch_queue set state = 'queued', last_answer = jsonb_build_object('refused', 'HELD:NO_SLOT', 'at', now()) where job_id = v_id;
      return jsonb_build_object('job_id', v_id, 'state', 'queued', 'refused', 'HELD:NO_SLOT', 'slot', null, 'claim', null, 'estimated_usd', 0);
    end if;$n$);
  execute d;

  -- (e) heartbeat: the reason it stops a job
  d := pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure);
  o := $o$  update pipeline.reader_jobs set heartbeat_at = now(), state = case when v_stop then 'stopped' else state end, finished_at = case when v_stop then now() end where id = p_job;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1636: heartbeat update not found once'; end if;
  d := replace(d, o, $n$  update pipeline.reader_jobs set heartbeat_at = now(), state = case when v_stop then 'stopped' else state end, finished_at = case when v_stop then now() end,
         -- s1636: why the heartbeat stopped the job
         stopped_reason = case when not v_stop then stopped_reason
                               when security.pipeline_num_v1('cloudflare_reader.on', 0) < 1 then 'heartbeat: the platform kill switch is off'
                               when not coalesce((h->>'ok')::boolean, false) then left('heartbeat: the worker claim is no longer held (' || coalesce(h->>'code', h->>'reason', 'no code') || ')', 300)
                               else left('heartbeat: the claim renewal was refused (' || coalesce(v_new->>'code', v_new->>'reason', 'no code') || ')', 300) end
   where id = p_job;$n$);
  execute d;
end $s1636$;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('reader-dispatch', 'Platform upkeep', 14, 'Reader dispatch', 'Every minute: sends queued reader submissions, oldest first, while reader slots are free (batch.reader_dispatch a run); re-sends one whose job has not opened after reader.dispatch_wait_seconds, and leaves one for a person after reader.dispatch_max_attempts sends.', 6, true, null)
on conflict (jobname) do nothing;
select cron.schedule('reader-dispatch', '* * * * *', $cmd$select security.reader_dispatch_tick_v1(security.pipeline_num_v1('batch.reader_dispatch', 16)::int);$cmd$);
