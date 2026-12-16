-- CF-247 s1978 Engine-ContainerExecutionBoundary ECB-2 follow-up (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; Platform Admin 17 Dec 07:32
-- item 9; SS-Programme-Control #3367 watermark hold). Migration version above the open reservations (173600 #2276, 173700 #2271); COORD-S1 to record.
-- Defect (s1970): a refresh request was honoured when it was newer than the end of the last pass (max last_cycle_at). A request made while a pass was
--   running was therefore lost: that pass ended after it, though the entities it had already passed were not checked again.
-- Fix: a pass that starts writes one pipeline.admin_control_events row (area sync, action pass_started, target website or zoho). A request is pending
--   while it is newer than the last pass start of its consumer; a pending request starts the next pass as soon as the running one ends. The queue-first
--   drain every minute and the eight-hourly reconciliation are unchanged; nothing else in the checks changes.
-- G1: no job. G2: no operational value. G3: no consumer object. No catalogue value.
-- Replaces: the request test in security.website_sync_check_v1 (live md5 686f7a4e395eb47a1426ee62ec088765) and security.zoho_sync_check_v1 (live md5
--   017123a18c35580c0bccdb742cb3b707), guarded text edits
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the replaced functions

do $e$
declare d text; t text; o1 text; n1 text; o2 text; n2 text;
begin
  if md5(pg_get_functiondef('security.website_sync_check_v1(integer)'::regprocedure)) <> '686f7a4e395eb47a1426ee62ec088765' then raise exception 's1978: website check is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.zoho_sync_check_v1(integer)'::regprocedure)) <> '017123a18c35580c0bccdb742cb3b707' then raise exception 's1978: zoho check is not the reviewed body'; end if;
  foreach t in array array['website', 'zoho'] loop
    d := replace(pg_get_functiondef(format('security.%s_sync_check_v1(integer)', t)::regprocedure), chr(13), '');
    o1 := format(E'                   and ev.target in (''%s'', ''all'') and ev.created_at > v_last) then\n', t);
    n1 := format(E'                   and ev.target in (''%s'', ''all'')\n'
               || E'                   -- s1978: pending while newer than the last pass start (a request during a running pass is kept for the next pass)\n'
               || E'                   and ev.created_at > coalesce((select max(ps.created_at) from pipeline.admin_control_events ps\n'
               || E'                                                where ps.area = ''sync'' and ps.action = ''pass_started'' and ps.target = ''%s''), ''-infinity'')) then\n', t, t);
    o2 := format(E'      update pipeline.%s_sync_scan set done = false;\n', t);
    n2 := format(E'      update pipeline.%s_sync_scan set done = false;\n'
               || E'      insert into pipeline.admin_control_events (area, action, target, detail) values (''sync'', ''pass_started'', ''%s'', jsonb_build_object(''last_pass_end'', v_last));  -- s1978\n', t, t);
    if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1978: % request anchor not found once', t; end if;
    if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1978: % pass anchor not found once', t; end if;
    execute replace(replace(d, o1, n1), o2, n2);
  end loop;
end $e$;

do $rb$
declare t text;
begin
  foreach t in array array['website', 'zoho'] loop
    if pg_get_functiondef(format('security.%s_sync_check_v1(integer)', t)::regprocedure) !~ 'ps.action = ''pass_started''' then raise exception 's1978 read-back: % request watermark missing', t; end if;
  end loop;
end $rb$;
