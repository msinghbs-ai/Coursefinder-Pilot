-- CF-247 s1577 (S1-Build, 3 Dec 2026). DR-1 Step 1: the reader container takes all on-demand parsing with no gate (Platform Admin direction 16:21 AEDT,
-- major design revision DR-1 to v7.1 and GDAM: execution substrate; "the container route is NOT subject to activation gating").
-- Replaces: security.reader_job_open_v1 (the ondemand domain loses its route switches, budget gate and yield breaker; a spend alert warns instead),
--           public.svc_reader_job_heartbeat_v1 (a route switch no longer stops a job), public.svc_reader_job_results_v1 (counts repeated items),
--           public.svc_reader_job_items_v1 (each item names its university, for per-university mappings).
-- Retires: the D8 ondemand route switches, budget gate and yield breaker as gates (the settings stay, shown on Settings, read by nothing that refuses work).
--
--   Kept (audit, not gating): every job and item in pipeline.reader_jobs and reader_job_results, checkpointed Durable Object execution that resumes after
--   a restart, per-item idempotency (evidence, route, reader version), signed callbacks, spend recording in cloudflare_reader_runs. Kept as safety, not
--   as a gate: the platform kill switch cloudflare_reader.on (it also stops the other container routes), the job size and a free slot.
--   New: public.svc_ondemand_submit_v1 (SS-Pilot and S1 call it: a university, a route, evidence ids or a pilot tag, a mapping snapshot; returns the job
--   ids at once), pipeline.reader_submissions, pipeline.ondemand_job_status and public.svc_ondemand_jobs_v1 (state, items done, failed, running,
--   repeated, wall time, cost). Spend alert: pipeline.enrichment_flags reader_spend_alert (soft, warns, never blocks) when the day passes
--   cloudflare_reader.spend_alert_usd_day.
-- No cron or scheduled job is added; the maintenance pause stays on for scheduled enrichment. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('security.reader_job_open_v1(text,int,text,text,text,text)'::regprocedure)) <> 'e917d5e30e93642a191b5c87043b89bc' then
    raise exception 's1577 pre-check: reader_job_open_v1 is not the expected definition'; end if;
  if md5(pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure)) <> 'a3dd1d80f9510697d5b76e91b813eb47' then
    raise exception 's1577 pre-check: svc_reader_job_heartbeat_v1 is not the expected definition'; end if;
  if md5(pg_get_functiondef('public.svc_reader_job_results_v1(uuid,jsonb)'::regprocedure)) <> '781ca41d010363a0a66333d20d9d66cb' then
    raise exception 's1577 pre-check: svc_reader_job_results_v1 is not the expected definition'; end if;
  if md5(pg_get_functiondef('public.svc_reader_job_items_v1(uuid[])'::regprocedure)) <> 'fdc87db30952eb40236416762d4c864d' then
    raise exception 's1577 pre-check: svc_reader_job_items_v1 is not the expected definition'; end if;
end $pre$;

-- the ondemand route on (Platform Admin, DR-1 Step 1); slots up to the gateway's 16; the spend alert threshold
update pipeline.platform_toolset_settings set value = to_jsonb(1), updated_at = now(),
       reason = 'DR-1 Step 1 (Platform Admin 3 Dec 2026 16:21 AEDT): the container takes all on-demand parsing with no gate'
 where toolset_key = 'pipeline' and key in ('cloudflare_reader.route_ondemand', 'cloudflare_reader.route_ondemand_pdf_tables', 'cloudflare_reader.route_ondemand_fields_v1',
                                            'cloudflare_reader.route_ondemand_calendar_v1', 'cloudflare_reader.route_ondemand_crawl_page', 'cloudflare_reader.route_ondemand_reparse');
