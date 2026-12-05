-- CF-247 s1630 (S2-Build, 5 Dec 2026; COORD-20261205-096, first priority): reader jobs stopped closing.
--   Cause: public.svc_reader_job_finish_v1 (s1618, PR-A) joins the job manifest to pipeline.evidence_artifacts on ev.id::text = e->>'evidence_id'.
--   The cast keeps the primary key index out, so every finish reads the whole evidence table (262,082 rows, 607 MB on 5 Dec 2026). A finish took
--   26.7 s (rolled-back probe as service_role); the API gateway's authenticator role cancels a statement after 8 s, so every finish since the
--   table grew answered HTTP 500 and the 15 fields_v1 jobs of 11:40 stayed running with all their results held, keeping their slots.
--   Fix: the join compares uuids, ev.id = (e->>'evidence_id')::uuid, guarded by the lowercase canonical uuid pattern. ev.id::text is always the
--   lowercase canonical form, so exactly the same manifest entries match as before, and a malformed entry still matches nothing (no cast error).
--   The same join in security.reader_job_refused_receipt_v1 (s1619, C47) gets the same fix.
--   The stuck jobs need no data change: their Durable Objects keep sending finish, which completes once this is live.
-- Replaces: public.svc_reader_job_finish_v1 (md5 c65a7e2da39673708ecb8f66e526c5d3) and security.reader_job_refused_receipt_v1
--           (md5 b480420741e18879025d04d03285c976), in place: one exact replacement each, found once.
-- Retires: the text-cast evidence join (a full read of pipeline.evidence_artifacts on every finish and refused receipt).
-- No table, setting, cron, job or edge function. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure)) <> 'c65a7e2da39673708ecb8f66e526c5d3' then
    raise exception 's1630 pre-check: public.svc_reader_job_finish_v1 is not the expected definition'; end if;
  if md5(pg_get_functiondef('security.reader_job_refused_receipt_v1(uuid)'::regprocedure)) <> 'b480420741e18879025d04d03285c976' then
    raise exception 's1630 pre-check: security.reader_job_refused_receipt_v1 is not the expected definition'; end if;
end $pre$;

do $s1630$
declare f text; d text;
        o constant text := $o$join pipeline.evidence_artifacts ev on ev.id::text = e->>'evidence_id' and$o$;
        n constant text := $n$join pipeline.evidence_artifacts ev on ev.id = (case when e->>'evidence_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (e->>'evidence_id')::uuid end) and$n$;
begin
  foreach f in array array['public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)', 'security.reader_job_refused_receipt_v1(uuid)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1630: the evidence join was not found exactly once in %', f; end if;
    execute replace(d, o, n);
  end loop;
end $s1630$;
