-- CF-247 s1574 (S1-Build, 3 Dec 2026). Reader container batch jobs (Platform Admin direction 14:36 AEDT, decision D8: Stage 4d widened).
-- Replaces: nothing (new tables, functions and settings; the slot setting's range widens).
-- Retires: on-demand parsing limited to one stored item per edge-function call (coverage-sweep burst_read keeps working unchanged).
--
--   pipeline.reader_jobs: one asynchronous container job (route, reader version, settings snapshot hash, items, slot, its resource claim, state, counts,
--   wall time and estimated cost). pipeline.reader_job_results: one result per (evidence, route, reader version), never canonical: the trusted caller
--   reads them and admits through GDAM (Stage 3). security.reader_job_open_v1 checks the gate (container on, domain ondemand, the route's own switch,
--   daily and monthly USD caps, the yield breaker), claims the job's resource (v7.1 §4: claim before work) and records the job; public.svc_reader_job_*
--   are the callback function's entry points: results (idempotent; a lost callback leaves the item due), heartbeat (same generation) and finish (cost
--   charged against the caps, claim settled). Route switches cloudflare_reader.route_ondemand_<route> are added off; the Platform Admin turns them on.
-- No cron, job, dispatcher route or switch is turned on. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
select 'pipeline', 'cloudflare_reader.route_ondemand_' || r, 'Reader container: OnDemand ' || l, 'Lets OnDemand batch jobs use the container route ' || r || '. Off until the Platform Admin turns it on.',
       'number', to_jsonb(0), 0, 1, 'switch', 3481 + n, 'Job sizes', 'security.reader_job_open_v1 (s1574)', 'CF-247 s1574 (D8, Stage 4d widened); off until activation'
  from (values ('pdf_tables', 'PDF tables', 1), ('fields_v1', 'fields', 2), ('calendar_v1', 'calendars', 3), ('crawl_page', 'crawled pages', 4), ('reparse', 're-read', 5)) v(r, l, n)
on conflict do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'cloudflare_reader.job_items_max', 'Reader container: items a job', 'The most stored items one container job may carry.', 'number', to_jsonb(2000), 1, 5000, 'items', 3490,
   'Job sizes', 'security.reader_job_open_v1 (s1574)', 'CF-247 s1574 (D8)'),
  ('pipeline', 'cloudflare_reader.usd_per_item', 'Reader container: estimated USD an item', 'The estimate charged against the daily and monthly caps for each item a job reads; measured runs replace it.',
   'number', to_jsonb(0.0005), 0, 0.05, 'USD', 3491, 'Job sizes', 'security.reader_job_open_v1 (s1574)', 'CF-247 s1574 (D8); first estimate, to be replaced by measured cost')
on conflict do nothing;
update pipeline.platform_toolset_settings set max_value = 16, help = coalesce(help, '') || ' Up to 16 slots (the gateway lists reader-01 to reader-16; this setting decides how many are used).', updated_at = now()
 where toolset_key = 'pipeline' and key = 'cloudflare_reader.slots' and coalesce(max_value, 0) < 16;