update pipeline.platform_toolset_settings set value = to_jsonb(16), updated_at = now(), reason = 'DR-1 Step 1: every gateway slot may take an on-demand job'
 where toolset_key = 'pipeline' and key = 'cloudflare_reader.slots';
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'cloudflare_reader.spend_alert_usd_day', 'Reader container: spend alert a day',
   'When the day''s container spend passes this figure a soft alert is raised. It warns and never stops work (DR-1); idle shutdown after 5 minutes keeps the cost down.',
   'number', to_jsonb(10), 0.5, 100, 'USD', 3492, 'Job sizes', 'security.reader_job_open_v2 (s1577)', 'CF-247 s1577 (DR-1 Step 1)')
on conflict do nothing;

alter table pipeline.reader_jobs add column if not exists items_repeated int not null default 0;
comment on column pipeline.reader_jobs.items_repeated is 'CF-247 s1577: results the container sent again for an item already recorded (counted, never written twice); 0 after a restart proves no repeat.';

create table if not exists pipeline.reader_submissions (
  job_id uuid primary key,
  provider_ids uuid[] not null default '{}',
  route text not null,
  pilot_tag text,
  items int not null,
  reader_version text not null,
  requested_by text not null,
  reason text not null,
  submitted_at timestamptz not null default now()
);
comment on table pipeline.reader_submissions is 'CF-247 s1577 (DR-1): one on-demand container submission (svc_ondemand_submit_v1): its job id is known before the gateway opens the job, so a caller can follow it at once.';
alter table pipeline.reader_submissions enable row level security;
revoke all on table pipeline.reader_submissions from public, anon, authenticated;

