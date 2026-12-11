-- CF-247 s1912: the course page cycle stops capturing a host where the university's declared view keeps failing, and records why (fix to s1905).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 and 23:06/23:07 (no-chat flow, within the existing scheduler and limits).
-- A reported fix (COORD-S1 12 Dec 00:15) that ships live at once. Generic engine work, no catalogue value.
--
-- Measured 00:40 AEDT 12 Dec: in 3 hours the cycle's captures on one university's handbook host failed 171 times in a row
-- (FIRECRAWL_NOT_ACCEPTED_NO_ANSWER: the declared view's click step is built for another host), 0 stored; and 300 courses a tick were marked
-- no_buildable_view with no record anywhere a lane reads.
-- Change: (1) each tick lists the (university, host) pairs whose last course_cycle.view_fail_streak cycle captures inside
-- course_cycle.view_fail_window_hours all failed; a course whose declared view lands on such a host is not captured, is marked view_fails_on_host
-- for the cadence, and its page fields are recorded held VIEW_FAILS_ON_HOST in the field check ledger; (2) a course with no buildable view is
-- recorded held NO_BUILDABLE_VIEW the same way. The ledger's gap follow-up opens a gap request with the ask below. A ledger row checked inside the
-- cadence with a value outcome (new, changed, same, absent on page) is left as it is. The hold lapses by itself once the window has no run of failures
-- (a new mapping version or a fixed link captures again).
-- Replaces: the cycle retrying a failing view on the same host every tick; no_buildable_view recorded only in the cycle's own state
-- Retires: nothing
-- G1: no job. G2: course_cycle.view_fail_streak, course_cycle.view_fail_window_hours. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'course_cycle.view_fail_streak', 'Course page cycle: failed captures in a row that hold a host',
        'When this many of the latest cycle captures on one university host failed (none stored), the cycle stops capturing that host and records VIEW_FAILS_ON_HOST.',
        'number', to_jsonb(10), 3, 100, 'captures', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3934, 'CF-247 s1912 (COORD-S1 12 Dec 00:15)'),
       ('pipeline', 'course_cycle.view_fail_window_hours', 'Course page cycle: window for failed captures on a host',
        'Only cycle captures inside this many hours count towards a host hold; the hold lapses once the window has no such run of failures.',
        'number', to_jsonb(6), 1, 72, 'hours', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3935, 'CF-247 s1912 (COORD-S1 12 Dec 00:15)')
on conflict do nothing;

insert into pipeline.field_gap_asks(reason_like, ask, sort)
values ('VIEW_FAILS_ON_HOST', 'the course''s own current page, or a declared view that works on this host', 15),
       ('NO_BUILDABLE_VIEW', 'a declared view (page_view) that fits this page''s address and host', 15)
on conflict do nothing;

create or replace function security.course_page_cycle_hold_v1(p_course uuid, p_provider uuid, p_year integer, p_reason text, p_detail jsonb)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1912: the cycle could not capture this course's page; record its page fields (the ledger's catalogue fields for fees, intakes and English
-- rows) as held with the reason, unless the ledger already holds a value outcome checked inside the cadence
declare v_rows jsonb; v_n integer := 0;
begin
  select coalesce(jsonb_agg(jsonb_build_object('course_id', p_course, 'field', f.field, 'reporting_year', p_year, 'provider_id', p_provider,
                                               'outcome', 'held', 'held_reason', p_reason, 'changed_by', 'engine',
                                               'source_kind', 'course_page_cycle', 'source_id', p_course::text,
                                               'detail', coalesce(p_detail, '{}'::jsonb) || jsonb_build_object('reason', p_reason))), '[]'::jsonb)
    into v_rows
    from (select distinct ff.field from pipeline.field_check_fields ff
           where ff.source = 'validator' and ff.match_field is null
             and ff.match_table in ('catalogue.course_fees', 'catalogue.course_intakes', 'catalogue.course_english_requirements')) f
   where not exists (select 1 from pipeline.field_check_ledger l
                      where l.course_id = p_course and l.field = f.field and l.reporting_year = p_year
                        and l.outcome in ('new', 'changed', 'same', 'absent_on_page')
                        and l.last_checked_at > now() - make_interval(days => security.pipeline_num_v1('workflow.university.cadence_days', 7)::integer));
  if jsonb_array_length(v_rows) > 0 then v_n := security.field_check_apply_v1(v_rows); end if;
  return v_n;
exception when others then
  perform security.field_check_error_v1('course_page_cycle', sqlstate, left(sqlerrm, 300));
  return 0;
