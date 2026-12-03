-- CF-247 s1579 (S1-Build, 3 Dec 2026). DR-1 Step 2 a to c (Platform Admin direction 16:21 AEDT): durable leased work rows for edge work, run-id
-- correlation and a response harvest every minute, with a per-function alert on runtime kills shown on the ops pulse.
-- Replaces: pipeline.svc_pilot_submit_nonce (adds the x-run-id header and a durable pipeline.edge_invocations row with lease and attempt);
--           security.ops_pulse_refresh_v1 (one in-place addition: the edge_runtime section); the run_kind and source checks of
--           pipeline.process_run_outcomes (widened, in one statement each, to take edge invocations).
-- Retires: nothing (pipeline.edge_request_log, the 50,000-slot ring, is kept beside the durable rows). Only functions marked retry_on_kill
--          (coverage-sweep) are retried; a pilot or temporary function never is, so no Firecrawl call is repeated by a retry it did not ask for.
--
--   Evidence (24 h to 16:25 AEDT): 313 requests killed by the per-worker CPU limit (HTTP 546), 236 of them coverage-sweep, 203 killed together
--   with others in one worker; process_run_outcomes recorded 25 of the 236; net._http_response keeps answers about 6 hours. From here every edge
--   call made through svc_pilot_submit_nonce has a row: its x-run-id, function, mode, body (for a retry, up to edge.retry_body_max_bytes), attempt,
--   lease (the call's time-out plus edge.lease_grace_seconds) and outcome. security.edge_invocations_harvest_v1 (job edge-response-harvest, every
--   minute) reads each answer before it is gone: 2xx completed (or failed when the body says ok false), 546 or "CPU Time exceeded" or
--   WORKER_RESOURCE_LIMIT killed_by_runtime, 504 idle_timeout, other failed, and no answer past the lease killed_by_runtime (no item stays running
--   past its lease, C35). A killed or idle call with a stored body and attempts left is retried after edge.retry_backoff_seconds, doubling; a body
--   carrying a one-time token is not retried (abandoned). Each outcome is written to process_run_outcomes (run_kind edge). A function with
--   edge.cpu_alert_count kills in the last hour raises a hard flag edge_runtime_killed (released when an hour passes clean).
--   pipeline.edge_runtime_kills_v1 joins each kill to its lane or rule run by request id (C34).
-- One job added (edge-response-harvest), catalogued (G1); active jobs 10 to 11 (cap 140). Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('pipeline.svc_pilot_submit_nonce(text,jsonb)'::regprocedure)) <> '5ea5b5f8c20b934645dca7f0211db658' then
    raise exception 's1579 pre-check: svc_pilot_submit_nonce is not the expected definition'; end if;
  if md5(pg_get_functiondef('security.ops_pulse_refresh_v1()'::regprocedure)) <> 'e5c9cb5d418df34456cd809ff21fae75' then
    raise exception 's1579 pre-check: ops_pulse_refresh_v1 is not the expected definition'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.edge_harvest', 'Edge harvest: calls a minute', 'How many edge calls the harvest reads each minute.', 'number', to_jsonb(500), 10, 5000, 'calls', 3500,
   'Job sizes', 'security.edge_invocations_harvest_v1 (s1579)', 'CF-247 s1579 (DR-1 Step 2)'),
  ('pipeline', 'edge.lease_grace_seconds', 'Edge call: lease grace', 'Seconds past a call''s time-out before a call with no answer is recorded as killed by the runtime.', 'number', to_jsonb(60), 10, 600, 'seconds', 3501,
   'Job sizes', 'pipeline.svc_pilot_submit_nonce (s1579)', 'CF-247 s1579 (DR-1 Step 2)'),
  ('pipeline', 'edge.retry_max', 'Edge call: attempts', 'How many times a call killed by the runtime or idle-timed-out is tried in all.', 'number', to_jsonb(3), 1, 6, 'attempts', 3502,
   'Job sizes', 'security.edge_invocations_harvest_v1 (s1579)', 'CF-247 s1579 (DR-1 Step 2)'),
  ('pipeline', 'edge.retry_backoff_seconds', 'Edge call: first retry wait', 'Seconds before the first retry; each later retry waits twice as long.', 'number', to_jsonb(60), 10, 3600, 'seconds', 3503,
   'Job sizes', 'security.edge_invocations_harvest_v1 (s1579)', 'CF-247 s1579 (DR-1 Step 2)'),
  ('pipeline', 'edge.retry_body_max_bytes', 'Edge call: largest retryable body', 'A call body up to this size is kept so the call can be retried.', 'number', to_jsonb(16384), 1024, 262144, 'bytes', 3504,
   'Job sizes', 'pipeline.svc_pilot_submit_nonce (s1579)', 'CF-247 s1579 (DR-1 Step 2)'),
  ('pipeline', 'edge.cpu_alert_count', 'Edge alert: kills an hour', 'Runtime kills (HTTP 546, CPU time exceeded, or no answer past the lease) of one function in the last hour that raise its alert.', 'number', to_jsonb(1), 1, 100, 'calls', 3505,
   'Job sizes', 'security.edge_invocations_harvest_v1 (s1579)', 'CF-247 s1579 (DR-1 Step 2)')