-- open a job; for the ondemand domain the only checks are the platform kill switch, a known route, the job size and a free slot
create or replace function security.reader_job_open_v2(p_job uuid, p_route text, p_items int, p_reader_version text, p_settings_sha256 text, p_requested_by text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_id uuid := coalesce(p_job, gen_random_uuid()); v_why text; v_slot text; v_claim jsonb; v_cost numeric; v_day numeric; v_slots int; v_alert numeric;
begin
  if exists (select 1 from pipeline.reader_jobs j where j.id = v_id) then
    return (select jsonb_build_object('job_id', j.id, 'state', j.state, 'refused', j.refused, 'slot', j.slot, 'claim', j.claim, 'estimated_usd', j.estimated_usd, 'repeat', true)
              from pipeline.reader_jobs j where j.id = v_id);  -- idempotent per job id
  end if;
  v_cost := coalesce(p_items, 0) * security.pipeline_num_v1('cloudflare_reader.usd_per_item', 0.0005);
  v_why := case
    when security.pipeline_num_v1('cloudflare_reader.on', 0) < 1 then 'HELD:CONTAINER_OFF'  -- the platform kill switch (safety, not a gate)
    when p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse') then 'HELD:UNKNOWN_ROUTE'
    when coalesce(p_items, 0) < 1 or p_items > security.pipeline_num_v1('cloudflare_reader.job_items_max', 2000) then 'HELD:JOB_SIZE'
  end;
  if v_why is null then
    v_slots := greatest(1, least(security.pipeline_num_v1('cloudflare_reader.slots', 16)::int, 16));  -- fixed: the gateway lists 16 slots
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
  -- spend alert (DR-1): warns, never blocks
  if v_why is null then
    select coalesce(sum(estimated_usd), 0) into v_day from pipeline.reader_jobs
     where created_at >= date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne';  -- fixed: the platform day
    v_alert := security.pipeline_num_v1('cloudflare_reader.spend_alert_usd_day', 10);
    if v_day > v_alert then
      insert into pipeline.enrichment_flags (entity, entity_key, field, reason_code, reason, source, kind, state, raised_by_kind, evidence, flagged_at, first_flagged_at, updated_at)
      values ('reader_container', 'spend:' || (now() at time zone 'Australia/Melbourne')::date, 'ondemand', 'reader_spend_alert',
              format('Reader container spend today is US$%s, past the alert of US$%s. Work continues (DR-1: no gate).', round(v_day, 2), v_alert),
              'reader_job_open_v2', 'soft', 'raised', 'auto', jsonb_build_object('usd_today', round(v_day, 4), 'alert_usd', v_alert, 'job', v_id), now(), now(), now())
      on conflict (entity, entity_key, field, reason_code) do update set evidence = excluded.evidence, reason = excluded.reason, updated_at = now();
    end if;
  end if;
  return jsonb_build_object('job_id', v_id, 'state', case when v_why is null then 'open' else 'refused' end, 'refused', v_why, 'slot', v_slot, 'claim', v_claim, 'estimated_usd', v_cost);
end $fn$;
revoke all on function security.reader_job_open_v2(uuid, text, int, text, text, text, text) from public, anon, authenticated;
comment on function security.reader_job_open_v2(uuid, text, int, text, text, text, text) is
  'CF-247 s1577 (DR-1): open one reader container job, idempotent per job id. No route switch, budget gate or yield breaker; the kill switch, job size and a free slot remain; a spend alert warns.';

create or replace function security.reader_job_open_v1(p_route text, p_items int, p_reader_version text, p_settings_sha256 text, p_requested_by text, p_reason text)
returns jsonb language sql security definer set search_path = '' as $fn$
  select security.reader_job_open_v2(null, p_route, p_items, p_reader_version, p_settings_sha256, p_requested_by, p_reason)
$fn$;
revoke all on function security.reader_job_open_v1(text, int, text, text, text, text) from public, anon, authenticated;
comment on function security.reader_job_open_v1(text, int, text, text, text, text) is 'CF-247 s1574, s1577: open a reader container job with a new id (security.reader_job_open_v2).';

create or replace function public.svc_reader_job_open_v2(p_job uuid, p_route text, p_items int, p_reader_version text, p_settings_sha256 text, p_requested_by text, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.reader_job_open_v2(p_job, p_route, p_items, p_reader_version, p_settings_sha256, p_requested_by, p_reason);
end $fn$;
revoke all on function public.svc_reader_job_open_v2(uuid, text, int, text, text, text, text) from public, anon, authenticated;
grant execute on function public.svc_reader_job_open_v2(uuid, text, int, text, text, text, text) to service_role;
comment on function public.svc_reader_job_open_v2(uuid, text, int, text, text, text, text) is 'CF-247 s1577: service entry point to security.reader_job_open_v2 (the job id chosen by the submission).';

-- heartbeat: only the kill switch or a stale claim stops a job (a route switch no longer does)
create or replace function public.svc_reader_job_heartbeat_v1(p_job uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare j pipeline.reader_jobs%rowtype; h jsonb; v_stop boolean;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into j from pipeline.reader_jobs r where r.id = p_job for update;
  if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'stop', true, 'code', 'JOB_NOT_LIVE'); end if;
  v_stop := security.pipeline_num_v1('cloudflare_reader.on', 0) < 1;  -- the platform kill switch
  h := security.mdg_resource_heartbeat_v1('reader_job:' || p_job::text, (j.claim->>'claim_id')::uuid, (j.claim->>'generation')::bigint);
  if not coalesce((h->>'ok')::boolean, false) then v_stop := true; end if;
  update pipeline.reader_jobs set heartbeat_at = now(), state = case when v_stop then 'stopped' else state end, finished_at = case when v_stop then now() end where id = p_job;
  return jsonb_build_object('ok', not v_stop, 'stop', v_stop, 'claim', h);
end $fn$;

-- results: each item once; a repeat is counted on the job (restart proof)
create or replace function public.svc_reader_job_results_v1(p_job uuid, p_results jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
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
  update pipeline.reader_jobs set state = 'running', items_done = items_done + v_new, items_failed = items_failed + v_fail, items_repeated = items_repeated + v_dup, heartbeat_at = now()
   where id = p_job;
  return jsonb_build_object('ok', true, 'recorded', v_new, 'repeated', v_dup);
end $fn$;

-- items: each names its university, so a job can carry one mapping per university
create or replace function public.svc_reader_job_items_v1(p_evidence uuid[]) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('evidence_id', e.id, 'storage_path', e.storage_path, 'sha256', e.content_hash, 'page_url', e.source_url,
                                                       'provider_id', coalesce(c.provider_id, case when e.metadata->>'provider_id' ~ '^[0-9a-f-]{36}$' then (e.metadata->>'provider_id')::uuid end)) order by e.id)
                     from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id
                    where e.id = any (coalesce(p_evidence, '{}'::uuid[])) and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'), '[]'::jsonb);
end $fn$;

-- submit: SS-Pilot and S1 call this; it returns the job ids at once and dispatches each chunk through the callback function
create or replace function public.svc_ondemand_submit_v1(p_provider uuid, p_route text, p_evidence uuid[] default null, p_pilot_tag text default null,
                                                         p_mapping jsonb default null, p_fee_year int default null, p_reason text default null,
                                                         p_reader_version text default null, p_providers uuid[] default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_ids uuid[]; v_provs uuid[]; v_max int; v_jobs jsonb := '[]'::jsonb; v_job uuid; v_chunk uuid[]; i int; v_settings jsonb; v_maps jsonb; v_ver text; v_year int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: unknown route %', p_route using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  v_provs := coalesce(p_providers, '{}'::uuid[]) || case when p_provider is not null then array[p_provider] else '{}'::uuid[] end;
  if p_evidence is not null then
    v_ids := p_evidence;
  elsif coalesce(btrim(p_pilot_tag), '') <> '' then
    select array_agg(e.id order by e.id) into v_ids
      from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id
     where e.metadata->>'pilot' = any (string_to_array(replace(p_pilot_tag, ' ', ''), ','))
       and (cardinality(v_provs) = 0 or coalesce(c.provider_id, case when e.metadata->>'provider_id' ~ '^[0-9a-f-]{36}$' then (e.metadata->>'provider_id')::uuid end) = any (v_provs))
       and e.storage_path is not null
       and case when p_route = 'calendar_v1' then e.metadata->>'source_kind' = 'academic_calendar'
                when p_route = 'fields_v1' then e.entity_id is not null and e.storage_path not like '%/schedules/%'
                else true end;
  else
    raise exception 'INVALID_INPUT: give evidence ids or a pilot tag' using errcode = '22023';
  end if;
  if coalesce(cardinality(v_ids), 0) = 0 then return jsonb_build_object('jobs', '[]'::jsonb, 'items', 0, 'note', 'no stored evidence matched'); end if;
  -- a mapping snapshot: given, or each university's latest mapping (qualified or active first, else its draft)
  if p_mapping is not null and p_mapping ? 'by_provider' then v_maps := p_mapping->'by_provider';
  elsif p_mapping is null then
    select coalesce(jsonb_object_agg(z.provider_id::text, z.mapping), '{}'::jsonb) into v_maps from (
      select distinct on (m.provider_id) m.provider_id, m.mapping from pipeline.uni_adapter_mapping_versions m
       where m.provider_id in (select coalesce(c.provider_id, case when e.metadata->>'provider_id' ~ '^[0-9a-f-]{36}$' then (e.metadata->>'provider_id')::uuid end)
                                 from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id where e.id = any (v_ids))
       order by m.provider_id, (m.state in ('qualified', 'active')) desc, m.version desc) z;
  end if;
  v_year := coalesce(p_fee_year, extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1);  -- fixed: next year's fees by default
  v_settings := jsonb_build_object('fee_year', v_year) || case when v_maps is not null then jsonb_build_object('mappings', v_maps) else jsonb_build_object('mapping', p_mapping) end;
  v_ver := coalesce(nullif(btrim(p_reader_version), ''), replace(p_route, '_', '-') || '@s1577');
  v_max := security.pipeline_num_v1('cloudflare_reader.job_items_max', 2000)::int;
  i := 1;
  while i <= cardinality(v_ids) loop
    v_chunk := v_ids[i : i + v_max - 1];
    v_job := gen_random_uuid();
    insert into pipeline.reader_submissions (job_id, provider_ids, route, pilot_tag, items, reader_version, requested_by, reason)
    values (v_job, v_provs, p_route, nullif(btrim(p_pilot_tag), ''), cardinality(v_chunk), v_ver, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user), p_reason);
    perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', p_route, 'evidence_ids', to_jsonb(v_chunk),
      'settings', v_settings, 'reader_version', v_ver, 'requested_by', 'ondemand-submit', 'reason', p_reason));
    v_jobs := v_jobs || to_jsonb(v_job);
    i := i + v_max;
  end loop;
  return jsonb_build_object('jobs', v_jobs, 'items', cardinality(v_ids), 'route', p_route, 'reader_version', v_ver, 'fee_year', v_year,
                            'mappings', coalesce((select jsonb_agg(k) from jsonb_object_keys(coalesce(v_maps, '{}'::jsonb)) k), '[]'::jsonb),
                            'status', 'select public.svc_ondemand_jobs_v1(<job id>)');
