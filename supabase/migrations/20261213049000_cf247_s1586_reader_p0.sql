-- CF-247 s1586 (S1-Build, 3 Dec 2026). v7.2 P0 fixes for the reader container (SS-Pilot consolidated handover 21:10, Part A3).
-- Replaces: the s1582 claim renewal, the two slot choices, the result identity and the job-scoped result reads, in detail:
--   public.svc_reader_job_heartbeat_v1 (s1582 settled the old claim as UNKNOWN_RUNNING before claiming again, so the new claim was refused (C15) and
--     job 3f931dd0 stopped at 28.3 minutes with no renewal): the claim is now renewed in place, in one statement (security.mdg_resource_renew_v1);
--   the slot choice in security.reader_job_open_v2 and in public.svc_cloudflare_reader_v1 ('gate'): one allocator (security.reader_slot_choose_v1)
--     that counts legacy burst reads, open and running jobs, and every job claim whose worker is ACTIVE or UNKNOWN_RUNNING;
--   public.svc_reader_job_results_v1: result identity = evidence (content sha256) + route + reader build + settings (mapping) hash, and each job keeps
--     its own item list (pipeline.reader_job_items), so a re-run stores or reuses every item instead of counting them all as repeats;
--   the job-scoped reads in security.uni_adapter_mapping_qualify_v1, security.reader_job_admit_fees_v1 and public.svc_reader_job_finish_v1
--     (they read the job's items through pipeline.reader_job_item_results); qualification also compares the fee period;
--   the default job label in public.svc_ondemand_submit_v1 (the route; the build is reported by the container).
-- Retires: the settle-then-claim renewal (s1582); the "repeated" count for an item another job already stored (it is now "reused").
-- Adds: public.svc_reader_job_stop_proof_v1 (a stale claim is cleared only by the gateway's answer), security.uni_adapter_mapping_retire_v1.
-- No cron, job or switch. Nothing dropped or deleted.

do $pre$
declare
  c jsonb := jsonb_build_object(
    'public.svc_reader_job_heartbeat_v1(uuid)', '8eeac3e9649001822b1c5b941f8055dd',
    'security.reader_job_open_v2(uuid,text,integer,text,text,text,text)', 'd260119610c935d4c69a8639d36e931c',
    'public.svc_cloudflare_reader_v1(text,jsonb,text)', '514cfd7651e192cf1db67739b0be85fb',
    'public.svc_reader_job_results_v1(uuid,jsonb)', 'fb86c584896c9a54946f760fc06af9c0',
    'security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)', '38466a4b13a5a219fea5340ae3ddd333',
    'security.reader_job_admit_fees_v1(uuid,jsonb)', 'a8db291821a4a3513ecaa2c73d63b07a',
    'public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)', 'b5ac17d3f8a17c0c297d304eaab6aff4',
    'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', 'fa419ab259f468b8e9a218f61b602cb1');
  k text;
begin
  for k in select jsonb_object_keys(c) loop
    if md5(pg_get_functiondef(k::regprocedure)) <> c->>k then raise exception 's1586 pre-check: % is not the expected definition (md5 %)', k, md5(pg_get_functiondef(k::regprocedure)); end if;
  end loop;
end $pre$;

-- 1. Atomic claim renewal ------------------------------------------------------------------------------------------------------------------------
create or replace function security.mdg_resource_renew_v1(p_resource_key text, p_claim_id uuid, p_generation bigint, p_lease_seconds integer default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.work_resource_claims%rowtype; v_now timestamptz; v_lease int := coalesce(p_lease_seconds, security.pipeline_num_v1('mdg.lease_seconds', 120)::int);
begin
  select * into r from pipeline.work_resource_claims x where x.resource_key = p_resource_key for update;
  v_now := clock_timestamp();
  if r.resource_key is null or r.state <> 'active' or r.claim_id is distinct from p_claim_id or r.generation <> p_generation or r.lease_until <= v_now then
    return jsonb_build_object('claimed', false, 'reason', 'STALE_CLAIM');
  end if;
  -- one statement under the row lock: the holder keeps the slot, its worker stays ACTIVE, and a new generation starts a new maximum lifetime
  update pipeline.work_resource_claims x
     set claim_id = gen_random_uuid(), generation = x.generation + 1, claimed_at = v_now, lease_until = v_now + make_interval(secs => v_lease),
         physical_state = case when x.resource_kind = 'physical_slot' then 'ACTIVE' else x.physical_state end, updated_at = now()
   where x.resource_key = p_resource_key
  returning * into r;
  return jsonb_build_object('claimed', true, 'renewed', true, 'claim_id', r.claim_id, 'generation', r.generation, 'lease_until', r.lease_until, 'resource_key', r.resource_key,
                            'work_item_id', r.work_item_id);
end $fn$;
revoke all on function security.mdg_resource_renew_v1(text, uuid, bigint, integer) from public, anon, authenticated;
comment on function security.mdg_resource_renew_v1(text, uuid, bigint, integer) is
  'CF-247 s1586: renew a live claim in place (new claim id and generation, worker stays ACTIVE), so a long holder is never settled and re-claimed.';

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
    -- s1586: the lease is capped by the claim's maximum lifetime while the job is live: renew the claim in place (never settle and re-claim)
    v_new := security.mdg_resource_renew_v1(v_key, (j.claim->>'claim_id')::uuid, (j.claim->>'generation')::bigint, v_lease);
    if coalesce((v_new->>'claimed')::boolean, false) then
      update pipeline.reader_jobs set claim = v_new, claim_renewals = claim_renewals + 1 where id = p_job;
      h := h || jsonb_build_object('renewed', true, 'claim', v_new);
    else v_stop := true; h := h || jsonb_build_object('renewed', false, 'claim', v_new);
    end if;
  end if;
  update pipeline.reader_jobs set heartbeat_at = now(), state = case when v_stop then 'stopped' else state end, finished_at = case when v_stop then now() end where id = p_job;
  return jsonb_build_object('ok', not v_stop, 'stop', v_stop, 'claim', h);
end $fn$;

-- 2. One slot allocator --------------------------------------------------------------------------------------------------------------------------
create or replace function security.reader_slot_busy_v1() returns table (slot text, holder text, why text)
language sql stable security definer set search_path = '' as $fn$
  select r.slot, 'run:' || r.id::text, 'legacy burst read running' from pipeline.cloudflare_reader_runs r where r.status = 'running' and r.slot ~ '^reader-[0-9]{2}$'
  union all
  select j.slot, 'job:' || j.id::text, 'job ' || j.state from pipeline.reader_jobs j where j.state in ('open', 'running') and j.slot ~ '^reader-[0-9]{2}$'
  union all
  select j.slot, 'job:' || j.id::text, 'worker ' || c.physical_state || ' (job ' || j.state || ')'
    from pipeline.reader_jobs j join pipeline.work_resource_claims c on c.resource_key = 'reader_job:' || j.id::text
   where j.slot ~ '^reader-[0-9]{2}$' and c.physical_state in ('ACTIVE', 'UNKNOWN_RUNNING') and j.state not in ('open', 'running')
$fn$;
revoke all on function security.reader_slot_busy_v1() from public, anon, authenticated;
comment on function security.reader_slot_busy_v1() is
  'CF-247 s1586: every reader slot in use: legacy burst reads running, jobs open or running, and any job whose worker may still run (ACTIVE or UNKNOWN_RUNNING until a stop proof).';

create or replace function security.reader_slot_choose_v1(p_slots integer) returns text
language plpgsql volatile security definer set search_path = '' as $fn$
declare v_slot text;
begin
  perform pg_advisory_xact_lock(hashtext('cf247 reader slot choice'));  -- s1583/s1586: one slot choice at a time, for legacy reads and jobs alike
  select 'reader-' || lpad(s::text, 2, '0') into v_slot from generate_series(1, greatest(1, least(coalesce(p_slots, 1), 16))) s  -- fixed: the gateway lists 16 slots
   where not exists (select 1 from security.reader_slot_busy_v1() b where b.slot = 'reader-' || lpad(s::text, 2, '0'))
   order by s limit 1;
  return v_slot;
end $fn$;
revoke all on function security.reader_slot_choose_v1(integer) from public, anon, authenticated;
comment on function security.reader_slot_choose_v1(integer) is 'CF-247 s1586: the one reader slot allocator (security.reader_job_open_v2 and the legacy burst-read gate).';

do $edit$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure);
  o := $o$    perform pg_advisory_xact_lock(hashtext('cf247 reader slot choice'));  -- s1583: one slot choice at a time (two jobs opened together took the same slot)
    v_slots := greatest(1, least(security.pipeline_num_v1('cloudflare_reader.slots', 16)::int, 16));  -- fixed: the gateway lists 16 slots
    select 'reader-' || lpad(s::text, 2, '0') into v_slot from generate_series(1, v_slots) s
     where not exists (select 1 from pipeline.reader_jobs j where j.slot = 'reader-' || lpad(s::text, 2, '0') and j.state in ('open', 'running'))
     order by s limit 1;$o$;
  n := $n$    v_slots := greatest(1, least(security.pipeline_num_v1('cloudflare_reader.slots', 16)::int, 16));  -- fixed: the gateway lists 16 slots
    v_slot := security.reader_slot_choose_v1(v_slots);  -- s1586: the one allocator (legacy reads, live jobs, workers that may still run)$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1586: open_v2 slot fragment does not occur exactly once'; end if;
  execute replace(d, o, n);

  d := pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure);
  o := $o$    select s into v_slot from (select 'reader-' || lpad(g::text, 2, '0') s from generate_series(1, v_slots) g) z
     where not exists (select 1 from pipeline.cloudflare_reader_runs r where r.status = 'running' and r.slot = z.s) order by s limit 1;$o$;
  n := $n$    v_slot := security.reader_slot_choose_v1(v_slots);  -- s1586: the one allocator (a job's slot is never given to a legacy read)$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1586: legacy gate slot fragment does not occur exactly once'; end if;
  execute replace(d, o, n);
end $edit$;

-- 3. Stop proof -----------------------------------------------------------------------------------------------------------------------------------
create or replace function public.svc_reader_job_stop_proof_v1(p_job uuid, p_http integer, p_answer jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare j pipeline.reader_jobs%rowtype; v_state text := coalesce(p_answer->>'state', ''); v_proof text; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into j from pipeline.reader_jobs r where r.id = p_job;
  if j.id is null then return jsonb_build_object('ok', false, 'code', 'NO_JOB'); end if;
  if j.state in ('open', 'running') then return jsonb_build_object('ok', false, 'code', 'JOB_LIVE'); end if;
  -- the gateway's own answer for the job on its slot is the proof: the slot's Durable Object says the job is stopped or done, or does not hold it
  if not ((p_http = 200 and v_state in ('stopped', 'done')) or (p_http = 404 and coalesce(p_answer->>'error', '') = 'NOT_FOUND')) then
    return jsonb_build_object('ok', false, 'code', 'NO_PROOF', 'http', p_http, 'state', v_state);
  end if;
  v_proof := left(format('gateway %s %s at %s: %s', j.slot, p_http, now(), p_answer::text), 500);
  update pipeline.work_resource_claims c
     set state = case when c.state = 'active' then 'settled' else c.state end, lease_until = case when c.state = 'active' then null else c.lease_until end,
         last_outcome = case when c.state = 'active' then 'stopped (stop proof)' else c.last_outcome end,
         physical_state = 'STOPPED', stop_proof_ref = v_proof, updated_at = now()
   where c.resource_key = 'reader_job:' || p_job::text and c.physical_state in ('ACTIVE', 'UNKNOWN_RUNNING');
  get diagnostics v_n = row_count;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('cloudflare_reader', 'stop_proof', 'pipeline.work_resource_claims', jsonb_build_object('job', p_job, 'slot', j.slot, 'http', p_http, 'answer', p_answer, 'cleared', v_n, 'change', 's1586'),
          security.system_actor_id());
  return jsonb_build_object('ok', true, 'job', p_job, 'slot', j.slot, 'cleared', v_n, 'proof', v_proof);
end $fn$;
revoke all on function public.svc_reader_job_stop_proof_v1(uuid, integer, jsonb) from public, anon, authenticated;
grant execute on function public.svc_reader_job_stop_proof_v1(uuid, integer, jsonb) to service_role;
comment on function public.svc_reader_job_stop_proof_v1(uuid, integer, jsonb) is
  'CF-247 s1586: clears a stopped job''s worker claim (ACTIVE or UNKNOWN_RUNNING) only on the gateway''s signed status answer (stopped, done, or not held); logged.';

-- 4. Result identity and each job's own item list ------------------------------------------------------------------------------------------------
alter table pipeline.reader_job_results add column if not exists evidence_sha256 text;
alter table pipeline.reader_job_results add column if not exists reader_build text;
alter table pipeline.reader_job_results add column if not exists settings_sha256 text;
comment on column pipeline.reader_job_results.reader_version is
  'From s1586 the stored identity: the job label, the reader build the container reported and the first 16 characters of the settings (mapping) sha256, joined by #.';
alter table pipeline.reader_jobs add column if not exists reader_build text;
alter table pipeline.reader_jobs add column if not exists items_reused integer not null default 0;
comment on column pipeline.reader_jobs.reader_build is 'CF-247 s1586: the reader build the container reported with the job''s first result.';
comment on column pipeline.reader_jobs.items_reused is 'CF-247 s1586: items whose identical result (same evidence, route, build and settings) another job had already stored.';

create table if not exists pipeline.reader_job_items (
  job_id uuid not null references pipeline.reader_jobs(id),
  evidence_id uuid not null,
  route text not null,
  result_reader_version text not null,
  outcome text not null check (outcome in ('new', 'reused')),
  status text not null,
  callbacks integer not null default 1,
  recorded_at timestamptz not null default now(),
  primary key (job_id, evidence_id)
);
comment on table pipeline.reader_job_items is 'CF-247 s1586: each reader job''s own items: the stored result each one points to (new, or reused from an identical earlier read) and how many callbacks delivered it.';
revoke all on table pipeline.reader_job_items from public, anon, authenticated;
insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, recorded_at)
select r.job_id, r.evidence_id, r.route, r.reader_version, 'new', r.status, r.recorded_at from pipeline.reader_job_results r where r.job_id is not null
on conflict do nothing;

create or replace view pipeline.reader_job_item_results with (security_invoker = true) as
  select i.job_id, r.evidence_id, r.route, r.reader_version, r.status, r.output, r.error, r.wall_ms, r.recorded_at, r.evidence_sha256, r.reader_build, r.settings_sha256,
         i.outcome, i.callbacks, r.job_id as stored_by_job
    from pipeline.reader_job_items i
    join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version;
comment on view pipeline.reader_job_item_results is 'CF-247 s1586: each job''s items with the stored result each points to (new or reused).';
revoke all on pipeline.reader_job_item_results from public, anon, authenticated;

create or replace function public.svc_reader_job_results_v1(p_job uuid, p_results jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare j pipeline.reader_jobs%rowtype; x jsonb; v_new int := 0; v_reuse int := 0; v_dup int := 0; v_fail int := 0; v_build text; v_label text; v_first text;
        v_acks jsonb := '[]'::jsonb; v_link int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into j from pipeline.reader_jobs r where r.id = p_job for update;
  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'stop', true, 'code', 'JOB_NOT_LIVE'); end if;
  for x in select * from jsonb_array_elements(coalesce(p_results, '[]'::jsonb)) loop
    if coalesce(x->>'evidence_id', '') !~ '^[0-9a-f-]{36}$' then continue; end if;
    v_build := coalesce(nullif(left(x->>'reader_build', 80), ''), 'unknown');
    v_first := coalesce(v_first, v_build);
    -- s1586: identity = evidence (its content sha256 is fixed per stored evidence) + route + reader build + settings (mapping) hash
    v_label := j.reader_version || '#' || v_build || '#' || left(coalesce(j.settings_sha256, 'none'), 16);
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, error, wall_ms, evidence_sha256, reader_build, settings_sha256)
    values ((x->>'evidence_id')::uuid, j.route, v_label, p_job, coalesce(x->>'status', 'failed'), x->'output', left(x->>'error', 300), (x->>'wall_ms')::int,
            nullif(left(x->>'sha256', 64), ''), v_build, j.settings_sha256)
    on conflict (evidence_id, route, reader_version) do nothing;
    if found then
      v_new := v_new + 1; if coalesce(x->>'status', 'failed') <> 'ok' then v_fail := v_fail + 1; end if;
      insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status)
      values (p_job, (x->>'evidence_id')::uuid, j.route, v_label, 'new', coalesce(x->>'status', 'failed'))
      on conflict (job_id, evidence_id) do update set callbacks = pipeline.reader_job_items.callbacks + 1;
    else
      insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status)
      values (p_job, (x->>'evidence_id')::uuid, j.route, v_label, 'reused', coalesce(x->>'status', 'failed'))
      on conflict (job_id, evidence_id) do nothing;
      get diagnostics v_link = row_count;
      if v_link > 0 then v_reuse := v_reuse + 1;  -- another job stored this identical read
      else
        v_dup := v_dup + 1;  -- the same item delivered again for this job (a resent callback): recorded once
        update pipeline.reader_job_items set callbacks = callbacks + 1 where job_id = p_job and evidence_id = (x->>'evidence_id')::uuid;
      end if;
    end if;
    v_acks := v_acks || to_jsonb(x->>'evidence_id');
  end loop;
  update pipeline.reader_jobs set state = 'running', items_done = items_done + v_new + v_reuse, items_failed = items_failed + v_fail, items_reused = items_reused + v_reuse,
         items_repeated = items_repeated + v_dup, heartbeat_at = now(), reader_build = coalesce(reader_build, v_first)
   where id = p_job;
  -- s1586: the acknowledgement names every item now held durably; the container checkpoints only these
  return jsonb_build_object('ok', true, 'recorded', v_new, 'reused', v_reuse, 'repeated', v_dup, 'acked', v_acks);