on conflict do nothing;

-- which functions are retried after a runtime kill: only those marked here (coverage-sweep, whose work is leased and metered); a pilot or
-- temporary function is never retried on its own
alter table pipeline.pilot_nonce_functions add column if not exists retry_on_kill boolean not null default false;
comment on column pipeline.pilot_nonce_functions.retry_on_kill is 'CF-247 s1579 (DR-1): a call of this function killed by the runtime is retried with backoff by the edge harvest.';
update pipeline.pilot_nonce_functions set retry_on_kill = true where function_name = 'coverage-sweep';

create table if not exists pipeline.edge_invocations (
  request_id bigint primary key,
  run_id uuid not null,
  function_name text not null,
  mode text,
  body jsonb,
  attempt int not null default 1,
  retry_of bigint,
  sent_at timestamptz not null default now(),
  lease_until timestamptz not null,
  state text not null default 'sent' check (state in ('sent', 'completed', 'failed', 'killed_by_runtime', 'idle_timeout', 'retry_scheduled', 'retried', 'abandoned')),
  http_status int,
  detail text,
  next_retry_at timestamptz,
  harvested_at timestamptz
);
comment on table pipeline.edge_invocations is 'CF-247 s1579 (DR-1): one durable row per edge call made through svc_pilot_submit_nonce: x-run-id, function, mode, attempt, lease and recorded outcome; the harvest reads each answer before net._http_response drops it.';
alter table pipeline.edge_invocations enable row level security;
revoke all on table pipeline.edge_invocations from public, anon, authenticated;
create index if not exists edge_invocations_open_idx on pipeline.edge_invocations (lease_until) where state in ('sent', 'retry_scheduled');
create index if not exists edge_invocations_fn_idx on pipeline.edge_invocations (function_name, sent_at desc);
create index if not exists edge_invocations_run_idx on pipeline.edge_invocations (run_id);

-- one-time edge call: unchanged, plus the x-run-id header and the durable row
create or replace function pipeline.svc_pilot_submit_nonce(p_function text, p_body jsonb default '{}'::jsonb) returns bigint
language plpgsql security definer set search_path to 'pipeline', 'net', 'public', 'extensions' as $function$
declare v_nonce uuid := extensions.gen_random_uuid(); v_run uuid := extensions.gen_random_uuid(); v_id bigint; v_base text; v_timeout int; v_body jsonb := coalesce(p_body, '{}'::jsonb);
begin
  if not exists (select 1 from pipeline.pilot_nonce_functions f where f.function_name = p_function) then raise exception 'one-time Edge function is not allowlisted'; end if;
  insert into pipeline.pilot_edge_nonces(id, function_name, expires_at) values (v_nonce, p_function, now() + interval '5 minutes');
  v_base := public.coursefinder_runtime_edge_base_url();
  if v_base is null then raise exception 'runtime Edge base URL missing'; end if;
  v_timeout := case when p_function = 'layer3-work-dispatch' then 300000 else 120000 end;  -- fixed: API time-outs, unchanged
  select net.http_post(url := rtrim(v_base, '/') || '/' || p_function,
                       headers := jsonb_build_object('content-type', 'application/json', 'x-cf-run-nonce', v_nonce::text, 'x-run-id', v_run::text),
                       body := v_body, timeout_milliseconds := v_timeout) into v_id;
  perform pipeline.edge_request_note(v_id, p_function, v_body->>'mode');
  insert into pipeline.edge_invocations (request_id, run_id, function_name, mode, body, attempt, retry_of, lease_until)
  values (v_id, v_run, p_function, nullif(v_body->>'mode', ''),
          case when octet_length(v_body::text) <= security.pipeline_num_v1('edge.retry_body_max_bytes', 16384) then v_body end,
          coalesce(nullif(current_setting('edge.attempt', true), '')::int, 1), nullif(current_setting('edge.retry_of', true), '')::bigint,
          now() + make_interval(secs => v_timeout / 1000 + security.pipeline_num_v1('edge.lease_grace_seconds', 60)))
  on conflict (request_id) do nothing;
  return v_id;