end $fn$;
revoke all on function public.svc_ondemand_submit_v1(uuid, text, uuid[], text, jsonb, int, text, text, uuid[]) from public, anon, authenticated;
grant execute on function public.svc_ondemand_submit_v1(uuid, text, uuid[], text, jsonb, int, text, text, uuid[]) to service_role;
comment on function public.svc_ondemand_submit_v1(uuid, text, uuid[], text, jsonb, int, text, text, uuid[]) is
  'CF-247 s1577 (DR-1 Step 1): submit on-demand container parsing (fields_v1, pdf_tables, calendar_v1, crawl_page, reparse) for stored evidence (ids or a pilot tag) with a mapping snapshot; returns the job ids at once. No gate; every job and item is recorded.';

create or replace view pipeline.ondemand_job_status as
select s.job_id, s.route, s.reader_version, s.pilot_tag, s.provider_ids, s.items, s.submitted_at, s.reason,
       coalesce(j.state, 'submitted') state, j.refused, j.slot, coalesce(j.items_done, 0) items_done, coalesce(j.items_failed, 0) items_failed,
       case when j.state in ('open', 'running') then greatest(s.items - coalesce(j.items_done, 0), 0) else 0 end items_running,
       coalesce(j.items_repeated, 0) items_repeated, j.wall_ms, j.estimated_usd, j.heartbeat_at, j.finished_at
  from pipeline.reader_submissions s left join pipeline.reader_jobs j on j.id = s.job_id;