end $fn$;

-- the job-scoped reads follow each job's own item list
do $edit$
declare k text; d text; o text; n text; v_cnt int;
begin
  foreach k in array array['security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)', 'security.reader_job_admit_fees_v1(uuid,jsonb)',
                           'public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'] loop
    d := pg_get_functiondef(k::regprocedure);
    v_cnt := (length(d) - length(replace(d, 'pipeline.reader_job_results', ''))) / length('pipeline.reader_job_results');
    if v_cnt < 1 then raise exception 's1586: % does not read pipeline.reader_job_results', k; end if;
    execute replace(d, 'pipeline.reader_job_results', 'pipeline.reader_job_item_results');
  end loop;
  -- qualification also compares the fee period (pilot basis annual / total / first_year against the reader's period)
  d := pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure);
  o := $o$(x.o->'fee'->>'amount')::numeric ca from x),$o$;
  n := $n$(x.o->'fee'->>'amount')::numeric ca,
                case lower(coalesce(x.pv->'fee'->>'basis', x.pv->'fee'->>'period', '')) when 'annual' then 'year' when 'year' then 'year' when 'per_year' then 'year'
                  when 'total' then 'total' when 'course_total' then 'total' when 'total_indicative' then 'total' when 'first_year' then 'first_year' end pb,
                case lower(coalesce(x.o->'fee'->>'period', x.o->>'fee_period', '')) when 'year' then 'year' when 'annual' then 'year' when 'total' then 'total'
                  when 'course_total' then 'total' when 'total_indicative' then 'total' when 'first_year' then 'first_year' end cp from x),  -- s1586: the fee period$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1586: qualify fee fragment does not occur exactly once'; end if;
  d := replace(d, o, n);
  o := $o$    'fee_disagree', (select count(*) from f where pa is not null and ca is not null and pa <> ca and coalesce(py, v_year) = v_year),$o$;
  n := $n$    'fee_disagree', (select count(*) from f where pa is not null and ca is not null and pa <> ca and coalesce(py, v_year) = v_year),
    'fee_period_disagree', (select count(*) from f where pa is not null and ca is not null and pa = ca and pb is not null and cp is not null and pb <> cp and coalesce(py, v_year) = v_year),$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1586: qualify disagree fragment does not occur exactly once'; end if;
  d := replace(d, o, n);
  o := $o$  v_pass := (r->>'fee_disagree')::int <= $o$;
  n := $n$  v_pass := (r->>'fee_disagree')::int + (r->>'fee_period_disagree')::int <= $n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1586: qualify pass fragment does not occur exactly once'; end if;
  execute replace(d, o, n);

  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  o := $o$coalesce(nullif(btrim(p_reader_version), ''), replace(p_route, '_', '-') || '@s1577')$o$;
  n := $n$coalesce(nullif(btrim(p_reader_version), ''), replace(p_route, '_', '-'))  /* s1586: the build comes from the container, in each result's identity */$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) < 1 then raise exception 's1586: submit default label fragment not found'; end if;
  execute replace(d, o, n);
