-- CF-247 s1512 (S1-Build; Platform Admin, direct authorisation in chat 1 Dec 2026 18:50 AEDT: "I authorize raising the combined daily spend
-- ceiling to US$25.00/day and activating the expanded Cloudflare container runtime (US$10.00/day, US$100/month, 3-4 parallel slots, routing
-- across all six domains: AER PDFs, fees, course descriptions, provider descriptions, scholarships, and intakes with a yield-gated circuit
-- breaker pausing any domain/batch yielding 0 canonical admissions per US$1.50 / 25 jobs)").
-- What it changes (live on apply; no shadow period):
--   1. Settings: budgets.paid_daily_cap_usd 5 -> 25 (range to 25); cloudflare_reader.daily_usd_cap 2 -> 10, .monthly_usd_cap 20 -> 100,
--      .slots 1 -> 4 (ranges widened to exactly the approved values). The Worker's named slots go to reader-01..reader-04 in the same release.
--   2. Six domain routes: aer (the existing cloudflare_reader.route_entry_pdf), fees, course_descriptions, provider_descriptions, scholarships
--      and intakes, each a switch (cloudflare_reader.route_<domain>, on). The gate takes the domain from p_args route (entry_matrix is aer).
--   3. Yield breaker per domain: cloudflare_reader.breaker_usd (1.50) and .breaker_jobs (25). Since the domain's last credited canonical
--      admission (or the last logged breaker reset), when its runs reach either limit the gate holds HELD:YIELD_BREAKER. Admissions are credited
--      to a run with action credit (record may carry them too). A hand-started benchmark read with no domain is not a domain run.
--   4. pipeline.cloudflare_reader_runs gains domain, admitted and credited_at (new columns beside; nothing renamed or retyped).
--   5. Action status: caps, spend, slots and each domain's switch and breaker window.
-- Every other gate rule is unchanged: the kill switch, a free named slot, the day and month compute caps, a stored public layer2 source copy.
-- G1: no job. G2: every value is a setting with a label, range, unit and used_by. G3: not the consumer API; 75/48 checked. Locks, Layer 4 and
-- cron checked. Nothing dropped or deleted.
-- Replaces: public.svc_cloudflare_reader_v1 (md5 767a34164c17e79a02d5485afc04f53f, the s1343 gate: domains, breaker, credit and status).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function and column edits

create temp table s1512_guard on commit drop as
select (select count(*) from cron.job) as cron_rows_before, (select count(*) from pipeline.manual_locks) as locks_before,
       (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) as decided_before;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure)) not in ('767a34164c17e79a02d5485afc04f53f') then
    if position('HELD:YIELD_BREAKER' in pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure)) = 0 then
      raise exception 'pre-check: svc_cloudflare_reader_v1 differs from the s1343 definition this change replaces';
    end if;
  end if;
end $pre$;

-- 1. the approved limits
do $s$
declare v_reason text := 'CF-247 s1512: Platform Admin direct authorisation 1 Dec 2026 18:50 AEDT (combined US$25/day; containers US$10/day, US$100/month, 3-4 slots)';
        r record;
begin
  for r in select * from (values ('budgets.paid_daily_cap_usd', 25::numeric), ('cloudflare_reader.daily_usd_cap', 10::numeric),
                                 ('cloudflare_reader.monthly_usd_cap', 100::numeric), ('cloudflare_reader.slots', 4::numeric)) x(k, v) loop
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    select 'toolsets', 'setting', 'pipeline.' || r.k, jsonb_build_object('before', s.value, 'after', r.v, 'reason', v_reason, 'via', 'CF-247 s1512 migration'), null
      from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = r.k;
    update pipeline.platform_toolset_settings set value = to_jsonb(r.v), max_value = r.v, reason = v_reason, updated_at = now()
     where toolset_key = 'pipeline' and key = r.k;
  end loop;
  update pipeline.platform_toolset_settings
     set help = 'How many named container slots may run at once (reader-01 to reader-04). Approved: 4 (Platform Admin 1 Dec 2026 18:50 AEDT).'
   where toolset_key = 'pipeline' and key = 'cloudflare_reader.slots';