create table if not exists pipeline.reader_jobs (
  id uuid primary key default gen_random_uuid(),
  route text not null check (route in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse')),
  reader_version text not null,
  settings_sha256 text,
  slot text not null,
  claim jsonb,
  items_total int not null check (items_total > 0),
  items_done int not null default 0,
  items_failed int not null default 0,
  state text not null check (state in ('open', 'running', 'done', 'failed', 'stopped', 'refused')),
  refused text,
  requested_by text not null,
  reason text not null,
  estimated_usd numeric not null default 0,
  wall_ms bigint,
  created_at timestamptz not null default now(),
  heartbeat_at timestamptz,
  finished_at timestamptz
);
comment on table pipeline.reader_jobs is 'CF-247 s1574 (D8): one asynchronous reader container job: route, reader version, slot, resource claim, item counts, wall time and cost.';
alter table pipeline.reader_jobs enable row level security;
revoke all on table pipeline.reader_jobs from public, anon, authenticated;

create table if not exists pipeline.reader_job_results (
  evidence_id uuid not null,
  route text not null,
  reader_version text not null,
  job_id uuid not null references pipeline.reader_jobs(id),
  status text not null check (status in ('ok', 'refused', 'failed')),
  output jsonb,
  error text,
  wall_ms int,
  recorded_at timestamptz not null default now(),
  primary key (evidence_id, route, reader_version)
);
comment on table pipeline.reader_job_results is 'CF-247 s1574 (D8): one container reading per (evidence, route, reader version); never canonical: the trusted caller admits through GDAM.';
create index if not exists reader_job_results_job_idx on pipeline.reader_job_results (job_id);
alter table pipeline.reader_job_results enable row level security;
revoke all on table pipeline.reader_job_results from public, anon, authenticated;

create or replace function security.reader_job_open_v1(p_route text, p_items int, p_reader_version text, p_settings_sha256 text, p_requested_by text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_id uuid := gen_random_uuid(); v_why text; v_slot text; v_claim jsonb; v_cost numeric; v_day numeric; v_month numeric; v_slots int; v_since timestamptz; v_jobs int; v_usd numeric;
begin
  v_cost := coalesce(p_items, 0) * security.pipeline_num_v1('cloudflare_reader.usd_per_item', 0.0005);
  select coalesce(sum(estimated_usd), 0) into v_day from pipeline.reader_jobs where created_at >= date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne';  -- fixed: the platform day
  select coalesce(sum(estimated_usd), 0) into v_month from pipeline.reader_jobs where created_at >= date_trunc('month', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne';
  v_day := v_day + coalesce((select sum(estimated_usd) from pipeline.cloudflare_reader_runs where started_at >= date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne'), 0);
  v_month := v_month + coalesce((select sum(estimated_usd) from pipeline.cloudflare_reader_runs where started_at >= date_trunc('month', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne'), 0);
  -- yield breaker for the ondemand domain: jobs and spend since its last credited canonical admission
  select max(t) into v_since from (select max(r.credited_at) t from pipeline.cloudflare_reader_runs r where r.domain = 'ondemand' and r.admitted > 0) z;
  select count(*), coalesce(sum(estimated_usd), 0) into v_jobs, v_usd from pipeline.reader_jobs j where j.created_at > coalesce(v_since, '-infinity'::timestamptz) and j.state <> 'refused';
  v_why := case
    when security.pipeline_num_v1('cloudflare_reader.on', 0) < 1 then 'HELD:CONTAINER_OFF'
    when p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse') then 'HELD:UNKNOWN_ROUTE'
    when security.pipeline_num_v1('cloudflare_reader.route_ondemand', 0) < 1 then 'HELD:ROUTE_OFF'
    when security.pipeline_num_v1('cloudflare_reader.route_ondemand_' || p_route, 0) < 1 then 'HELD:ROUTE_OFF'
    when coalesce(p_items, 0) < 1 or p_items > security.pipeline_num_v1('cloudflare_reader.job_items_max', 2000) then 'HELD:JOB_SIZE'
    when v_day + v_cost > security.pipeline_num_v1('cloudflare_reader.daily_usd_cap', 10) then 'HELD:BUDGET_GATE'
    when v_month + v_cost > security.pipeline_num_v1('cloudflare_reader.monthly_usd_cap', 100) then 'HELD:BUDGET_GATE'
    when v_jobs >= security.pipeline_num_v1('cloudflare_reader.breaker_jobs', 25) or v_usd >= security.pipeline_num_v1('cloudflare_reader.breaker_usd', 1.5) then 'HELD:YIELD_BREAKER'
  end;
  if v_why is null then
    v_slots := greatest(1, least(security.pipeline_num_v1('cloudflare_reader.slots', 4)::int, 16));  -- fixed: the gateway lists 16 slots
    select 'reader-' || lpad(s::text, 2, '0') into v_slot from generate_series(1, v_slots) s
     where not exists (select 1 from pipeline.reader_jobs j where j.slot = 'reader-' || lpad(s::text, 2, '0') and j.state in ('open', 'running'))
     order by s limit 1;
    if v_slot is null then v_why := 'HELD:NO_SLOT'; end if;
  end if;
  if v_why is null then
    v_claim := security.mdg_resource_claim_v1('reader_job:' || v_id::text, 'physical_slot', coalesce(p_requested_by, 'ondemand'), null, null, 'ondemand',
                                              security.pipeline_num_v1('mdg.lease_seconds', 120)::int);
  end if;
  insert into pipeline.reader_jobs (id, route, reader_version, settings_sha256, slot, claim, items_total, state, refused, requested_by, reason, estimated_usd, finished_at)
  values (v_id, p_route, p_reader_version, p_settings_sha256, coalesce(v_slot, '-'), v_claim, greatest(coalesce(p_items, 1), 1),
          case when v_why is null then 'open' else 'refused' end, v_why, coalesce(p_requested_by, 'ondemand'), coalesce(nullif(btrim(p_reason), ''), 'not given'),
          case when v_why is null then v_cost else 0 end, case when v_why is not null then now() end);
  return jsonb_build_object('job_id', v_id, 'state', case when v_why is null then 'open' else 'refused' end, 'refused', v_why, 'slot', v_slot, 'claim', v_claim, 'estimated_usd', v_cost);
end $fn$;
revoke all on function security.reader_job_open_v1(text, int, text, text, text, text) from public, anon, authenticated;
comment on function security.reader_job_open_v1(text, int, text, text, text, text) is 'CF-247 s1574 (D8): gate and open one reader container job (container on, ondemand route switches, caps, yield breaker, slot), claiming its resource first.';

create or replace function public.svc_reader_job_open_v1(p_route text, p_items int, p_reader_version text, p_settings_sha256 text, p_requested_by text, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.reader_job_open_v1(p_route, p_items, p_reader_version, p_settings_sha256, p_requested_by, p_reason);
end $fn$;
revoke all on function public.svc_reader_job_open_v1(text, int, text, text, text, text) from public, anon, authenticated;
grant execute on function public.svc_reader_job_open_v1(text, int, text, text, text, text) to service_role;
comment on function public.svc_reader_job_open_v1(text, int, text, text, text, text) is 'CF-247 s1574: service entry point to security.reader_job_open_v1.';

create or replace function public.svc_reader_job_results_v1(p_job uuid, p_results jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- the callback's write: each result once per (evidence, route, reader version); a result for a job that is not open or running is refused
declare j pipeline.reader_jobs%rowtype; x jsonb; v_new int := 0; v_dup int := 0; v_fail int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into j from pipeline.reader_jobs r where r.id = p_job for update;
  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'code', 'JOB_NOT_LIVE'); end if;
  for x in select * from jsonb_array_elements(coalesce(p_results, '[]'::jsonb)) loop
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, error, wall_ms)
    values ((x->>'evidence_id')::uuid, j.route, j.reader_version, p_job, coalesce(x->>'status', 'failed'), x->'output', left(x->>'error', 300), (x->>'wall_ms')::int)
    on conflict (evidence_id, route, reader_version) do nothing;
    if found then v_new := v_new + 1; if coalesce(x->>'status', 'failed') <> 'ok' then v_fail := v_fail + 1; end if; else v_dup := v_dup + 1; end if;
  end loop;
  update pipeline.reader_jobs set state = 'running', items_done = items_done + v_new, items_failed = items_failed + v_fail, heartbeat_at = now() where id = p_job;
  return jsonb_build_object('ok', true, 'recorded', v_new, 'repeated', v_dup);
end $fn$;
revoke all on function public.svc_reader_job_results_v1(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.svc_reader_job_results_v1(uuid, jsonb) to service_role;
comment on function public.svc_reader_job_results_v1(uuid, jsonb) is 'CF-247 s1574 (D8): record container results once per (evidence, route, reader version); a repeated item is counted, not written twice.';

create or replace function public.svc_reader_job_heartbeat_v1(p_job uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare j pipeline.reader_jobs%rowtype; h jsonb; v_stop boolean;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into j from pipeline.reader_jobs r where r.id = p_job for update;
  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'stop', true, 'code', 'JOB_NOT_LIVE'); end if;
  -- the kill switch and the route switch stop a running job at its next heartbeat
  v_stop := security.pipeline_num_v1('cloudflare_reader.on', 0) < 1 or security.pipeline_num_v1('cloudflare_reader.route_ondemand_' || j.route, 0) < 1;
  h := security.mdg_resource_heartbeat_v1('reader_job:' || p_job::text, (j.claim->>'claim_id')::uuid, (j.claim->>'generation')::bigint);
  if not coalesce((h->>'ok')::boolean, false) then v_stop := true; end if;
  update pipeline.reader_jobs set heartbeat_at = now(), state = case when v_stop then 'stopped' else state end, finished_at = case when v_stop then now() end where id = p_job;
  return jsonb_build_object('ok', not v_stop, 'stop', v_stop, 'claim', h);
end $fn$;
revoke all on function public.svc_reader_job_heartbeat_v1(uuid) from public, anon, authenticated;
grant execute on function public.svc_reader_job_heartbeat_v1(uuid) to service_role;
comment on function public.svc_reader_job_heartbeat_v1(uuid) is 'CF-247 s1574 (D8): renew a job''s claim on the same generation; the kill switch, the route switch or a stale claim stop it.';

create or replace function public.svc_reader_job_finish_v1(p_job uuid, p_ok boolean, p_wall_ms bigint, p_physical_stopped boolean) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare j pipeline.reader_jobs%rowtype; r jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into j from pipeline.reader_jobs x where x.id = p_job for update;
  if j.id is null then return jsonb_build_object('ok', false, 'code', 'NOT_FOUND'); end if;
  r := security.mdg_resource_settle_v1('reader_job:' || p_job::text, (j.claim->>'claim_id')::uuid, (j.claim->>'generation')::bigint, case when p_ok then 'done' else 'failed' end, coalesce(p_physical_stopped, true));
  update pipeline.reader_jobs set state = case when state = 'stopped' then 'stopped' when p_ok then 'done' else 'failed' end, wall_ms = p_wall_ms, finished_at = now(),
         estimated_usd = greatest(estimated_usd, coalesce(p_wall_ms, 0) / 3600000.0 * security.pipeline_num_v1('cloudflare_reader.usd_per_awake_hour', 0.22))  -- the larger of the per-item estimate and awake time
   where id = p_job;
  insert into pipeline.cloudflare_reader_runs (evidence_id, slot, requested_by, started_at, finished_at, status, wall_ms, estimated_usd, result, domain, admitted)
  select (select x.evidence_id from pipeline.reader_job_results x where x.job_id = p_job order by x.recorded_at limit 1), j.slot, j.requested_by, j.created_at, now(), case when p_ok then 'done' else 'failed' end, p_wall_ms,
         (select estimated_usd from pipeline.reader_jobs where id = p_job), jsonb_build_object('job_id', p_job, 'route', j.route, 'items', j.items_total, 'done', j.items_done, 'failed', j.items_failed), 'ondemand', 0
   where exists (select 1 from pipeline.reader_job_results x where x.job_id = p_job);
  -- (a job with no recorded item has no run row: cloudflare_reader_runs names one evidence item)
  return jsonb_build_object('ok', true, 'settle', r);
end $fn$;
revoke all on function public.svc_reader_job_finish_v1(uuid, boolean, bigint, boolean) from public, anon, authenticated;
grant execute on function public.svc_reader_job_finish_v1(uuid, boolean, bigint, boolean) to service_role;
comment on function public.svc_reader_job_finish_v1(uuid, boolean, bigint, boolean) is 'CF-247 s1574 (D8): finish a job: settle its claim, charge its cost (per item or awake time, the larger) and record it in cloudflare_reader_runs (domain ondemand).';

insert into pipeline.pilot_nonce_functions (function_name, note) values ('ondemand-reader-callback', 'CF-247 s1574 (D8): reader container job dispatch') on conflict do nothing;

create or replace function public.svc_reader_job_items_v1(p_evidence uuid[]) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('evidence_id', e.id, 'storage_path', e.storage_path, 'sha256', e.content_hash, 'page_url', e.source_url) order by e.id)
                     from pipeline.evidence_artifacts e where e.id = any (coalesce(p_evidence, '{}'::uuid[])) and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'), '[]'::jsonb);
end $fn$;
revoke all on function public.svc_reader_job_items_v1(uuid[]) from public, anon, authenticated;
grant execute on function public.svc_reader_job_items_v1(uuid[]) to service_role;
comment on function public.svc_reader_job_items_v1(uuid[]) is 'CF-247 s1574 (D8): the stored objects (path, SHA-256, page) a container job reads; the callback function signs one read-only URL for each.';

create or replace function security.reader_job_dispatch_v1(p_route text, p_evidence uuid[], p_settings jsonb, p_reader_version text, p_requested_by text, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- one call to ondemand-reader-callback (one-time nonce): it opens the job through the gate, signs one URL per object and posts the manifest to the gateway
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'route', p_route, 'evidence_ids', to_jsonb(p_evidence),
    'settings', coalesce(p_settings, '{}'::jsonb), 'reader_version', p_reader_version, 'requested_by', coalesce(p_requested_by, 'ondemand'), 'reason', coalesce(p_reason, 'not given')));
  return jsonb_build_object('dispatched', true, 'items', cardinality(p_evidence));
end $fn$;
revoke all on function security.reader_job_dispatch_v1(text, uuid[], jsonb, text, text, text) from public, anon, authenticated;
comment on function security.reader_job_dispatch_v1(text, uuid[], jsonb, text, text, text) is 'CF-247 s1574 (D8): start one reader container job through ondemand-reader-callback (the gate decides there).';

create or replace function security.reader_job_admit_fees_v1(p_job uuid, p_fence jsonb default null) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- the trusted caller's step after a fields job: each reading whose fee was found and whose CRICOS code is the course's own becomes a row for the native
-- GDAM writer (Stage 3: C26 period, C27 VET, C28 proof, locks, fence, C29, C30); the container never writes canonical data
declare j pipeline.reader_jobs%rowtype; v_rows jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('course_id', g.course_id, 'fee_year', (r.output->'fee'->>'year')::int, 'amount', (r.output->'fee'->>'amount')::numeric,
           'period', coalesce(r.output->>'fee_period', 'year'), 'source_id', security.coverage_sweep_source(c.provider_id), 'evidence_id', r.evidence_id,
           'row_text', r.output->'fee'->>'quote', 'source_fee_key', lower(r.output->>'cricos') || ':international:' || coalesce(r.output->'fee'->>'year', '') || ':' || coalesce(r.output->>'fee_period', 'year') || ':page',
           'notes', 'reader container job ' || p_job::text || ' (' || j.reader_version || '): ' || coalesce(r.output->'fee'->>'quote', ''))), '[]'::jsonb) into v_rows
    from pipeline.reader_job_results r
    join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
    join catalogue.courses c on c.id = g.course_id
   where r.job_id = p_job and r.status = 'ok' and r.output->'fee' is not null and jsonb_typeof(r.output->'fee') = 'object'
     and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null;
  return security.native_fee_admit_v1(v_rows, p_fence, 'reader_job:' || p_job::text);
end $fn$;
revoke all on function security.reader_job_admit_fees_v1(uuid, jsonb) from public, anon, authenticated;
comment on function security.reader_job_admit_fees_v1(uuid, jsonb) is 'CF-247 s1574 (D8): admit a fields job''s readings through the native GDAM writer (CRICOS on the page must be the course''s own).';

do $post$
begin
  if exists (select 1 from pipeline.platform_toolset_settings where key like 'cloudflare_reader.route_ondemand_%' and (value #>> '{}')::numeric <> 0) then
    raise exception 's1574 post-check: an ondemand route switch is on';
  end if;
  raise notice 's1574 post-check: 5 ondemand route switches off; slots setting range up to 16';
end $post$;
