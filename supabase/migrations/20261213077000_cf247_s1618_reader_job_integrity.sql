-- CF-247 s1618 (S2-Build, 5 Dec 2026 overnight, Chat A; COORD-20261204-119 item (3), PR-A): reader job integrity, complete receipts.
--   Found in the code (4 Dec): public.svc_reader_job_results_v1 counts every first result in items_done (ok or not) and its failures in items_failed,
--   adds a result another job already stored to items_done but never to items_failed, and accepts any evidence id for a live job. The container reports
--   an item whose delivery failed three times as failed (DELIVERY_LOST), best effort, and then finishes the job with ok true; public.svc_reader_job_finish_v1
--   marks it done without comparing results with items_total. So a job could close done with items that have no receipt (4 Dec, 3 days: fields_v1 2 of
--   102 done jobs short by 191 items; description_v1 2 of 15 short by 61).
--   (a) svc_reader_job_results_v1: an evidence id that is not in the job's input manifest (pipeline.reader_job_manifests) is refused (not recorded, not
--       acknowledged; counted as foreign); a reused result that is not ok counts as a failure.
--   (b) svc_reader_job_finish_v1: every dispatched item (manifest item with a stored copy) that holds no result is recorded as a failed item with receipt
--       'missing', and items_done, items_failed and the new items_missing are taken from the item rows, so results plus recorded failures equal items_total.
--       Repeating a finish changes nothing.
--   (c) pipeline.reader_job_receipts_v1: per job, results ok, results failed, recorded missing, unaccounted and complete (rows = items_total).
-- Replaces: public.svc_reader_job_results_v1 (md5 72fdc7e7…) and public.svc_reader_job_finish_v1 (md5 8da15c2c…), in place: exact replacements, each found once.
-- Retires: counting a job's items from callback increments alone; closing a job done with items that have no receipt.
-- No cron, job or setting. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_reader_job_results_v1(uuid,jsonb)'::regprocedure)) <> '72fdc7e7bdbca3270d9b7d3be807d2a8' then
    raise exception 's1618 pre-check: public.svc_reader_job_results_v1'; end if;
  if md5(pg_get_functiondef('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure)) <> '8da15c2c8c43e46fe03a0539f451abf8' then
    raise exception 's1618 pre-check: public.svc_reader_job_finish_v1'; end if;
end $pre$;

alter table pipeline.reader_job_items add column if not exists receipt text not null default 'result' check (receipt in ('result', 'missing'));
comment on column pipeline.reader_job_items.receipt is 'CF-247 s1618: result (the container returned it) or missing (no result by the job''s finish; recorded as failed)';
alter table pipeline.reader_jobs add column if not exists items_missing integer not null default 0;
comment on column pipeline.reader_jobs.items_missing is 'CF-247 s1618: dispatched items with no result at finish (recorded as failed) plus any shortfall against items_total';

do $s1618$
declare d text; o text; n text;
begin
  -- (a) results
  d := pg_get_functiondef('public.svc_reader_job_results_v1(uuid,jsonb)'::regprocedure);
  o := $o$        v_acks jsonb := '[]'::jsonb; v_link int;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results declare not found once'; end if;
  d := replace(d, o, $n$        v_acks jsonb := '[]'::jsonb; v_link int; v_items jsonb; v_foreign int := 0;$n$);
  o := $o$  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'stop', true, 'code', 'JOB_NOT_LIVE'); end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results live check not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1618: the job's input manifest, when it has one: only its evidence is recorded
  select jsonb_object_agg(e->>'evidence_id', true) into v_items
    from pipeline.reader_job_manifests m cross join jsonb_array_elements(m.items) e where m.job_id = p_job;$n$);
  o := $o$    if coalesce(x->>'evidence_id', '') !~ '^[0-9a-f-]{36}$' then continue; end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results id check not found once'; end if;
  d := replace(d, o, o || $n$
    if v_items is not null and not (v_items ? (x->>'evidence_id')) then v_foreign := v_foreign + 1; continue; end if;  -- s1618: not this job's item$n$);
  o := $o$      if v_link > 0 then v_reuse := v_reuse + 1;  -- another job stored this identical read$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results reuse branch not found once'; end if;
  d := replace(d, o, o || $n$
        if coalesce(x->>'status', 'failed') <> 'ok' then v_fail := v_fail + 1; end if;  -- s1618: a reused failure is a failure$n$);
  o := $o$'repeated', v_dup, 'acked', v_acks);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results return not found once'; end if;
  d := replace(d, o, $n$'repeated', v_dup, 'foreign', v_foreign, 'acked', v_acks);$n$);
  execute d;

  -- (b) finish
  d := pg_get_functiondef('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure);
  o := $o$declare j pipeline.reader_jobs%rowtype; r jsonb;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: finish declare not found once'; end if;
  d := replace(d, o, $n$declare j pipeline.reader_jobs%rowtype; r jsonb; v_rows int; v_failed int; v_missing int;$n$);
  o := $o$  if j.id is null then return jsonb_build_object('ok', false, 'code', 'NOT_FOUND'); end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: finish not-found check not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1618: a complete receipt. Every dispatched item (a manifest item with a stored copy) with no result is recorded as failed (receipt missing);
  -- the counts are taken from the item rows, so results plus recorded failures equal items_total, and a repeated finish changes nothing
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  select p_job, ev.id, j.route, 'none', 'new', 'failed', 'missing'
    from pipeline.reader_job_manifests m cross join jsonb_array_elements(m.items) e
    join pipeline.evidence_artifacts ev on ev.id::text = e->>'evidence_id' and ev.storage_path is not null and ev.content_hash ~ '^[0-9a-f]{64}$'
   where m.job_id = p_job
  on conflict (job_id, evidence_id) do nothing;
  select count(*), count(*) filter (where i.status <> 'ok'), count(*) filter (where i.receipt = 'missing')
    into v_rows, v_failed, v_missing from pipeline.reader_job_items i where i.job_id = p_job;
  update pipeline.reader_jobs set items_done = v_rows, items_failed = v_failed, items_missing = v_missing + greatest(j.items_total - v_rows, 0) where id = p_job;$n$);
  o := $o$'items', j.items_total, 'done', j.items_done, 'failed', j.items_failed)$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: finish run counts not found once'; end if;
  d := replace(d, o, $n$'items', j.items_total, 'done', v_rows, 'failed', v_failed, 'missing', v_missing)$n$);
  o := $o$  return jsonb_build_object('ok', true, 'settle', r);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: finish return not found once'; end if;
  d := replace(d, o, $n$  return jsonb_build_object('ok', true, 'settle', r, 'items', j.items_total, 'results', v_rows - v_missing, 'failed', v_failed, 'missing', v_missing,
                            'unaccounted', greatest(j.items_total - v_rows, 0), 'complete', v_rows = j.items_total);$n$);
  execute d;
end $s1618$;

create view pipeline.reader_job_receipts_v1 with (security_invoker = true) as
select j.id job_id, j.route, j.state, j.items_total,
       count(i.job_id) filter (where i.receipt = 'result' and i.status = 'ok') results_ok,
       count(i.job_id) filter (where i.receipt = 'result' and i.status <> 'ok') results_failed,
       count(i.job_id) filter (where i.receipt = 'missing') recorded_missing,
       greatest(j.items_total - count(i.job_id), 0) unaccounted,
       count(i.job_id) = j.items_total complete
  from pipeline.reader_jobs j left join pipeline.reader_job_items i on i.job_id = j.id
 group by j.id;
comment on view pipeline.reader_job_receipts_v1 is 'CF-247 s1618: a reader job''s receipt: results ok and failed, items recorded missing at finish, unaccounted, complete when rows = items_total';
revoke all on pipeline.reader_job_receipts_v1 from public, anon, authenticated;
grant select on pipeline.reader_job_receipts_v1 to service_role;