end $s$;

-- 2 and 3. domain routes and the yield breaker
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'cloudflare_reader.route_fees', 'Cloudflare burst reader: fee documents',
   'Whether stored fee PDFs may be read by the Cloudflare reader (inside the same switch, slots, compute caps and yield breaker). 0: read in Supabase only.',
   'number', to_jsonb(1), 0, 1, 'switch', 1588, 'Services & limits', 'public.svc_cloudflare_reader_v1 (route fees); coverage-sweep burst_read', 'CF-247 s1512 (Platform Admin 1 Dec 2026 18:50)'),
  ('pipeline', 'cloudflare_reader.route_course_descriptions', 'Cloudflare burst reader: course description documents',
   'Whether stored course description PDFs may be read by the Cloudflare reader (same switch, slots, caps and breaker). 0: read in Supabase only.',
   'number', to_jsonb(1), 0, 1, 'switch', 1589, 'Services & limits', 'public.svc_cloudflare_reader_v1 (route course_descriptions); coverage-sweep burst_read', 'CF-247 s1512 (Platform Admin 1 Dec 2026 18:50)'),
  ('pipeline', 'cloudflare_reader.route_provider_descriptions', 'Cloudflare burst reader: provider description documents',
   'Whether stored provider description PDFs may be read by the Cloudflare reader (same switch, slots, caps and breaker). 0: read in Supabase only.',
   'number', to_jsonb(1), 0, 1, 'switch', 1590, 'Services & limits', 'public.svc_cloudflare_reader_v1 (route provider_descriptions); coverage-sweep burst_read', 'CF-247 s1512 (Platform Admin 1 Dec 2026 18:50)'),
  ('pipeline', 'cloudflare_reader.route_scholarships', 'Cloudflare burst reader: scholarship documents',
   'Whether stored scholarship PDFs may be read by the Cloudflare reader (same switch, slots, caps and breaker). 0: read in Supabase only.',
   'number', to_jsonb(1), 0, 1, 'switch', 1591, 'Services & limits', 'public.svc_cloudflare_reader_v1 (route scholarships); coverage-sweep burst_read', 'CF-247 s1512 (Platform Admin 1 Dec 2026 18:50)'),
  ('pipeline', 'cloudflare_reader.route_intakes', 'Cloudflare burst reader: intake and calendar documents',
   'Whether stored intake and academic calendar PDFs may be read by the Cloudflare reader (same switch, slots, caps and breaker). 0: read in Supabase only.',
   'number', to_jsonb(1), 0, 1, 'switch', 1592, 'Services & limits', 'public.svc_cloudflare_reader_v1 (route intakes); coverage-sweep burst_read', 'CF-247 s1512 (Platform Admin 1 Dec 2026 18:50)'),
  ('pipeline', 'cloudflare_reader.breaker_usd', 'Cloudflare burst reader: yield breaker spend',
   'A domain pauses (HELD:YIELD_BREAKER) when its container runs since its last credited canonical admission reach this estimated spend.',
   'number', to_jsonb(1.5), 0.1, 10, 'USD', 1593, 'Services & limits', 'public.svc_cloudflare_reader_v1 (gate, status)', 'CF-247 s1512 (Platform Admin 1 Dec 2026 18:50: US$1.50)'),
  ('pipeline', 'cloudflare_reader.breaker_jobs', 'Cloudflare burst reader: yield breaker jobs',
   'A domain pauses (HELD:YIELD_BREAKER) when this many container runs have started since its last credited canonical admission.',
   'number', to_jsonb(25), 1, 500, 'jobs', 1594, 'Services & limits', 'public.svc_cloudflare_reader_v1 (gate, status)', 'CF-247 s1512 (Platform Admin 1 Dec 2026 18:50: 25 jobs)')
on conflict do nothing;

