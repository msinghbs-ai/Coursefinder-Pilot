-- CF-247 s1914: the course page cycle never parks a page it can capture, and says when it stalls (fix to s1905 and s1912).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (item 3: capture every linked course page with no Firecrawl capture in the
-- last 7 days, on the engine's own schedule) and 23:06/23:07. A reported fix (COORD-S1 12 Dec 00:38 and 01:05; lesson L1 in
-- claude/lessons-2026-12-12.md) that ships live at once. Generic engine work: no university, host, address or value is written here.
--
-- Cause, measured live 00:20 to 00:42 AEDT: security.declared_view_url_v1 builds an address only for query, data path, international suffix and
-- click steps. Mappings whose view is the plain page (type none or not_found), a cookie view, or a view the route cannot build got none; the cycle
-- marked those courses no_buildable_view AND stamped them captured for the 7-day cadence, 300 a tick (2,352 parked by 00:40), and nothing said so.
-- Change:
--   1. security.course_page_cycle_view_v1: the declared view as before; else, for a page_view of type none or not_found, the course link itself (own
--      host checked as before); for a cookie view, the link with the mapping's cookie (a direct read, as the capture route requires for cookies).
--      declared_view_url_v1 and its other callers are unchanged.
--   2. security.ondemand_page_capture_v2 accepts standard cookie names (letters, digits, _ and -).
--   3. A course with no buildable view no longer takes the 7-day slot: it is left unstamped and skipped only until its university's mapping changes
--      (a new version, qualification or module switch). The rows parked so far are given back now.
--   4. The mapping check refuses a page_view the capture route cannot build (security.page_view_buildable_v1).
--   5. Stall alarm: the cycle records how many courses are due each tick; when course_cycle.stall_ticks ticks in a row captured nothing and read
--      nothing while courses were due, it raises a critical platform alert (security.platform_alerts_add_v1, one an hour).
-- Replaces: no_buildable_view taking the 7-day slot; the cycle unable to capture plain-page and cookie views; a silent stall
-- Retires: nothing
-- G1: no job. G2: course_cycle.stall_ticks. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'course_cycle.stall_ticks', 'Course page cycle: ticks with no useful work before an alert',
        'When this many cycle ticks in a row captured nothing and read nothing while courses were due, a critical platform alert is raised (one an hour).',
        'number', to_jsonb(5), 2, 60, 'ticks', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3936, 'CF-247 s1914 (COORD-S1 12 Dec 01:05, lesson L1)')
on conflict do nothing;

create or replace function security.page_view_buildable_v1(p_view jsonb)
returns boolean
language sql
immutable
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1914: a page_view the capture route can build an address (and request) from
  select case
    when jsonb_typeof(p_view) <> 'object' then false
    when jsonb_typeof(p_view->'actions') = 'array' and jsonb_array_length(p_view->'actions') > 0 then true
    when p_view->>'type' in ('none', 'not_found') then true
    when p_view->>'type' = 'query' then nullif(btrim(ltrim(btrim(coalesce(p_view->>'query', '')), '?')), '') is not null
    when p_view->>'type' = 'intl_url' then nullif(btrim(coalesce(p_view->>'suffix', '')), '') is not null and btrim(p_view->>'suffix') !~ '^#'
    when p_view->>'type' = 'data_path' then nullif(btrim(coalesce(p_view->>'template', '')), '') is not null
    when p_view->>'type' = 'cookie' then coalesce(p_view->>'name', '') ~ '^[A-Za-z0-9_-]+$' and coalesce(p_view->>'value', '') ~ '^[^;[:space:]]+$'
                                         and length(p_view->>'name') <= 100 and length(p_view->>'value') <= 300  -- fixed: cookie name and value limits
    else false end
$function$;
revoke all on function security.page_view_buildable_v1(jsonb) from public, anon, authenticated;

create or replace function security.course_page_cycle_view_v1(p_provider uuid, p_link text, p_year integer)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1914: the address the course page cycle captures: the declared view when it builds one; else the course link itself for a view that is the
-- plain page (type none or not_found), or the link with the mapping's cookie for a cookie view; null when no address can be built
declare v jsonb; pv jsonb; v_ver integer; v_base text; v_url text;
begin
  v := security.declared_view_url_v1(p_provider, p_link, p_year);
  if v is not null then return v; end if;
  select x.mapping->'page_view', x.version into pv, v_ver from pipeline.uni_adapter_mapping_versions x
   where x.provider_id = p_provider and jsonb_typeof(x.mapping->'page_view') = 'object'
     and (x.state in ('active', 'qualified') or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = x.provider_id and s.active_version = x.version))
   order by (x.state = 'active') desc, x.version desc limit 1;
  if pv is null or pv->>'type' not in ('none', 'not_found', 'cookie') or not security.page_view_buildable_v1(pv) then return null; end if;
  v_base := regexp_replace(split_part(btrim(coalesce(p_link, '')), '#', 1), '^https?://', 'https://', 'i');
  if v_base !~* '^https://[^/?#@[:space:]]+' or v_base ~ '[[:space:]]' or length(v_base) > 1000 then return null; end if;  -- fixed: the capture's own address limit
  v_url := 'https://' || lower(substring(v_base from '^https://([^/?#]+)')) || coalesce(substring(v_base from '^https://[^/?#]+([/?].*)$'), '/');
  if security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return null; end if;
  return jsonb_build_object('url', v_url, 'type', pv->>'type', 'mapping_version', v_ver)
         || case when pv->>'type' = 'cookie' then jsonb_build_object('cookie', (pv->>'name') || '=' || (pv->>'value')) else '{}'::jsonb end;