comment on view pipeline.ondemand_job_status is 'CF-247 s1577 (DR-1): each on-demand container submission with its job state, items done, failed, running and repeated, wall time and cost.';
revoke all on pipeline.ondemand_job_status from public, anon, authenticated;

create or replace function public.svc_ondemand_jobs_v1(p_job uuid default null, p_limit int default 20) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(v) order by v.submitted_at desc) from (select * from pipeline.ondemand_job_status st
                    where p_job is null or st.job_id = p_job order by st.submitted_at desc limit greatest(1, least(coalesce(p_limit, 20), 200))) v), '[]'::jsonb);  -- fixed: a page of jobs
end $fn$;
revoke all on function public.svc_ondemand_jobs_v1(uuid, int) from public, anon, authenticated;
grant execute on function public.svc_ondemand_jobs_v1(uuid, int) to service_role;
comment on function public.svc_ondemand_jobs_v1(uuid, int) is 'CF-247 s1577 (DR-1): status of on-demand container jobs (one, or the latest page).';

do $post$
begin
  if security.pipeline_num_v1('cloudflare_reader.route_ondemand', 0) < 1 then raise exception 's1577 post-check: the ondemand route is not on'; end if;
  raise notice 's1577 post-check: open_v2 md5 %, heartbeat md5 %', md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,int,text,text,text,text)'::regprocedure)),
    md5(pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure));
end $post$;