end $edit$;

-- 5. Retire a mapping version (a qualified mapping that must not be used) -----------------------------------------------------------------------
create or replace function security.uni_adapter_mapping_retire_v1(p_provider uuid, p_version integer, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_old text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_reason)), 0) < 5 then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select m.state into v_old from pipeline.uni_adapter_mapping_versions m where m.provider_id = p_provider and m.version = p_version for update;
  if v_old is null or v_old = 'retired' then raise exception 'INVALID_INPUT: no such mapping version, or it is already retired' using errcode = '22023'; end if;
  update pipeline.uni_adapter_mapping_versions m set state = 'retired' where m.provider_id = p_provider and m.version = p_version;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('uni_adapter_mapping', 'retire', 'pipeline.uni_adapter_mapping_versions',
          jsonb_build_object('provider_id', p_provider, 'version', p_version, 'was', v_old, 'reason', left(p_reason, 500), 'change', 's1586'), coalesce(auth.uid(), security.system_actor_id()));
  return jsonb_build_object('provider_id', p_provider, 'version', p_version, 'was', v_old, 'state', 'retired');
end $fn$;
revoke all on function security.uni_adapter_mapping_retire_v1(uuid, integer, text) from public, anon, authenticated;
comment on function security.uni_adapter_mapping_retire_v1(uuid, integer, text) is 'CF-247 s1586: retire one mapping version with a reason (logged); it is then never chosen.';

do $post$
begin
  if position('mdg_resource_renew_v1' in pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure)) = 0
     or position('reader_slot_choose_v1' in pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)) = 0
     or position('reader_slot_choose_v1' in pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure)) = 0
     or position('reader_job_item_results' in pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)) = 0
     or position('fee_period_disagree' in pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)) = 0
     or position('reader_job_item_results' in pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) = 0
     or position('reader_job_items' in pg_get_functiondef('public.svc_reader_job_results_v1(uuid,jsonb)'::regprocedure)) = 0 then
    raise exception 's1586 post-check: a change is missing';
  end if;
  if (select count(*) from pipeline.reader_job_items) < (select count(*) from pipeline.reader_job_results where job_id is not null) then
    raise exception 's1586 post-check: job items not carried over';
  end if;
end $post$;