end
$function$;
revoke all on function security.course_page_cycle_view_v1(uuid, text, integer) from public, anon, authenticated;

-- give back the courses parked as no_buildable_view (they took the 7-day slot); they are tried again with the wider route
update pipeline.course_page_cycle_state set capture_at = null, capture_outcome = 'given_back_s1914', updated_at = now()
 where capture_outcome = 'no_buildable_view';

do $$
declare v_def text; v_n integer;
  -- the cycle
  t1 text := E'      v_view := security.declared_view_url_v1(c.provider_id, v_url, v_year);\n';
  u1 text := E'      v_view := security.course_page_cycle_view_v1(c.provider_id, v_url, v_year);  -- CF-247 s1914: plain-page and cookie views too\n';
  t2 text := E' through its declared view'',\n                   ''course_cycle'', ''firecrawl'', null,';
  u2 text := E' through its declared view'',\n                   ''course_cycle'', case when v_view ? ''cookie'' then ''direct_first'' else ''firecrawl'' end, v_view->>''cookie'',  -- CF-247 s1914';
  t3 text := E'set capture_at = now(), capture_outcome = ''no_buildable_view''';
  u3 text := E'set capture_at = null, capture_outcome = ''no_buildable_view''';
  t4 text := E'         and o.view_open\n';
  u4 text := E'         and o.view_open\n'
          || E'         -- CF-247 s1914: a course with no buildable view waits only until its university''s mapping changes\n'
          || E'         and not (t.capture_outcome = ''no_buildable_view''\n'
          || E'                  and t.updated_at >= coalesce((select max(greatest(mv.created_at, mv.qualified_at)) from pipeline.uni_adapter_mapping_versions mv where mv.provider_id = t.provider_id), ''-infinity'')\n'
          || E'                  and t.updated_at >= coalesce((select max(mms.updated_at) from pipeline.mapping_module_state mms where mms.provider_id = t.provider_id), ''-infinity''))\n';
  t5 text := E'''view_fails_on_host'', v_viewfail,';
  u5 text := E'''view_fails_on_host'', v_viewfail, ''due'', v_due,';
  t6 text := E'  v_hold_prov uuid[] := ''{}'';';
  u6 text := E'  v_due integer := 0; v_stall integer := greatest(2, least(60, security.pipeline_num_v1(''course_cycle.stall_ticks'', 5)))::integer;  -- CF-247 s1914 (fixed: the setting''s own range)\n'
          || E'  v_hold_prov uuid[] := ''{}'';';
  t7 text := E'  insert into pipeline.course_page_cycle_runs(ms, counts, detail)\n';
  u7 text := E'  -- CF-247 s1914: courses due for a capture now (linked, not stamped inside the cadence, not waiting for a mapping change)\n'
          || E'  select count(*) into v_due from pipeline.course_page_cycle_state t\n'
          || E'   where t.link_url is not null and (t.capture_at is null or t.capture_at < now() - make_interval(days => v_days)) and t.capture_outcome is distinct from ''no_buildable_view'';\n'
          || t7;
  t8 text := E'jsonb_build_object(''credits_today'', v_credits, ''credit_cap'', v_cap, ''gate_open'', v_gate_open, ''errors'', v_errs));\n';
  u8 text := t8
          || E'  -- CF-247 s1914: stall alarm: course_cycle.stall_ticks ticks in a row with no capture and no read while courses were due\n'
          || E'  if v_due > 0 and v_caps = 0 and v_reads_sub = 0\n'
          || E'     and (select count(*) from (select r.counts from pipeline.course_page_cycle_runs r order by r.id desc limit v_stall) z\n'
          || E'           where coalesce((z.counts->>''captures'')::int, 0) = 0 and coalesce((z.counts->>''reads'')::int, 0) = 0 and coalesce((z.counts->>''due'')::int, 0) > 0) >= v_stall then\n'
          || E'    begin\n'
          || E'      perform security.platform_alerts_add_v1(null, ''course_page_cycle:stall'', ''raised'', ''critical'',\n'
          || E'        format(''Course page cycle stalled: %s ticks with no capture and no read'', v_stall),\n'
          || E'        format(''%s courses are due, but the last %s ticks captured and read nothing (no view %s, view fails on host %s, credits today %s of %s, gate %s). Look at pipeline.course_page_cycle_runs.'',\n'
          || E'               v_due, v_stall, v_noview, v_viewfail, v_credits, v_cap, v_gate_open),\n'
          || E'        ''course-page-cycle:stall:'' || to_char(now() at time zone ''Australia/Sydney'', ''YYYYMMDDHH24''));\n'
          || E'    exception when others then\n'
          || E'      perform security.field_check_error_v1(''course_page_cycle_alarm'', sqlstate, left(sqlerrm, 300));\n'
          || E'    end;\n'
          || E'  end if;\n';
  -- the capture route
  c1 text := '[A-Za-z0-9_]+=';
  d1 text := '[A-Za-z0-9_-]+=';
  -- the mapping check
  m1 text := E'''data_path'') then v_err := v_err || ''page_view.type''::text; end if;\n';
  n1 text := m1
          || E'  -- CF-247 s1914: a page_view the capture route cannot build is refused\n'
          || E'  if jsonb_typeof(p->''page_view'') = ''object'' and not security.page_view_buildable_v1(p->''page_view'') then\n'
          || E'    v_err := v_err || ''page_view cannot be built: query needs query, intl_url needs suffix, data_path needs template, cookie needs name and value, click needs actions''::text;\n'
          || E'  end if;\n';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '72e730d5f9466ea6354e956bca70765f' then
    raise exception 's1914: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1912)';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure) <> '6c78fa633a848938c541b9f1c8b756f2' then
    raise exception 's1914: security.ondemand_page_capture_v2 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where proname = 'uni_adapter_mapping_check_v1' and pronamespace = 'security'::regnamespace) <> '8e4cdf766aa05673b6f835432a3f6882' then
    raise exception 's1914: security.uni_adapter_mapping_check_v1 is not the expected live body (CF-247 s1903)';
  end if;

  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, t1, ''))) / length(t1); if v_n <> 1 then raise exception 's1914: view line found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, t2, ''))) / length(t2); if v_n <> 1 then raise exception 's1914: capture call found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, t3, ''))) / length(t3); if v_n <> 1 then raise exception 's1914: no-view stamp found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, t4, ''))) / length(t4); if v_n <> 1 then raise exception 's1914: view_open filter found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, t5, ''))) / length(t5); if v_n <> 2 then raise exception 's1914: count line found % time(s), expected 2', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, t6, ''))) / length(t6); if v_n <> 1 then raise exception 's1914: declaration found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, t7, ''))) / length(t7); if v_n <> 1 then raise exception 's1914: run insert found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, t8, ''))) / length(t8); if v_n <> 1 then raise exception 's1914: run detail found % time(s)', v_n; end if;
  execute replace(replace(replace(replace(replace(replace(replace(replace(v_def, t1, u1), t2, u2), t3, u3), t4, u4), t5, u5), t6, u6), t7, u7), t8, u8);

  v_def := pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, c1, ''))) / length(c1); if v_n <> 2 then raise exception 's1914: cookie name pattern found % time(s), expected 2', v_n; end if;
  execute replace(v_def, c1, d1);

  v_def := pg_get_functiondef((select oid from pg_proc where proname = 'uni_adapter_mapping_check_v1' and pronamespace = 'security'::regnamespace));
  v_n := (length(v_def) - length(replace(v_def, m1, ''))) / length(m1); if v_n <> 1 then raise exception 's1914: page_view type check found % time(s)', v_n; end if;
  execute replace(v_def, m1, n1);

  if position('CF-247 s1914' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0
     or position('[A-Za-z0-9_-]+=' in (select prosrc from pg_proc where oid = 'security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure)) = 0
     or position('CF-247 s1914' in (select prosrc from pg_proc where proname = 'uni_adapter_mapping_check_v1' and pronamespace = 'security'::regnamespace)) = 0 then
    raise exception 's1914: an edit did not take';
  end if;
  -- self-test of the buildable rule (rolled back with the migration if it fails)
  if not security.page_view_buildable_v1('{"type":"none"}') or not security.page_view_buildable_v1('{"type":"cookie","name":"a-b","value":"x"}')
     or security.page_view_buildable_v1('{"type":"intl_url","note":"x"}') or security.page_view_buildable_v1('{"type":"local_storage"}')
     or not security.page_view_buildable_v1('{"type":"query","query":"?a=b"}') then
    raise exception 's1914: page_view_buildable_v1 self-test failed';
  end if;
end
$$;
