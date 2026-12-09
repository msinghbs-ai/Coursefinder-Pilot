-- CF-247 v7.2 PR-A item A12, part 1 (9 Dec 2026, PR-A fees build for COORD; Platform Admin 18:37 AEDT, part of PR-A approved by name 9 Dec 17:45).
-- The reader stops repeating identical work. In 48 hours the reader ran 83,152 items for 36,464 distinct (evidence, route) pairs (56% repeats);
-- 83,125 of them came through public.svc_ondemand_submit_v1 (the workflow stages, D74 re-reads, mapping builds and on-demand work all build
-- their jobs there). 63,008 of those items had an earlier successful read of the same stored bytes. Their whole-job settings hash changed from job
-- to job because it covers every university and item in the submission, so the existing reuse (same evidence, route and settings hash) rarely held.
-- Now each item's own inputs are recorded when its job is built (pipeline.reader_item_inputs): the stored bytes' SHA-256, the route, the reader
-- version, the route's options and the item's own share of the settings (its university's mapping, its own description context). An item whose
-- identical read (same bytes, same item inputs, and a result from the reader build the route runs now) already succeeded within the setting
-- reader.reread_after_days is not sent to the reader again. It is placed in a reader job of its own that is complete at once: one item row per
-- reused item (outcome 'reused', linked to the earlier result, so pipeline.reader_job_item_results shows it under the new job), items_reused set,
-- state done. Its receipt is complete (pipeline.reader_job_receipts_v1), so the C23 receipt check counts it, and the caller gets its job id with
-- the others. Every other item is read as before. With the setting at 0, nothing is reused.
-- Inputs that change the identity: new stored bytes, another reader build, another mapping (version or content) for the item's university,
-- another fee year or route option, another description context. Items with no recorded inputs (before this change) are read once more and
-- then recorded.
-- Guards: the live body is md5-checked first; each edit point must be found exactly once. G1: no new job. G2: the age limit is a setting
-- (pipeline toolset). G3: no consumer object. No spend (fewer reads). No catalogue value. Nothing is dropped or deleted.
-- live md5 before: public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[]) prosrc 02d97992c53b0f1c00d5bbe12b8ef7d8
--   (read 9 Dec 2026 18:55 AEDT).
-- Replaces: public.svc_ondemand_submit_v1 (an identical earlier read is reused into a complete job instead of being read again)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the table, index and function replace

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)
     <> '02d97992c53b0f1c00d5bbe12b8ef7d8' then
    raise exception 'A12: public.svc_ondemand_submit_v1 is not the expected live body';
  end if;
end
$do$;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,section,used_by,sort,reason)
values('pipeline','reader.reread_after_days','Re-read an identical stored item after',
  'A reader item whose identical read (same stored bytes, route, reader build and item inputs: its university''s mapping, fee year and route options) '
  || 'already succeeded within this many days is not sent to the reader again; the earlier result is linked into a complete job of its own. 0 reads every item.',
  'number','7'::jsonb,0,365,'days','Reader',
  'public.svc_ondemand_submit_v1 (PR-A A12)',3613,'CF-247 v7.2 PR-A A12 (Platform Admin 9 Dec 2026 18:37)')
on conflict (toolset_key,key) do nothing;

create table if not exists pipeline.reader_item_inputs (
  job_id uuid not null,
  evidence_id uuid not null,
  route text not null,
  evidence_sha256 text,
  input_sha256 text not null check (input_sha256 ~ '^[0-9a-f]{64}$'),
  reused_from_job uuid,
  recorded_at timestamptz not null default now(),
  primary key (job_id, evidence_id)
);
comment on table pipeline.reader_item_inputs is 'CF-247 PR-A A12: the inputs of each reader item when its job was built (stored bytes SHA-256, route, and a SHA-256 of the item''s own settings: route options, fee year, reader version, its university''s mapping, its description context). public.svc_ondemand_submit_v1 reuses an earlier successful read with the same inputs and reader build (younger than reader.reread_after_days) instead of reading again; reused_from_job names the job whose result was linked.';
create index if not exists reader_item_inputs_lookup_idx on pipeline.reader_item_inputs (evidence_id, route, input_sha256);
alter table pipeline.reader_item_inputs enable row level security;
revoke all on table pipeline.reader_item_inputs from public, anon, authenticated;
-- the reader build a route runs now is the build of its latest container job
create index if not exists reader_jobs_route_created_idx on pipeline.reader_jobs (route, created_at desc);