end
$function$;
revoke all on function security.course_page_cycle_hold_v1(uuid, uuid, integer, text, jsonb) from public, anon, authenticated;

do $$
declare v_def text; v_n integer;
  a1 text := E'/ 100.0);  -- CF-247 s1910 (fixed: the settings'' own ranges)\n';
  b1 text := E'/ 100.0);  -- CF-247 s1910 (fixed: the settings'' own ranges)\n'
          || E'  v_hold_prov uuid[] := ''{}''; v_hold_host text[] := ''{}''; v_host text; v_viewfail integer := 0;  -- CF-247 s1912\n'
          || E'  v_streak integer := greatest(3, least(100, security.pipeline_num_v1(''course_cycle.view_fail_streak'', 10)))::integer;  -- CF-247 s1912 (fixed: the setting''s own range)\n';
  a2 text := E'  v_gate_open := v_credits < v_cap;\n';
  b2 text := E'  v_gate_open := v_credits < v_cap;\n'
          || E'  -- CF-247 s1912: hosts where the last course_cycle.view_fail_streak cycle captures inside the window all failed\n'
          || E'  select coalesce(array_agg(h.provider_id), ''{}''), coalesce(array_agg(h.host), ''{}'') into v_hold_prov, v_hold_host\n'
          || E'    from (select k.provider_id, lower(substring(k.page_url from ''^https?://([^/?#]+)'')) host, array_agg(k.state order by k.created_at desc) st\n'
          || E'            from pipeline.ondemand_crawls k\n'
          || E'           where k.requested_via = ''course_cycle'' and k.page_url is not null and k.state in (''done'', ''failed'')\n'
          || E'             and k.created_at > now() - make_interval(hours => greatest(1, least(72, security.pipeline_num_v1(''course_cycle.view_fail_window_hours'', 6)))::integer)  -- fixed: the setting''s own range\n'
          || E'           group by 1, 2) h\n'
          || E'   where cardinality(h.st) >= v_streak and not (''done'' = any (h.st[1:v_streak]));\n';
  a3 text := E'      begin\n        v_res := security.ondemand_page_capture_v3(c.provider_id, v_view->>''url'',';
  b3 text := E'      v_host := lower(substring(v_view->>''url'' from ''^https?://([^/?#]+)''));  -- CF-247 s1912\n'
          || E'      if exists (select 1 from unnest(v_hold_prov, v_hold_host) hh(p, h) where hh.p = c.provider_id and hh.h = v_host) then\n'
          || E'        v_viewfail := v_viewfail + 1;\n'
          || E'        update pipeline.course_page_cycle_state set capture_at = now(), capture_outcome = ''view_fails_on_host'', link_url = v_url, updated_at = now() where course_id = c.course_id;\n'
          || E'        perform security.course_page_cycle_hold_v1(c.course_id, c.provider_id, v_year, ''VIEW_FAILS_ON_HOST'',\n'
          || E'                  jsonb_build_object(''host'', v_host, ''mapping_version'', v_view->''mapping_version'', ''view_type'', v_view->''type''));\n'
          || E'        continue;\n'
          || E'      end if;\n'
          || a3;
  a4 text := E'capture_outcome = ''no_buildable_view'', link_url = v_url, updated_at = now() where course_id = c.course_id;\n';
  b4 text := a4
          || E'        perform security.course_page_cycle_hold_v1(c.course_id, c.provider_id, v_year, ''NO_BUILDABLE_VIEW'', jsonb_build_object(''link'', v_url));  -- CF-247 s1912\n';
  a5 text := E'''no_view'', v_noview,';
  b5 text := E'''no_view'', v_noview, ''view_fails_on_host'', v_viewfail,';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '1422c7c59f2721aa8699887b7512fda2' then
    raise exception 's1912: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1911)';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1);
  if v_n <> 1 then raise exception 's1912: the s1910 declaration is found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2);
  if v_n <> 1 then raise exception 's1912: the credit gate line is found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a3, ''))) / length(a3);
  if v_n <> 1 then raise exception 's1912: the capture call is found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a4, ''))) / length(a4);
  if v_n <> 1 then raise exception 's1912: the no-view mark is found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a5, ''))) / length(a5);
  if v_n <> 2 then raise exception 's1912: the no-view count is found % time(s), expected 2', v_n; end if;
  execute replace(replace(replace(replace(replace(v_def, a1, b1), a2, b2), a3, b3), a4, b4), a5, b5);
  if position('CF-247 s1912' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1912: the tick did not take the edit';
  end if;
end
$$;
