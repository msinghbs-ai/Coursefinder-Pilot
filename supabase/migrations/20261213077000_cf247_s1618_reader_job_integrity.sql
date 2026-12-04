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
--       A job closes done only when results plus recorded failures equal items_total; otherwise it closes failed. A closed job keeps its state,
--       time and run row: repeating a finish changes nothing.
--   (c) pipeline.reader_job_receipts_v1: per job, results ok, results failed, recorded missing, unaccounted and complete (rows = items_total), plus
--       results unfenced and claim refusals.
--   (d) Ruling C43 (COORD-20261205-011 (3)), claim fencing. The dispatch puts the job's claim (claim_id, generation) in the manifest; the container sends
--       its current claim with every callback and takes the renewed claim from each heartbeat answer (public.svc_reader_job_heartbeat_v1 now names it);
--       ondemand-reader-callback copies the callback's claim onto each result. svc_reader_job_results_v1 refuses a result whose claim differs from the
--       job's current claim with a typed reason (CLAIM_STALE, CLAIM_WRONG_GENERATION, CLAIM_RECLAIMED, CLAIM_MALFORMED): it is not recorded, not
--       acknowledged, changes no earlier result and does not count as a heartbeat; each refusal is logged in pipeline.reader_job_fence_refusals.
--       Until a container build that sends the claim is the intended build, a result with no claim is recorded as before and counted as unfenced
--       (reader_job_items.fenced false), never as fenced.
-- Replaces: public.svc_reader_job_results_v1 (md5 72fdc7e7…), public.svc_reader_job_finish_v1 (md5 8da15c2c…) and public.svc_reader_job_heartbeat_v1
--   (md5 3af68537…), in place: exact replacements, each found once.
-- Retires: counting a job's items from callback increments alone; closing a job done with items that have no receipt; accepting a result callback
--   without regard to the job's current claim.
-- No cron, job or setting. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_reader_job_results_v1(uuid,jsonb)'::regprocedure)) <> '72fdc7e7bdbca3270d9b7d3be807d2a8' then
    raise exception 's1618 pre-check: public.svc_reader_job_results_v1'; end if;
  if md5(pg_get_functiondef('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure)) <> '8da15c2c8c43e46fe03a0539f451abf8' then
    raise exception 's1618 pre-check: public.svc_reader_job_finish_v1'; end if;
  if md5(pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure)) <> '3af685373f6fee88864fac20b8178f13' then
    raise exception 's1618 pre-check: public.svc_reader_job_heartbeat_v1'; end if;
end $pre$;

alter table pipeline.reader_job_items add column if not exists receipt text not null default 'result' check (receipt in ('result', 'missing'));
comment on column pipeline.reader_job_items.receipt is 'CF-247 s1618: result (the container returned it) or missing (no result by the job''s finish; recorded as failed)';
alter table pipeline.reader_jobs add column if not exists items_missing integer not null default 0;
comment on column pipeline.reader_jobs.items_missing is 'CF-247 s1618: dispatched items with no result at finish (recorded as failed) plus any shortfall against items_total';
-- (d) C43 claim fencing
alter table pipeline.reader_job_items add column if not exists fenced boolean;
comment on column pipeline.reader_job_items.fenced is 'CF-247 s1618 (C43): true when the result carried the job''s current claim, false when it carried none (unfenced), null for an item recorded missing at finish';
alter table pipeline.reader_jobs add column if not exists claim_refused integer not null default 0;
comment on column pipeline.reader_jobs.claim_refused is 'CF-247 s1618 (C43): results refused because their claim differed from the job''s current claim';
create table if not exists pipeline.reader_job_fence_refusals (
  id bigint generated always as identity primary key,
  job_id uuid not null,
  evidence_id uuid not null,
  reason text not null check (reason in ('CLAIM_STALE', 'CLAIM_WRONG_GENERATION', 'CLAIM_RECLAIMED', 'CLAIM_MALFORMED')),
  sent jsonb,
  current jsonb,
  refused_at timestamptz not null default now()
);
comment on table pipeline.reader_job_fence_refusals is 'CF-247 s1618 (C43): one row per reader result refused because its claim differed from the job''s current claim (what it sent, the claim then current, why)';
create index if not exists reader_job_fence_refusals_job_idx on pipeline.reader_job_fence_refusals (job_id);
alter table pipeline.reader_job_fence_refusals enable row level security;
revoke all on pipeline.reader_job_fence_refusals from public, anon, authenticated;
grant select, insert on pipeline.reader_job_fence_refusals to service_role;

do $s1618$
declare d text; o text; n text;
begin
  -- (a) results
  d := pg_get_functiondef('public.svc_reader_job_results_v1(uuid,jsonb)'::regprocedure);
  o := $o$        v_acks jsonb := '[]'::jsonb; v_link int;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results declare not found once'; end if;
  d := replace(d, o, $n$        v_acks jsonb := '[]'::jsonb; v_link int; v_items jsonb; v_foreign int := 0;
        v_claim jsonb; v_cur_id text; v_cur_gen bigint; v_live boolean; v_why text; v_fenced boolean; v_unfenced int := 0; v_refused int := 0;
        v_refusals jsonb := '[]'::jsonb;$n$);
  o := $o$  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'stop', true, 'code', 'JOB_NOT_LIVE'); end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results live check not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1618: the job's input manifest, when it has one: only its evidence is recorded
  select jsonb_object_agg(e->>'evidence_id', true) into v_items
    from pipeline.reader_job_manifests m cross join jsonb_array_elements(m.items) e where m.job_id = p_job;
  -- s1618 (C43): the job's current claim, and whether its worker claim is still the active one for this job
  v_cur_id := j.claim->>'claim_id';
  v_cur_gen := case when coalesce(j.claim->>'generation', '') ~ '^[0-9]{1,18}$' then (j.claim->>'generation')::bigint end;
  v_live := exists (select 1 from pipeline.work_resource_claims c where c.resource_key = 'reader_job:' || p_job::text and c.state = 'active'
                       and c.claim_id::text = v_cur_id and c.generation = v_cur_gen);$n$);
  o := $o$    if coalesce(x->>'evidence_id', '') !~ '^[0-9a-f-]{36}$' then continue; end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results id check not found once'; end if;
  d := replace(d, o, o || $n$
    if v_items is not null and not (v_items ? (x->>'evidence_id')) then v_foreign := v_foreign + 1; continue; end if;  -- s1618: not this job's item
    -- s1618 (C43): claim fencing. A result that carries a claim must carry the job's current one; one that carries none is unfenced (counted, kept)
    v_claim := x->'claim';
    if v_claim is null or jsonb_typeof(v_claim) <> 'object' or v_cur_id is null then
      v_fenced := false; v_unfenced := v_unfenced + 1;
    else
      v_why := case
        when coalesce(v_claim->>'claim_id', '') !~ '^[0-9a-f-]{36}$' or coalesce(v_claim->>'generation', '') !~ '^[0-9]{1,18}$' then 'CLAIM_MALFORMED'
        when not v_live then 'CLAIM_RECLAIMED'
        when v_claim->>'claim_id' = v_cur_id and (v_claim->>'generation')::bigint <> v_cur_gen then 'CLAIM_WRONG_GENERATION'
        when v_claim->>'claim_id' <> v_cur_id and (v_claim->>'generation')::bigint < v_cur_gen then 'CLAIM_STALE'
        when v_claim->>'claim_id' <> v_cur_id then 'CLAIM_RECLAIMED'
      end;
      if v_why is not null then
        v_refused := v_refused + 1;
        v_refusals := v_refusals || jsonb_build_object('evidence_id', x->>'evidence_id', 'reason', v_why);
        insert into pipeline.reader_job_fence_refusals (job_id, evidence_id, reason, sent, current)
        values (p_job, (x->>'evidence_id')::uuid, v_why, v_claim, jsonb_build_object('claim_id', v_cur_id, 'generation', v_cur_gen, 'live', v_live));
        continue;  -- not recorded, not acknowledged; nothing already recorded changes
      end if;
      v_fenced := true;
    end if;$n$);
  o := $o$      if v_link > 0 then v_reuse := v_reuse + 1;  -- another job stored this identical read$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results reuse branch not found once'; end if;
  d := replace(d, o, o || $n$
        if coalesce(x->>'status', 'failed') <> 'ok' then v_fail := v_fail + 1; end if;  -- s1618: a reused failure is a failure$n$);
  o := $o$'repeated', v_dup, 'acked', v_acks);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results return not found once'; end if;
  d := replace(d, o, $n$'repeated', v_dup, 'foreign', v_foreign, 'unfenced', v_unfenced, 'claim_refused', v_refused, 'refusals', v_refusals, 'acked', v_acks);$n$);
  o := $o$outcome, status)
      values (p_job, (x->>'evidence_id')::uuid, j.route, v_label, 'new', coalesce(x->>'status', 'failed'))$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results new item not found once'; end if;
  d := replace(d, o, $n$outcome, status, fenced)
      values (p_job, (x->>'evidence_id')::uuid, j.route, v_label, 'new', coalesce(x->>'status', 'failed'), v_fenced)$n$);
  o := $o$outcome, status)
      values (p_job, (x->>'evidence_id')::uuid, j.route, v_label, 'reused', coalesce(x->>'status', 'failed'))$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results reused item not found once'; end if;
  d := replace(d, o, $n$outcome, status, fenced)
      values (p_job, (x->>'evidence_id')::uuid, j.route, v_label, 'reused', coalesce(x->>'status', 'failed'), v_fenced)$n$);
  -- a refused result is not a heartbeat: the job's state and heartbeat move only when something was accepted
  o := $o$update pipeline.reader_jobs set state = 'running', items_done$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results state update not found once'; end if;
  d := replace(d, o, $n$update pipeline.reader_jobs set state = case when v_new + v_reuse + v_dup > 0 then 'running' else state end, items_done$n$);
  o := $o$items_repeated = items_repeated + v_dup, heartbeat_at = now(),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: results heartbeat update not found once'; end if;
  d := replace(d, o, $n$items_repeated = items_repeated + v_dup, claim_refused = claim_refused + v_refused,
         heartbeat_at = case when v_new + v_reuse + v_dup > 0 then now() else heartbeat_at end,$n$);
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
  -- a job closes done only when every item has a receipt (results plus recorded failures = items_total), otherwise failed; a closed job keeps its
  -- state, time and finish, and its run row is written once, so repeating a finish changes nothing
  o := $o$when p_ok then 'done' else 'failed' end, wall_ms = p_wall_ms, finished_at = now(),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: finish state not found once'; end if;
  d := replace(d, o, $n$when state in ('done', 'failed') then state when p_ok and v_rows >= j.items_total then 'done' else 'failed' end,
         wall_ms = coalesce(wall_ms, p_wall_ms), finished_at = coalesce(finished_at, now()),$n$);
  o := $o$   where exists (select 1 from pipeline.reader_job_item_results x where x.job_id = p_job);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: finish run row not found once'; end if;
  d := replace(d, o, $n$   where exists (select 1 from pipeline.reader_job_item_results x where x.job_id = p_job)
     and not exists (select 1 from pipeline.cloudflare_reader_runs x where x.result->>'job_id' = p_job::text);$n$);
  o := $o$  return jsonb_build_object('ok', true, 'settle', r);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: finish return not found once'; end if;
  d := replace(d, o, $n$  return jsonb_build_object('ok', true, 'settle', r, 'items', j.items_total, 'results', v_rows - v_missing, 'failed', v_failed, 'missing', v_missing,
                            'unaccounted', greatest(j.items_total - v_rows, 0), 'complete', v_rows = j.items_total);$n$);
  execute d;

  -- (d) heartbeat: a live job's answer names its current claim, renewed or not, so the container sends the claim the results check expects
  d := pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure);
  o := $o$  return jsonb_build_object('ok', not v_stop, 'stop', v_stop, 'claim', h);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1618: heartbeat return not found once'; end if;
  d := replace(d, o, $n$  return jsonb_build_object('ok', not v_stop, 'stop', v_stop, 'claim', h,
    'current', case when not v_stop then (select jsonb_build_object('claim_id', r.claim->>'claim_id', 'generation', (r.claim->>'generation')::bigint)
                                            from pipeline.reader_jobs r where r.id = p_job) end);  -- s1618 (C43)$n$);
  execute d;
end $s1618$;

create view pipeline.reader_job_receipts_v1 with (security_invoker = true) as
select j.id job_id, j.route, j.state, j.items_total,
       count(i.job_id) filter (where i.receipt = 'result' and i.status = 'ok') results_ok,
       count(i.job_id) filter (where i.receipt = 'result' and i.status <> 'ok') results_failed,
       count(i.job_id) filter (where i.receipt = 'missing') recorded_missing,
       greatest(j.items_total - count(i.job_id), 0) unaccounted,
       count(i.job_id) = j.items_total complete,
       count(i.job_id) filter (where i.receipt = 'result' and i.fenced is not true) results_unfenced,
       j.claim_refused
  from pipeline.reader_jobs j left join pipeline.reader_job_items i on i.job_id = j.id
 group by j.id;
comment on view pipeline.reader_job_receipts_v1 is 'CF-247 s1618: a reader job''s receipt: results ok and failed, items recorded missing at finish, unaccounted, complete when rows = items_total; results unfenced (no claim) and claim refusals (C43)';
revoke all on pipeline.reader_job_receipts_v1 from public, anon, authenticated;
grant select on pipeline.reader_job_receipts_v1 to service_role;
