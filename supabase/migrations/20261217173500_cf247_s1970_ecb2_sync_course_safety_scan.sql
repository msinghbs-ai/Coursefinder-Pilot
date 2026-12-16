-- CF-247 s1970 Engine-ContainerExecutionBoundary, slice ECB-2 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT: "Approve
-- Engine-ContainerExecutionBoundary by name for implementation and governed deployment of the existing six ECB slices"; COORD-S1 #3268, #3270;
-- S1-Build #3269 R1).
-- What: the Website and Zoho change checks (security.website_sync_check_v1, security.zoho_sync_check_v1) run every minute. Each run first drains the
--   course change queue (security.sync_priority_drain_v1), then walks a rolling re-scan of every entity. Measured live over 24 hours to 16 Dec 13:45:
--   1,291 course items changed in Website and 1,291 in Zoho; every one had a change-queue event; the rolling course re-scan caught 0. The rolling
--   course re-scan rebuilt all 38,336 Website and 37,216 Zoho course items every 19 to 25 minutes (about 53,000 database seconds a day for both).
-- Change: the change queue stays the course path. The rolling course re-scan becomes a safety net: a full course pass starts only when the last
--   completed course pass is older than the setting sync.course_safety_scan_hours (default 24). Until then the course entity is marked done for the
--   pass, so the other entities' passes keep turning exactly as today. Universities, references, logos, rankings, scholarships, campuses and
--   contacts keep today's rolling scan. A course pass that is under way (after_key set) always finishes.
-- Not changed: the consumer API (G3: no website_v2_*, website_edge_*, zoho_edge_*, api.* object, no item shape, no hash rule), the change queue,
--   the item builders, the sync items tables, any cron job or schedule. No new job, queue, writer or spend.
-- Amended (Platform Admin 16 Dec 2026 23:56 and 23:57, P0 sync optimisation; COORD-S1 #3354 renumbered 171900 to 173500):
--   1. Queued changes first, in bounded batches until drained: each run drains the change queue (security.sync_priority_drain_v1, batch.sync_priority a
--      batch) until a batch comes back short or sync.drain_seconds_max pass. The queue is the Website and Zoho sync path.
--   2. A full reconciliation pass of every entity (references, universities, logos, rankings, scholarships, campuses, contacts, and courses within the
--      daily course safety net above) starts once every sync.reconcile_hours (8), or at once on request. A pass under way finishes as before, so every
--      non-course entity is still reconciled in full each pass. Between passes a run only drains the queue.
--   3. On-demand refresh: security.sync_refresh_request_v1(target, reason) (service entry public.svc_sync_refresh_request_v1) records the request in
--      pipeline.admin_control_events (area sync); the next run starts a pass. A drain of at least sync.refresh_after_courses changed courses in one run
--      (a bulk admission or correction) requests one itself.
--   The two existing cron jobs keep their schedule: they now cost a drain of the queue (milliseconds when it is empty) between the eight-hourly passes,
--   so a queued change still reaches Website and Zoho within about a minute. No new cron, queue or projection; the consumer API is not touched.
-- Replaces: security.website_sync_check_v1(integer) (live md5 1d5f5bbdcb3e59d045f4c3e5a412ff0c) and security.zoho_sync_check_v1(integer)
--   (live md5 cb42441f158ff866dc9b959573c132ff), each by one guarded text edit.
-- Retires: nothing (the rolling course re-scan stays as the daily safety net).

do $g$
begin
  if md5(pg_get_functiondef('security.website_sync_check_v1(integer)'::regprocedure)) <> '1d5f5bbdcb3e59d045f4c3e5a412ff0c' then raise exception 's1970: security.website_sync_check_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.zoho_sync_check_v1(integer)'::regprocedure)) <> 'cb42441f158ff866dc9b959573c132ff' then raise exception 's1970: security.zoho_sync_check_v1 is not the reviewed body'; end if;
end $g$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'sync.course_safety_scan_hours', 'Website and Zoho sync: hours between full course re-scans',
  'Changed courses reach Website and Zoho through the change queue within a minute. A full re-scan of every course item runs as a safety net when the last full course pass is older than this. Universities, logos, scholarships, campuses and contacts keep the rolling scan.',
  'number', to_jsonb(24), 1, 168, 'hours', 4200, 'Sync', 'security.website_sync_check_v1, security.zoho_sync_check_v1 (s1970 ECB-2)',
  'CF-247 s1970 ECB-2 (Platform Admin by name, 16 Dec 2026 14:25): course changes are caught by the change queue; the rolling course re-scan caught 0 of 1,291 in 24 h')