update pipeline.platform_toolset_settings
   set used_by = 'public.svc_cloudflare_reader_v1 (routes entry_matrix and aer); coverage-sweep entry reader (storedText) and burst_read'
 where toolset_key = 'pipeline' and key = 'cloudflare_reader.route_entry_pdf';

-- 4. new columns beside the run log
alter table pipeline.cloudflare_reader_runs add column if not exists domain text;
alter table pipeline.cloudflare_reader_runs add column if not exists admitted integer not null default 0;
alter table pipeline.cloudflare_reader_runs add column if not exists credited_at timestamptz;
comment on column pipeline.cloudflare_reader_runs.domain is 'CF-247 s1512: the domain the run read for (aer, fees, course_descriptions, provider_descriptions, scholarships, intakes); null for a hand-started benchmark read.';
comment on column pipeline.cloudflare_reader_runs.admitted is 'CF-247 s1512: canonical admissions credited to this run (yield breaker).';
comment on column pipeline.cloudflare_reader_runs.credited_at is 'CF-247 s1512: when admissions were last credited to this run; opens a new breaker window for its domain.';
create index if not exists cloudflare_reader_runs_domain_started on pipeline.cloudflare_reader_runs (domain, started_at);

create or replace function public.svc_cloudflare_reader_v1(p_action text, p_args jsonb default '{}'::jsonb, p_by text default null) returns jsonb
language plpgsql security definer set search_path to ''
as $f$
declare
  v_on int := security.pipeline_num_v1('cloudflare_reader.on', 1)::int;
  v_slots int := security.pipeline_num_v1('cloudflare_reader.slots', 1)::int;
  v_idle numeric := security.pipeline_num_v1('cloudflare_reader.idle_minutes', 5);
  v_day numeric := security.pipeline_num_v1('cloudflare_reader.daily_usd_cap', 2);
  v_month numeric := security.pipeline_num_v1('cloudflare_reader.monthly_usd_cap', 20);
  v_rate numeric := security.pipeline_num_v1('cloudflare_reader.usd_per_awake_hour', 0.22);
  v_b_usd numeric := security.pipeline_num_v1('cloudflare_reader.breaker_usd', 1.5);
  v_b_jobs int := security.pipeline_num_v1('cloudflare_reader.breaker_jobs', 25)::int;
  v_domains text[] := array['aer', 'fees', 'course_descriptions', 'provider_descriptions', 'scholarships', 'intakes'];  -- fixed: the six approved domains
  v_today date := (now() at time zone 'Australia/Melbourne')::date;
  e pipeline.evidence_artifacts%rowtype; v_spent_day numeric; v_spent_month numeric; v_slot text; v_run uuid; v_wall int; v_est numeric;
  v_dom text; v_since timestamptz; v_jobs int; v_usd numeric; v_n int; v_out jsonb := '[]'::jsonb; d text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  -- s1512: the domain a run reads for (entry_matrix is the AER entry reader)
  v_dom := case coalesce(p_args->>'route', '') when '' then nullif(p_args->>'domain', '') when 'entry_matrix' then 'aer' else p_args->>'route' end;
  if p_action = 'gate' then
    if v_on <> 1 then return jsonb_build_object('ok', false, 'held', 'HELD:SWITCHED_OFF'); end if;
    if v_dom is not null and not (v_dom = any (v_domains)) then return jsonb_build_object('ok', false, 'held', 'HELD:UNKNOWN_DOMAIN', 'reason', v_dom); end if;
    if v_dom is not null and security.pipeline_num_v1(case when v_dom = 'aer' then 'cloudflare_reader.route_entry_pdf' else 'cloudflare_reader.route_' || v_dom end, 1) < 1 then
      return jsonb_build_object('ok', false, 'held', 'HELD:ROUTE_OFF', 'domain', v_dom);
    end if;
    -- a lost call frees its slot after the lease timer
    update pipeline.cloudflare_reader_runs set status = 'failed', finished_at = now(), result = coalesce(result, '{}'::jsonb) || jsonb_build_object('error', 'lost call')
     where status = 'running' and started_at < now() - interval '15 minutes';  -- fixed: claim timer of a lost call
    select coalesce(sum(r.estimated_usd), 0) into v_spent_day from pipeline.cloudflare_reader_runs r where (r.started_at at time zone 'Australia/Melbourne')::date = v_today;
    select coalesce(sum(r.estimated_usd), 0) into v_spent_month from pipeline.cloudflare_reader_runs r where date_trunc('month', r.started_at at time zone 'Australia/Melbourne') = date_trunc('month', now() at time zone 'Australia/Melbourne');
    if v_spent_day >= v_day then return jsonb_build_object('ok', false, 'held', 'HELD:BUDGET_GATE', 'reason', format('day estimate US$%s of US$%s', v_spent_day, v_day)); end if;
    if v_spent_month >= v_month then return jsonb_build_object('ok', false, 'held', 'HELD:BUDGET_GATE', 'reason', format('month estimate US$%s of US$%s', v_spent_month, v_month)); end if;
    -- s1512: the yield breaker, since the domain's last credited admission or logged reset
    if v_dom is not null then
      select max(t) into v_since from (
        select max(r.credited_at) t from pipeline.cloudflare_reader_runs r where r.domain = v_dom and r.admitted > 0
        union all
        select max(ev.created_at) from pipeline.admin_control_events ev where ev.area = 'cloudflare_reader' and ev.action = 'breaker_reset' and ev.detail->>'domain' = v_dom) z;
      select count(*), coalesce(sum(r.estimated_usd), 0) into v_jobs, v_usd from pipeline.cloudflare_reader_runs r
       where r.domain = v_dom and r.started_at > coalesce(v_since, '-infinity'::timestamptz);
      if v_jobs >= v_b_jobs or v_usd >= v_b_usd then
        return jsonb_build_object('ok', false, 'held', 'HELD:YIELD_BREAKER', 'domain', v_dom,
                                  'reason', format('%s runs, US$%s and no canonical admission credited since %s', v_jobs, v_usd, coalesce(v_since::text, 'the first run')));
      end if;
    end if;
    select s into v_slot from (select 'reader-' || lpad(g::text, 2, '0') s from generate_series(1, v_slots) g) z
     where not exists (select 1 from pipeline.cloudflare_reader_runs r where r.status = 'running' and r.slot = z.s) order by s limit 1;
    if v_slot is null then return jsonb_build_object('ok', false, 'held', 'HELD:SLOT_BUSY'); end if;
    -- public stored university evidence only: a stored source copy captured from a provider page
    if p_args ? 'evidence_id' then select * into e from pipeline.evidence_artifacts where id = (p_args->>'evidence_id')::uuid; else select * into e from pipeline.evidence_artifacts where storage_path = p_args->>'storage_path' and evidence_type = 'source_snapshot' order by created_at desc limit 1; end if; /* s1343: or by its storage path (entry reader route) */
    if e.id is null or e.storage_path is null or e.evidence_type <> 'source_snapshot' or coalesce(e.source_url, '') !~ '^https://'
       or e.storage_path !~ '^layer2/' or e.content_hash !~ '^[0-9a-f]{64}$' then
      return jsonb_build_object('ok', false, 'held', 'HELD:NOT_PUBLIC_STORED_EVIDENCE');
    end if;
    insert into pipeline.cloudflare_reader_runs (evidence_id, slot, requested_by, domain) values (e.id, v_slot, left(coalesce(p_by, 'unknown'), 120), v_dom) returning id into v_run;
    return jsonb_build_object('ok', true, 'run_id', v_run, 'slot', v_slot, 'domain', v_dom, 'storage_path', e.storage_path, 'content_hash', e.content_hash, 'mime', e.mime_type,
                              'source_url', e.source_url, 'max_pages', security.pipeline_num_v1('cloudflare_reader.max_pages', 400)::int,
                              'spent_day_usd', v_spent_day, 'spent_month_usd', v_spent_month);
  elsif p_action = 'record' then
    v_wall := nullif(p_args->>'wall_ms', '')::int;
    -- estimate: the call's awake time plus the idle timeout, at the published standard-3 rate
    v_est := round(((coalesce(v_wall, 0) / 1000.0) + v_idle * 60) / 3600.0 * v_rate, 4);
    v_n := greatest(coalesce(nullif(p_args->>'admitted', '')::int, 0), 0);
    update pipeline.cloudflare_reader_runs set status = case when coalesce((p_args->>'http')::int, 0) between 200 and 299 then 'done' else 'failed' end,
           finished_at = now(), http_status = (p_args->>'http')::int, wall_ms = v_wall, estimated_usd = v_est, result = p_args->'result',
           admitted = admitted + v_n, credited_at = case when v_n > 0 then now() else credited_at end
     where id = (p_args->>'run_id')::uuid and status = 'running';
    if not found then raise exception 'INVALID_INPUT: no running burst read with that id'; end if;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('cloudflare_reader', 'burst_read', 'pipeline.cloudflare_reader_runs',
            jsonb_build_object('run_id', p_args->>'run_id', 'http', p_args->>'http', 'wall_ms', v_wall, 'estimated_usd', v_est, 'admitted', v_n, 'by', left(coalesce(p_by, ''), 120), 'change', 's1512'),
            security.system_actor_id());
    return jsonb_build_object('run_id', p_args->>'run_id', 'estimated_usd', v_est);
  elsif p_action = 'credit' then
    -- s1512: canonical admissions that came from a run's reading (written by the domain's own admission path) are credited to that run
    v_n := coalesce(nullif(p_args->>'admitted', '')::int, 0);
    if v_n < 1 then raise exception 'INVALID_INPUT: admitted must be at least 1'; end if;
    if coalesce(p_args->>'reason', '') !~ '\S' then raise exception 'INVALID_INPUT: a reason is required'; end if;
    update pipeline.cloudflare_reader_runs set admitted = admitted + v_n, credited_at = now() where id = (p_args->>'run_id')::uuid and domain is not null returning domain into d;
    if d is null then raise exception 'INVALID_INPUT: no domain run with that id'; end if;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('cloudflare_reader', 'credit', 'pipeline.cloudflare_reader_runs',
            jsonb_build_object('run_id', p_args->>'run_id', 'domain', d, 'admitted', v_n, 'reason', left(p_args->>'reason', 500), 'by', left(coalesce(p_by, ''), 120), 'change', 's1512'),
            security.system_actor_id());
    return jsonb_build_object('run_id', p_args->>'run_id', 'domain', d, 'credited', v_n);
  elsif p_action = 'reset' then
    -- s1512: a logged, reasoned reset opens a new breaker window for one domain (the caps still hold)
    if v_dom is null or not (v_dom = any (v_domains)) then raise exception 'INVALID_INPUT: domain is one of %', array_to_string(v_domains, ', '); end if;
    if coalesce(p_args->>'reason', '') !~ '\S' then raise exception 'INVALID_INPUT: a reason is required'; end if;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('cloudflare_reader', 'breaker_reset', 'pipeline.cloudflare_reader_runs',
            jsonb_build_object('domain', v_dom, 'reason', left(p_args->>'reason', 500), 'by', left(coalesce(p_by, ''), 120), 'change', 's1512'), security.system_actor_id());
    return jsonb_build_object('domain', v_dom, 'reset', true);
  elsif p_action = 'status' then
    select coalesce(sum(r.estimated_usd), 0) into v_spent_day from pipeline.cloudflare_reader_runs r where (r.started_at at time zone 'Australia/Melbourne')::date = v_today;
    select coalesce(sum(r.estimated_usd), 0) into v_spent_month from pipeline.cloudflare_reader_runs r where date_trunc('month', r.started_at at time zone 'Australia/Melbourne') = date_trunc('month', now() at time zone 'Australia/Melbourne');
    foreach d in array v_domains loop
      select max(t) into v_since from (
        select max(r.credited_at) t from pipeline.cloudflare_reader_runs r where r.domain = d and r.admitted > 0
        union all
        select max(ev.created_at) from pipeline.admin_control_events ev where ev.area = 'cloudflare_reader' and ev.action = 'breaker_reset' and ev.detail->>'domain' = d) z;
      select count(*), coalesce(sum(r.estimated_usd), 0) into v_jobs, v_usd from pipeline.cloudflare_reader_runs r where r.domain = d and r.started_at > coalesce(v_since, '-infinity'::timestamptz);
      v_out := v_out || jsonb_build_object('domain', d,
        'route_on', security.pipeline_num_v1(case when d = 'aer' then 'cloudflare_reader.route_entry_pdf' else 'cloudflare_reader.route_' || d end, 1) >= 1,
        'window_since', v_since, 'window_jobs', v_jobs, 'window_usd', v_usd, 'paused', v_jobs >= v_b_jobs or v_usd >= v_b_usd,
        'admitted_total', (select coalesce(sum(r.admitted), 0) from pipeline.cloudflare_reader_runs r where r.domain = d));
    end loop;
    return jsonb_build_object('on', v_on = 1, 'slots', v_slots, 'running', (select count(*) from pipeline.cloudflare_reader_runs r where r.status = 'running'),
                              'daily_usd_cap', v_day, 'monthly_usd_cap', v_month, 'spent_day_usd', v_spent_day, 'spent_month_usd', v_spent_month,
                              'breaker_usd', v_b_usd, 'breaker_jobs', v_b_jobs, 'domains', v_out);
  elsif p_action = 'list' then
    return jsonb_build_object('runs', (select coalesce(jsonb_agg(to_jsonb(r) - 'result' || jsonb_build_object('summary', r.result) order by r.started_at desc), '[]'::jsonb)
                                         from (select * from pipeline.cloudflare_reader_runs order by started_at desc limit 20) r));  -- fixed: listing bound
  end if;
  raise exception 'INVALID_INPUT: action is gate, record, credit, reset, status or list';