end $function$;

alter table pipeline.process_run_outcomes drop constraint process_run_outcomes_run_kind_check, add constraint process_run_outcomes_run_kind_check check (run_kind = any (array['lane', 'rule', 'edge']));
alter table pipeline.process_run_outcomes drop constraint process_run_outcomes_source_check, add constraint process_run_outcomes_source_check check (source = any (array['result', 'worker_response', 'missing', 'edge_harvest']));

create or replace function security.edge_invocations_harvest_v1(p_limit int default 500) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_n int := 0; v_retry int := 0; v_raised int := 0; v_released int := 0; r record; v_max int; v_back int; f record;
begin
  if not pg_try_advisory_xact_lock(hashtext('cf247 edge harvest')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;  -- fixed: one pass at a time
  v_max := security.pipeline_num_v1('edge.retry_max', 3)::int; v_back := security.pipeline_num_v1('edge.retry_backoff_seconds', 60)::int;
  -- 1 outcomes: an answer, or no answer past the lease
  for r in
    select i.request_id, i.function_name, i.mode, i.attempt, i.body, h.status_code, h.error_msg, left(h.content::text, 2000) content, (h.id is not null) got
      from pipeline.edge_invocations i left join net._http_response h on h.id = i.request_id
     where i.state = 'sent' and (h.id is not null or i.lease_until < now())
     order by i.request_id limit greatest(1, least(coalesce(p_limit, 500), 5000))  -- fixed: one pass's ceiling
  loop
    update pipeline.edge_invocations i set harvested_at = now(), http_status = r.status_code,
           state = case
             when r.got and (r.status_code = 546 or r.content ilike '%CPU Time exceeded%' or r.content ilike '%WORKER_RESOURCE_LIMIT%') then 'killed_by_runtime'
             when r.got and r.status_code = 504 then 'idle_timeout'
             when r.got and r.status_code between 200 and 299 and r.content !~* '"ok"\s*:\s*false' then 'completed'
             when r.got then 'failed'
             else 'killed_by_runtime' end,
           detail = case when not r.got then 'no answer past the lease' else left(coalesce(r.error_msg, substring(r.content from 1 for 300)), 300) end
     where i.request_id = r.request_id;
    insert into pipeline.process_run_outcomes (run_kind, run_id, code, started_at, request_id, http_status, source, examined, produced, produced_kind, held_by_reason, refused, failed, raw)
    select 'edge', i.request_id, i.function_name || coalesce(':' || i.mode, ''), i.sent_at, i.request_id, i.http_status, 'edge_harvest',
           (security.try_jsonb_v1(r.content)->>'examined')::numeric, 0, null, '{}'::jsonb, 0, case when i.state = 'completed' then 0 else 1 end,
           jsonb_build_object('state', i.state, 'detail', i.detail, 'attempt', i.attempt, 'run_id', i.run_id)
      from pipeline.edge_invocations i where i.request_id = r.request_id
    on conflict (run_kind, run_id) do nothing;
    v_n := v_n + 1;
  end loop;
  -- 2 retries: a killed or idle call with a stored body and attempts left; a body with a one-time token is abandoned
  update pipeline.edge_invocations i
     set state = case when i.body is null or i.body ? 'token' or i.attempt >= v_max or not coalesce(nf.retry_on_kill, false) then 'abandoned' else 'retry_scheduled' end,
         next_retry_at = case when i.body is null or i.body ? 'token' or i.attempt >= v_max or not coalesce(nf.retry_on_kill, false) then null
                              else now() + make_interval(secs => v_back * power(2, i.attempt - 1)::int) end,
         detail = coalesce(i.detail, '') || case when not coalesce(nf.retry_on_kill, false) then ' (function not retried on a kill)' when i.body ? 'token' then ' (one-time token: not retried)'
                                                 when i.body is null then ' (body not kept: not retried)' when i.attempt >= v_max then ' (attempts used)' else '' end
    from pipeline.pilot_nonce_functions nf
   where nf.function_name = i.function_name and i.state in ('killed_by_runtime', 'idle_timeout') and i.next_retry_at is null
     and i.harvested_at > now() - interval '1 day';  -- fixed: a kill older than a day is history, not work
  for r in select i.request_id, i.function_name, i.body, i.attempt from pipeline.edge_invocations i where i.state = 'retry_scheduled' and i.next_retry_at <= now() order by i.next_retry_at limit 50 loop  -- fixed: retries a pass (a safety bound)
    perform set_config('edge.attempt', (r.attempt + 1)::text, true); perform set_config('edge.retry_of', r.request_id::text, true);
    perform pipeline.svc_pilot_submit_nonce(r.function_name, r.body);
    perform set_config('edge.attempt', '', true); perform set_config('edge.retry_of', '', true);
    update pipeline.edge_invocations set state = 'retried' where request_id = r.request_id;
    v_retry := v_retry + 1;
  end loop;
  -- 3 the per-function alert
  for f in select i.function_name, count(*) n, max(i.harvested_at) last_at from pipeline.edge_invocations i
            where i.state in ('killed_by_runtime', 'retry_scheduled', 'retried', 'abandoned') and i.detail is not null and i.harvested_at > now() - interval '1 hour'  -- fixed: the alert counts the last hour (DR-1)
              and (i.http_status = 546 or i.detail ilike '%cpu time%' or i.detail ilike '%resource_limit%' or i.detail like 'no answer past the lease%')
            group by 1 having count(*) >= security.pipeline_num_v1('edge.cpu_alert_count', 1) loop
    insert into pipeline.enrichment_flags (entity, entity_key, field, reason_code, reason, source, kind, state, raised_by_kind, evidence, flagged_at, first_flagged_at, updated_at)
    values ('edge_function', f.function_name, 'runtime', 'edge_runtime_killed', format('%s edge calls of %s were killed by the runtime in the last hour.', f.n, f.function_name),
            'edge-response-harvest', 'hard', 'raised', 'auto', jsonb_build_object('kills_last_hour', f.n, 'last_at', f.last_at), now(), now(), now())
    on conflict (entity, entity_key, field, reason_code) do update set state = 'raised', reason = excluded.reason, evidence = excluded.evidence, updated_at = now(), released_at = null
     where pipeline.enrichment_flags.state <> 'raised' or pipeline.enrichment_flags.evidence is distinct from excluded.evidence;
    v_raised := v_raised + 1;
  end loop;
  update pipeline.enrichment_flags g set state = 'released', released_at = now(), released_by = 'edge-response-harvest', release_kind = 'auto', release_reason = 'an hour with no runtime kill', updated_at = now()
   where g.entity = 'edge_function' and g.reason_code = 'edge_runtime_killed' and g.state = 'raised'
     and not exists (select 1 from pipeline.edge_invocations i where i.function_name = g.entity_key and i.harvested_at > now() - interval '1 hour'
                        and (i.http_status = 546 or i.detail ilike '%cpu time%' or i.detail ilike '%resource_limit%' or i.detail like 'no answer past the lease%'));
  get diagnostics v_released = row_count;
  return jsonb_build_object('harvested', v_n, 'retried', v_retry, 'alerts', v_raised, 'released', v_released);
end $fn$;
revoke all on function security.edge_invocations_harvest_v1(int) from public, anon, authenticated;
comment on function security.edge_invocations_harvest_v1(int) is 'CF-247 s1579 (DR-1): record each edge call''s outcome before its answer is dropped, retry runtime kills with backoff, and raise or release the per-function runtime-kill alert.';

create or replace function public.svc_edge_heartbeat_v1(p_run uuid, p_seconds int default null) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- a long call can extend its own lease (the edge wall limit still applies)
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  update pipeline.edge_invocations set lease_until = greatest(lease_until, now() + make_interval(secs => coalesce(p_seconds, security.pipeline_num_v1('edge.lease_grace_seconds', 60)::int)))
   where run_id = p_run and state = 'sent';
  return jsonb_build_object('ok', found);
end $fn$;
revoke all on function public.svc_edge_heartbeat_v1(uuid, int) from public, anon, authenticated;
grant execute on function public.svc_edge_heartbeat_v1(uuid, int) to service_role;
comment on function public.svc_edge_heartbeat_v1(uuid, int) is 'CF-247 s1579 (DR-1): an edge call extends its own lease by its x-run-id.';

create or replace view pipeline.edge_runtime_kills_v1 as
select i.request_id, i.run_id, i.function_name, i.mode, i.attempt, i.retry_of, i.state, i.http_status, i.detail, i.sent_at, i.harvested_at,
       l.id lane_run_id, coalesce(l.lane_code, l.lane) lane, a.id rule_run_id, a.rule_code
  from pipeline.edge_invocations i
  left join pipeline.coverage_lane_runs l on btrim(coalesce(l.result, '')) = i.request_id::text
  left join pipeline.admission_rule_runs a on btrim(coalesce(a.result, '')) = i.request_id::text
 where i.http_status = 546 or i.state in ('killed_by_runtime', 'idle_timeout') or i.detail ilike '%cpu time%' or i.detail ilike '%resource_limit%';
comment on view pipeline.edge_runtime_kills_v1 is 'CF-247 s1579 (DR-1, C34): each edge call killed by the runtime (546, CPU time exceeded, no answer past its lease) or idle-timed-out, joined to its lane or rule run by request id.';
revoke all on pipeline.edge_runtime_kills_v1 from public, anon, authenticated;

create or replace function security.edge_runtime_pulse_v1() returns jsonb
language sql stable security definer set search_path = '' as $fn$
  select jsonb_build_object(
    'last_hour', (select coalesce(jsonb_object_agg(z.function_name, z.n), '{}'::jsonb) from (select function_name, count(*) n from pipeline.edge_runtime_kills_v1 where sent_at > now() - interval '1 hour' group by 1) z),
    'last_24h', (select count(*) from pipeline.edge_runtime_kills_v1 where sent_at > now() - interval '24 hours'),
    'open_past_lease', (select count(*) from pipeline.edge_invocations where state = 'sent' and lease_until < now()),
    'alerts', (select count(*) from pipeline.enrichment_flags where entity = 'edge_function' and reason_code = 'edge_runtime_killed' and state = 'raised'))
$fn$;
revoke all on function security.edge_runtime_pulse_v1() from public, anon, authenticated;
comment on function security.edge_runtime_pulse_v1() is 'CF-247 s1579 (DR-1): the ops pulse''s edge runtime section (kills by function, calls past their lease, raised alerts).';

do $pulse$
declare d text := pg_get_functiondef('security.ops_pulse_refresh_v1()'::regprocedure);
begin
  if position('''rates'', security.ops_pulse_rates_v1())' in d) = 0 then raise exception 's1579: ops pulse marker not found'; end if;
  execute replace(d, '''rates'', security.ops_pulse_rates_v1())', '''rates'', security.ops_pulse_rates_v1(), ''edge_runtime'', security.edge_runtime_pulse_v1())');
end $pulse$;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('edge-response-harvest', 'Platform upkeep', 12, 'Edge call outcomes', 'Every minute: records each edge call''s outcome before its answer is dropped, retries runtime kills, raises the runtime-kill alert, and collects lane and rule outcomes.', 6, true, null)
on conflict (jobname) do nothing;
select cron.schedule('edge-response-harvest', '* * * * *',
  $cmd$select security.edge_invocations_harvest_v1(security.pipeline_num_v1('batch.edge_harvest', 500)::int); select security.process_outcomes_collect_v1();$cmd$);

do $post$
begin
  if (select count(*) from cron.job where active) > 140 then raise exception 's1579 post-check: active jobs above 140'; end if;
  if position('edge_runtime_pulse_v1' in pg_get_functiondef('security.ops_pulse_refresh_v1()'::regprocedure)) = 0 then raise exception 's1579 post-check: pulse not extended'; end if;
  raise notice 's1579 post-check: submit md5 %, pulse md5 %', md5(pg_get_functiondef('pipeline.svc_pilot_submit_nonce(text,jsonb)'::regprocedure)),
    md5(pg_get_functiondef('security.ops_pulse_refresh_v1()'::regprocedure));
end $post$;