on conflict (toolset_key, key) do nothing;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'sync.reconcile_hours', 'Website and Zoho sync: hours between full reconciliation passes',
  'Changes reach Website and Zoho through the change queue. A full pass over every entity (universities, scholarships, logos, campuses, contacts, references, and courses within the course safety net) starts this often, or at once when a refresh is requested.',
  'number', to_jsonb(8), 1, 48, 'hours', 4201, 'Sync', 'security.website_sync_check_v1, security.zoho_sync_check_v1 (s1970 ECB-2)',
  'Platform Admin 16 Dec 2026 23:57: scheduled sync once every eight hours, with on-demand refresh; queued changes first'),
 ('pipeline', 'sync.drain_seconds_max', 'Website and Zoho sync: seconds a run drains the change queue',
  'Each run drains queued changes in batches of batch.sync_priority until a batch comes back short or this many seconds pass.',
  'number', to_jsonb(30), 5, 50, 'seconds', 4202, 'Sync', 'security.website_sync_check_v1, security.zoho_sync_check_v1 (s1970 ECB-2)',
  'Platform Admin 16 Dec 2026 23:57: process queued changes first, in bounded batches until drained'),
 ('pipeline', 'sync.refresh_after_courses', 'Website and Zoho sync: changed courses in one run that request a full pass',
  'A run that drains at least this many changed courses (a bulk admission or a material correction) requests a full reconciliation pass.',
  'number', to_jsonb(1000), 100, 100000, 'courses', 4203, 'Sync', 'security.website_sync_check_v1, security.zoho_sync_check_v1 (s1970 ECB-2)',
  'Platform Admin 16 Dec 2026 23:57: on-demand refresh following material corrections or bulk admissions')
on conflict (toolset_key, key) do nothing;

-- on-demand refresh: a request the next run of each check honours by starting a full reconciliation pass
create or replace function security.sync_refresh_request_v1(p_target text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_id bigint;
begin
  if p_target is null or p_target not in ('website', 'zoho', 'all') then raise exception 'INVALID_INPUT: target is website, zoho or all' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('sync', 'refresh_requested', p_target, jsonb_build_object('reason', left(btrim(p_reason), 500), 'by', coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user)), auth.uid())
  returning id into v_id;
  return jsonb_build_object('ok', true, 'request', v_id, 'target', p_target);
end $fn$;
revoke all on function security.sync_refresh_request_v1(text, text) from public, anon, authenticated;
comment on function security.sync_refresh_request_v1(text, text) is 'CF-247 s1970 ECB-2: request a full Website and/or Zoho reconciliation pass now (after a material correction or bulk admission); the next run of the check starts it.';
create or replace function public.svc_sync_refresh_request_v1(p_target text, p_reason text)
returns jsonb language sql security definer set search_path = '' as $fn$ select security.sync_refresh_request_v1(p_target, p_reason) $fn$;
revoke all on function public.svc_sync_refresh_request_v1(text, text) from public, anon, authenticated;
grant execute on function public.svc_sync_refresh_request_v1(text, text) to service_role;
comment on function public.svc_sync_refresh_request_v1(text, text) is 'CF-247 s1970 ECB-2: service entry for security.sync_refresh_request_v1.';