end $f$;
comment on function public.svc_cloudflare_reader_v1(text, jsonb, text) is 'CF-247 s1512 (was s1324/s1343): the gate and record of the isolated Cloudflare burst reader: the kill switch, a free named slot (cloudflare_reader.slots), the day and month compute caps, a stored public university source copy, the six domain routes and each domain''s yield breaker; record writes the run''s result and estimated cost; credit and reset are logged; status shows caps, spend and every domain''s window.';
revoke all on function public.svc_cloudflare_reader_v1(text, jsonb, text) from public, anon, authenticated;
grant execute on function public.svc_cloudflare_reader_v1(text, jsonb, text) to service_role;

do $post$
declare v jsonb := security.consumer_api_check_v1(); g record; s jsonb;
begin
  select * into g from pg_temp.s1512_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job) <> g.cron_rows_before then raise exception 'post-check: cron jobs added or removed'; end if;
  if (select count(*) from pipeline.manual_locks) <> g.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) <> g.decided_before then raise exception 'post-check: Layer 4 decisions changed'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key like 'cloudflare\_reader.%') <> 15 then raise exception 'post-check: cloudflare_reader settings'; end if;
  if security.pipeline_num_v1('budgets.paid_daily_cap_usd', 0) <> 25 or security.pipeline_num_v1('cloudflare_reader.daily_usd_cap', 0) <> 10
     or security.pipeline_num_v1('cloudflare_reader.monthly_usd_cap', 0) <> 100 or security.pipeline_num_v1('cloudflare_reader.slots', 0) <> 4 then
    raise exception 'post-check: approved limits not in place';
  end if;
  s := public.svc_cloudflare_reader_v1('status', '{}'::jsonb, 's1512 post-check');
  if jsonb_array_length(s->'domains') <> 6 or (s->>'slots')::int <> 4 then raise exception 'post-check: status %', s; end if;
  if (public.svc_cloudflare_reader_v1('gate', '{"route": "nonsense"}'::jsonb, 's1512 post-check'))->>'held' <> 'HELD:UNKNOWN_DOMAIN' then raise exception 'post-check: unknown domain not held'; end if;
end $post$;