do $do$
declare
  e record; v_def text;
  v_sig constant text := 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])';
begin
  v_def := pg_get_functiondef(v_sig::regprocedure);
  for e in select * from (values
    (1, $o$declare v_ids uuid[]; v_provs uuid[]; v_max int;$o$,
        $n$declare v_ids uuid[]; v_provs uuid[]; v_max int;
        v_days numeric; v_build text; v_inputs jsonb := '{}'::jsonb; v_fresh uuid[]; v_reuse uuid[]; v_list uuid[]; v_pass int; v_reuse_jobs jsonb := '[]'::jsonb; v_n int;  /* PR-A A12 */$n$),
    (2, $o$  i := 1;
  while i <= cardinality(v_ids) loop
    v_chunk := v_ids[i : i + v_max - 1];
    v_job := gen_random_uuid();$o$,
        $n$  -- PR-A A12: each item's own inputs, and an earlier successful identical read (same stored bytes, item inputs and current reader build,
  -- younger than reader.reread_after_days) to reuse instead of reading again
  v_days := security.pipeline_num_v1('reader.reread_after_days', 7);
  select j.reader_build into v_build from pipeline.reader_jobs j
   where j.route = p_route and j.slot <> '-' and nullif(j.reader_build, 'unknown') is not null and j.items_done > j.items_reused
   order by j.created_at desc limit 1;
  with it as (
    select e.id, e.content_hash,
           encode(sha256(convert_to(((v_settings - 'mappings' - 'ctx_by_evidence' - 'summary_by_evidence')
             || jsonb_build_object('a12_route', p_route, 'a12_reader_version', v_ver,
                  'a12_mapping', coalesce(v_settings->'mappings'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text), v_settings->'mapping'),
                  'a12_ctx', v_settings->'ctx_by_evidence'->(e.id::text), 'a12_summary', v_settings->'summary_by_evidence'->(e.id::text)))::text, 'UTF8')), 'hex') input_sha
      from pipeline.evidence_artifacts e where e.id = any (v_ids)
  )
  select coalesce(jsonb_object_agg(it.id::text, jsonb_build_object('sha', it.content_hash, 'input', it.input_sha) || coalesce(prior.p, '{}'::jsonb)), '{}'::jsonb)
    into v_inputs
    from it left join lateral (
      select jsonb_build_object('prior_job', pi.job_id, 'prior_version', r.reader_version, 'prior_fenced', i.fenced) p
        from pipeline.reader_item_inputs pi
        join pipeline.reader_job_items i on i.job_id = pi.job_id and i.evidence_id = pi.evidence_id and i.status = 'ok' and i.receipt = 'result'
        join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version and r.status = 'ok'
       where v_days > 0 and v_build is not null and it.content_hash ~ '^[0-9a-f]{64}$'
         and pi.evidence_id = it.id and pi.route = p_route and pi.input_sha256 = it.input_sha and pi.evidence_sha256 = it.content_hash
         and r.evidence_sha256 = it.content_hash and r.reader_build = v_build
         and r.recorded_at >= now() - v_days * interval '1 day'
       order by r.recorded_at desc limit 1) prior on true;
  select array_agg(x.id order by x.o) filter (where not coalesce(v_inputs->(x.id::text) ? 'prior_job', false)),
         array_agg(x.id order by x.o) filter (where coalesce(v_inputs->(x.id::text) ? 'prior_job', false))
    into v_fresh, v_reuse from unnest(v_ids) with ordinality x(id, o);
  -- pass 1 reads the fresh items as before; pass 2 places the reused items in a job that is complete at once
  for v_pass in 1 .. 2 loop
  v_list := case v_pass when 1 then v_fresh else v_reuse end;
  i := 1;
  while i <= coalesce(cardinality(v_list), 0) loop
    v_chunk := v_list[i : i + v_max - 1];
    v_job := gen_random_uuid();$n$),
    (3, $o$    insert into pipeline.reader_dispatch_queue (job_id, body)$o$,
        $n$    if v_pass = 1 then  -- PR-A A12: only fresh items are sent to the reader
    insert into pipeline.reader_dispatch_queue (job_id, body)$n$),
    (4, $o$    on conflict (job_id) do nothing;
    -- s1593 (C1): the job's input manifest$o$,
        $n$    on conflict (job_id) do nothing;
    end if;
    -- s1593 (C1): the job's input manifest$n$),
    (5, $o$    on conflict (job_id) do nothing;
    v_jobs := v_jobs || to_jsonb(v_job);
    i := i + v_max;
  end loop;$o$,
        $n$    on conflict (job_id) do nothing;
    -- PR-A A12: the item inputs, recorded for the next build
    insert into pipeline.reader_item_inputs (job_id, evidence_id, route, evidence_sha256, input_sha256, reused_from_job)
    select v_job, d.x, p_route, v_inputs->(d.x::text)->>'sha', v_inputs->(d.x::text)->>'input', nullif(v_inputs->(d.x::text)->>'prior_job', '')::uuid
      from (select distinct x from unnest(v_chunk) x) d where v_inputs ? (d.x::text)
    on conflict (job_id, evidence_id) do nothing;
    if v_pass = 2 then
      -- PR-A A12: a complete job of reused reads: one item row per item, linked to its earlier result (C23 counts it as a complete receipt)
      select count(distinct x) into v_n from unnest(v_chunk) x;
      insert into pipeline.reader_jobs (id, route, reader_version, settings_sha256, slot, claim, items_total, items_done, items_failed, items_reused,
                                        state, requested_by, reason, estimated_usd, wall_ms, reader_build, heartbeat_at, finished_at)
      values (v_job, p_route, v_ver, encode(sha256(convert_to(v_settings::text, 'UTF8')), 'hex'), '-', null, v_n, v_n, 0, v_n,
              'done', 'ondemand-submit', p_reason, 0, 0, v_build, now(), now());
      insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt, fenced)
      select v_job, d.x, p_route, v_inputs->(d.x::text)->>'prior_version', 'reused', 'ok', 'result', (v_inputs->(d.x::text)->>'prior_fenced')::boolean
        from (select distinct x from unnest(v_chunk) x) d
      on conflict (job_id, evidence_id) do nothing;
      update pipeline.reader_dispatch_queue set state = 'opened' where job_id = v_job;  -- (none is queued for a reuse job; kept for safety)
      v_reuse_jobs := v_reuse_jobs || to_jsonb(v_job);
    end if;
    v_jobs := v_jobs || to_jsonb(v_job);
    i := i + v_max;
  end loop;
  end loop;$n$),
    (6, $o$'status', 'select public.svc_ondemand_jobs_v1(<job id>)');$o$,
        $n$'status', 'select public.svc_ondemand_jobs_v1(<job id>)',
                            'read', coalesce(cardinality(v_fresh), 0), 'reused', coalesce(cardinality(v_reuse), 0), 'reuse_jobs', v_reuse_jobs);  -- PR-A A12$n$)
  ) x(n, old_text, new_text) order by n
  loop
    -- the edits open and close blocks together, so all are applied to the text first and the function is replaced once
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'A12: edit point % of svc_ondemand_submit_v1 is not found exactly once', e.n;
    end if;
    v_def := replace(v_def, e.old_text, e.new_text);
  end loop;
  execute v_def;
  if position('pipeline.reader_item_inputs' in (select prosrc from pg_proc where oid = v_sig::regprocedure)) = 0 then
    raise exception 'A12: edit not applied to svc_ondemand_submit_v1';
  end if;
end
$do$;