do $e$
declare d text; s_old constant text := '    continue when st.done;
'; t text;
begin
  foreach t in array array['website', 'zoho'] loop
    d := replace(pg_get_functiondef(format('security.%s_sync_check_v1(integer)', t)::regprocedure), chr(13), '');
    if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's1970: % anchor not found once', t; end if;
    d := replace(d, s_old, s_old || format(
'    -- s1970 ECB-2: changed courses reach the consumer through the change queue (drained above); a full course pass is a safety net, started only
    -- when the last completed course pass is older than sync.course_safety_scan_hours. A pass under way always finishes; other entities unchanged.
    if e = ''course'' and st.after_key is null and st.last_cycle_at is not null
       and st.last_cycle_at > now() - make_interval(hours => greatest(security.pipeline_num_v1(''sync.course_safety_scan_hours'', 24), 1)::int) then
      update pipeline.%s_sync_scan set done = true where entity = e;
      v_out := v_out || jsonb_build_object(e, jsonb_build_object(''safety_scan_due'', st.last_cycle_at + make_interval(hours => greatest(security.pipeline_num_v1(''sync.course_safety_scan_hours'', 24), 1)::int)));
      continue;
    end if;
', t));
    execute d;
  end loop;
end $e$;

-- Platform Admin 23:56/23:57: the queue drained in bounded batches until empty; a full pass every sync.reconcile_hours or on request
do $e2$
declare d text; t text; n int;
        a_decl constant text := 'v_pri jsonb;';
        a_drain text; a_pass text;
begin
  foreach t in array array['website', 'zoho'] loop
    d := replace(pg_get_functiondef(format('security.%s_sync_check_v1(integer)', t)::regprocedure), chr(13), '');
    a_drain := format(E'  v_pri := security.sync_priority_drain_v1(''%s'', least(v_left, security.pipeline_num_v1(''batch.sync_priority'', 200)::int));\n  v_left := v_left - coalesce((v_pri->>''courses'')::int, 0);\n  v_out := v_out || jsonb_build_object(''priority'', v_pri);\n', t);
    a_pass := format(E'  if not exists (select 1 from pipeline.%s_sync_scan where not done) then update pipeline.%s_sync_scan set done = false; end if;\n', t, t);
    foreach n in array array[1, 2, 3] loop
      if (length(d) - length(replace(d, case n when 1 then a_decl when 2 then a_drain else a_pass end, ''))) / length(case n when 1 then a_decl when 2 then a_drain else a_pass end) <> 1 then
        raise exception 's1970: % anchor % not found once', t, n;
      end if;
    end loop;
    d := replace(d, a_decl, 'v_pri jsonb; v_t0 timestamptz := clock_timestamp(); v_batch int := security.pipeline_num_v1(''batch.sync_priority'', 200)::int; v_drained int := 0; v_rounds int := 0; v_last timestamptz;');
    d := replace(d, a_drain, format(E'  -- s1970 ECB-2 (Platform Admin 23:57): queued changes first, in bounded batches until drained (a short batch) or sync.drain_seconds_max\n'
      || E'  loop\n'
      || E'    v_pri := security.sync_priority_drain_v1(''%s'', v_batch);\n'
      || E'    v_rounds := v_rounds + 1; v_drained := v_drained + coalesce((v_pri->>''courses'')::int, 0);\n'
      || E'    exit when coalesce((v_pri->>''courses'')::int, 0) < v_batch or extract(epoch from clock_timestamp() - v_t0) >= security.pipeline_num_v1(''sync.drain_seconds_max'', 30);\n'
      || E'  end loop;\n'
      || E'  v_out := v_out || jsonb_build_object(''priority'', v_pri || jsonb_build_object(''rounds'', v_rounds, ''courses_total'', v_drained));\n'
      || E'  -- a bulk admission or a material correction asks for a full pass\n'
      || E'  if v_drained >= security.pipeline_num_v1(''sync.refresh_after_courses'', 1000) then\n'
      || E'    perform security.sync_refresh_request_v1(''%s'', format(''%%s changed courses drained in one run'', v_drained));\n'
      || E'  end if;\n', t, t));
    d := replace(d, a_pass, format(E'  -- s1970 ECB-2 (Platform Admin 23:57): a full reconciliation pass of every entity starts every sync.reconcile_hours, or at once on request\n'
      || E'  if not exists (select 1 from pipeline.%s_sync_scan where not done) then\n'
      || E'    select max(s.last_cycle_at) into v_last from pipeline.%s_sync_scan s;\n'
      || E'    if v_last is null or v_last < now() - make_interval(hours => greatest(security.pipeline_num_v1(''sync.reconcile_hours'', 8), 1)::int)\n'
      || E'       or exists (select 1 from pipeline.admin_control_events ev where ev.area = ''sync'' and ev.action = ''refresh_requested''\n'
      || E'                   and ev.target in (''%s'', ''all'') and ev.created_at > v_last) then\n'
      || E'      update pipeline.%s_sync_scan set done = false;\n'
      || E'    else\n'
      || E'      return v_out || jsonb_build_object(''reconcile_due'', v_last + make_interval(hours => greatest(security.pipeline_num_v1(''sync.reconcile_hours'', 8), 1)::int));\n'
      || E'    end if;\n'
      || E'  end if;\n', t, t, t, t));
    execute d;
  end loop;
end $e2$;

-- read-back
do $rb$
declare d text; t text;
begin
  foreach t in array array['website', 'zoho'] loop
    d := pg_get_functiondef(format('security.%s_sync_check_v1(integer)', t)::regprocedure);
    if d !~ 's1970 ECB-2' or d !~ 'sync.course_safety_scan_hours' or d !~ 'sync_priority_drain_v1' then raise exception 's1970 read-back: % check'' safety net missing', t; end if;
    if d !~ 'sync.reconcile_hours' or d !~ 'sync.drain_seconds_max' or d !~ 'sync_refresh_request_v1' then raise exception 's1970 read-back: % check'' drain and reconcile cadence missing', t; end if;
  end loop;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'sync.course_safety_scan_hours') then raise exception 's1970 read-back: setting'; end if;
end $rb$;
