-- CF-247 s1580 (S1-Build, 3 Dec 2026). DR-1 Step 1 proof and case C36: a forced restart of a running reader container job (Platform Admin direction
-- 16:21 AEDT: "Force-restart the job mid-run and show it resumes without repeating items").
-- Replaces: nothing (a new entry point and a counter).
-- Retires: nothing.
--
--   A release does not restart a busy Durable Object (its alarm keeps the instance), so a release is not a forced restart. public.svc_reader_job_restart_v1
--   asks the gateway, through ondemand-reader-callback (one-time nonce, signed like a status read), to destroy the slot's container and reset its
--   Durable Object instance, as a crash would. The checkpoint and alarm are in Durable Object storage, so the job resumes from the next due item;
--   pipeline.reader_jobs.restarts counts each forced restart beside items_repeated (0 repeats proves no item was written twice; a re-sent item is
--   counted, never written twice).
-- No cron, job or switch. Nothing dropped or deleted.

alter table pipeline.reader_jobs add column if not exists restarts int not null default 0;
comment on column pipeline.reader_jobs.restarts is 'CF-247 s1580: forced restarts asked for this job (svc_reader_job_restart_v1); with items_repeated it proves resume without repeats (C36).';

create or replace function public.svc_reader_job_restart_v1(p_job uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare j pipeline.reader_jobs%rowtype; v_req bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into j from pipeline.reader_jobs r where r.id = p_job for update;
  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'code', 'JOB_NOT_LIVE'); end if;
  update pipeline.reader_jobs set restarts = restarts + 1 where id = p_job;
  v_req := pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'restart', 'job_id', p_job, 'slot', j.slot, 'reason', p_reason));
  return jsonb_build_object('ok', true, 'job_id', p_job, 'slot', j.slot, 'items_done_before', j.items_done, 'request_id', v_req);
end $fn$;
revoke all on function public.svc_reader_job_restart_v1(uuid, text) from public, anon, authenticated;
grant execute on function public.svc_reader_job_restart_v1(uuid, text) to service_role;
comment on function public.svc_reader_job_restart_v1(uuid, text) is 'CF-247 s1580 (DR-1, C36): force a restart of a running container job''s slot (container destroyed, instance reset); the job resumes from its checkpoint.';
