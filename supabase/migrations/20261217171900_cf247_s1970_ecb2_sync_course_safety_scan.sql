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

-- read-back
do $rb$
declare d text; t text;
begin
  foreach t in array array['website', 'zoho'] loop
    d := pg_get_functiondef(format('security.%s_sync_check_v1(integer)', t)::regprocedure);
    if d !~ 's1970 ECB-2' or d !~ 'sync.course_safety_scan_hours' or d !~ 'sync_priority_drain_v1' then raise exception 's1970 read-back: % check'' safety net missing', t; end if;
  end loop;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'sync.course_safety_scan_hours') then raise exception 's1970 read-back: setting'; end if;
end $rb$;
