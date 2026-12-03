-- CF-247 s1582 (S1-Build, 3 Dec 2026). A long reader container job keeps its slot past the claim's maximum lifetime (DR-1 finding: job bda9e97d
-- stopped at 1,700 of 2,000 when its resource claim reached mdg.lease_max_lifetime_seconds, 30 minutes, while it was heartbeating every chunk).
-- Replaces: public.svc_reader_job_heartbeat_v1 (renews the claim in place of letting it reach its maximum lifetime).
-- Retires: nothing.
--
--   The claim's maximum lifetime stops a holder that forgot to let go; a live job that heartbeats is not that. When a heartbeat finds the lease
--   capped by the maximum lifetime (less than one lease ahead), the job hands its slot to a fresh claim (same holder, a new generation) in the same
--   transaction and keeps running; reader_jobs.claim_renewals counts it. A lease that lapsed because heartbeats stopped is still stale and still
--   stops the job (the fence is unchanged). The kill switch still stops it.
-- No cron, job or switch. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure)) <> 'e791f478d707c35e6410b6ee357f3327' then
    raise exception 's1582 pre-check: svc_reader_job_heartbeat_v1 is not the expected definition'; end if;
end $pre$;

alter table pipeline.reader_jobs add column if not exists claim_renewals int not null default 0;
comment on column pipeline.reader_jobs.claim_renewals is 'CF-247 s1582: times a live job handed its slot to a fresh claim before the claim''s maximum lifetime (mdg.lease_max_lifetime_seconds).';

create or replace function public.svc_reader_job_heartbeat_v1(p_job uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare j pipeline.reader_jobs%rowtype; h jsonb; v_stop boolean; v_lease int; v_new jsonb; v_key text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into j from pipeline.reader_jobs r where r.id = p_job for update;
  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'stop', true, 'code', 'JOB_NOT_LIVE'); end if;
  v_stop := security.pipeline_num_v1('cloudflare_reader.on', 0) < 1;  -- the platform kill switch
  v_key := 'reader_job:' || p_job::text;
  v_lease := security.pipeline_num_v1('mdg.lease_seconds', 120)::int;
  h := security.mdg_resource_heartbeat_v1(v_key, (j.claim->>'claim_id')::uuid, (j.claim->>'generation')::bigint);
  if not coalesce((h->>'ok')::boolean, false) then v_stop := true;
  elsif not v_stop and (h->>'lease_until')::timestamptz < clock_timestamp() + make_interval(secs => v_lease - 1) then
    -- s1582: the lease is capped by the claim's maximum lifetime while the job is live: hand the slot to a fresh claim now
    perform security.mdg_resource_settle_v1(v_key, (j.claim->>'claim_id')::uuid, (j.claim->>'generation')::bigint, 'done', false);
    v_new := security.mdg_resource_claim_v1(v_key, 'physical_slot', coalesce(j.requested_by, 'ondemand'), null, null, 'ondemand', v_lease);
    if coalesce((v_new->>'claimed')::boolean, false) then
      update pipeline.reader_jobs set claim = v_new, claim_renewals = claim_renewals + 1 where id = p_job;
      h := h || jsonb_build_object('renewed', true, 'claim', v_new);
    else v_stop := true; h := h || jsonb_build_object('renewed', false, 'claim', v_new);
    end if;
  end if;
  update pipeline.reader_jobs set heartbeat_at = now(), state = case when v_stop then 'stopped' else state end, finished_at = case when v_stop then now() end where id = p_job;
  return jsonb_build_object('ok', not v_stop, 'stop', v_stop, 'claim', h);
end $fn$;
