-- CF-247 s1977 Engine-ContainerExecutionBoundary ECB-1 follow-up (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; COORD-S1 #3354 §1, 23:25).
-- What went wrong (S1-Build #3353): s1971 re-queued every gateway 409 as "no free slot". The 97 jobs re-queued after its release, and the 126 failures
--   of 16 Dec, were refused with 409 BUILD_MISMATCH: they pin reader build 8932310b5ecc after "@" in their reader version, and the gateway runs another
--   build. Each retry copied the old pin, so each was refused again (up to reader.slot_busy_requeues_max times). Nothing was read or written.
-- Change:
--   1. ondemand-reader-callback v1.5.5 re-queues a 409 only when the gateway's answer is SLOT_BUSY. BUILD_MISMATCH (and any other refusal) is a
--      terminal failure of the job, kept with its receipt, never re-queued as busy.
--   2. security.reader_job_slot_busy_v1: a retry never keeps the old pin. A reader version that pins a build ("…@<12 hex>") is pinned again to the build
--      current at re-queue: the newest build a finished reader job of the same route reported (as public.svc_ondemand_submit_v1 finds it); with none
--      known the pin is dropped. The submission, the manifest and the dispatch body carry the same new reader version; requested_fields stay as s1971.
-- Not changed: the queue, the tick, the limits, the gate, the container, the writers. No new cron, job, queue, setting or spend.
-- G1: no job. G2: no operational value. G3: no consumer object. No catalogue value.
-- Replaces: security.reader_job_slot_busy_v1(uuid) (live md5 248f36d2e326f24dc64987127e85fd57; guarded text edits)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the replaced function

do $e$
declare d text := replace(pg_get_functiondef('security.reader_job_slot_busy_v1(uuid)'::regprocedure), chr(13), '');
        pairs text[][] := array[
  [$o$declare q pipeline.reader_dispatch_queue%rowtype; v_new uuid; v_n int; v_m jsonb; v_max int := security.pipeline_num_v1('reader.slot_busy_requeues_max', 20)::int;$o$,
   $n$declare q pipeline.reader_dispatch_queue%rowtype; v_new uuid; v_n int; v_m jsonb; v_max int := security.pipeline_num_v1('reader.slot_busy_requeues_max', 20)::int;
        v_rv text; v_cur text;  -- s1977: the reader version of the retry$n$],
  [$o$  v_new := gen_random_uuid();
$o$,
   $n$  v_new := gen_random_uuid();
  -- s1977 (COORD-S1 #3354): a retry never keeps the old pin. A pinned reader version is pinned to the build current now (the newest build a finished
  -- job of this route reported, as public.svc_ondemand_submit_v1 finds it); with none known the pin is dropped; an unpinned one is unchanged
  v_rv := q.body->>'reader_version';
  if v_rv ~ '@[0-9a-f]{12}$' then
    select j.reader_build into v_cur from pipeline.reader_jobs j
     where j.route = q.body->>'route' and j.slot <> '-' and j.reader_build ~ '^[0-9a-f]{12}$' and j.items_done > coalesce(j.items_reused, 0)
     order by j.created_at desc limit 1;
    v_rv := regexp_replace(v_rv, '@[0-9a-f]{12}$', coalesce('@' || v_cur, ''));
  end if;
$n$],
  [$o$to_jsonb(s) || jsonb_build_object('job_id', v_new, 'submitted_at', now())$o$,
   $n$to_jsonb(s) || jsonb_build_object('job_id', v_new, 'submitted_at', now()) || case when v_rv is not null then jsonb_build_object('reader_version', v_rv) else '{}'::jsonb end$n$],
  [$o$v_m || jsonb_build_object('job_id', v_new, 'created_at', now())$o$,
   $n$v_m || jsonb_build_object('job_id', v_new, 'created_at', now()) || case when v_rv is not null then jsonb_build_object('reader_version', v_rv) else '{}'::jsonb end$n$],
  [$o$q.body || jsonb_build_object('job_id', v_new, 'slot_busy_retry_of', p_job, 'slot_busy_retries', v_n)$o$,
   $n$q.body || jsonb_build_object('job_id', v_new, 'slot_busy_retry_of', p_job, 'slot_busy_retries', v_n) || case when v_rv is not null then jsonb_build_object('reader_version', v_rv) else '{}'::jsonb end$n$],
  [$o$return jsonb_build_object('ok', true, 'job', v_new, 'retries', v_n);$o$,
   $n$return jsonb_build_object('ok', true, 'job', v_new, 'retries', v_n, 'reader_version', v_rv);$n$]];
        i int;
begin
  if md5(pg_get_functiondef('security.reader_job_slot_busy_v1(uuid)'::regprocedure)) <> '248f36d2e326f24dc64987127e85fd57' then raise exception 's1977: security.reader_job_slot_busy_v1 is not the reviewed body'; end if;
  for i in 1 .. array_length(pairs, 1) loop
    if (length(d) - length(replace(d, pairs[i][1], ''))) / length(pairs[i][1]) <> 1 then raise exception 's1977: edit % not found once', i; end if;
    d := replace(d, pairs[i][1], pairs[i][2]);
  end loop;
  execute d;
end $e$;

-- read-back
do $rb$
begin
  if pg_get_functiondef('security.reader_job_slot_busy_v1(uuid)'::regprocedure) !~ 's1977 \(COORD-S1 #3354\): a retry never keeps the old pin' then raise exception 's1977 read-back: re-pin missing'; end if;
end $rb$;
