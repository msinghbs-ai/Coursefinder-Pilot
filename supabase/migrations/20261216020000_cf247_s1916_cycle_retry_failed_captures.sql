-- CF-247 s1916: the course page cycle tries a failed or refused capture again after course_cycle.retry_failed_hours, not after the 7-day cadence;
-- and the page capture worker accepts the same cookie names as the platform check (fix to s1905 and s1914).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (item 3) and 23:06/23:07. A reported fix that ships live at once. Generic
-- engine work, no catalogue value.
--
-- Measured 01:37 AEDT 12 Dec, first ticks on s1914: tick 32 captured 100 and read 200 (due 17,687); tick 33 sent 97 cookie captures and all 97 failed
-- COOKIE_INVALID: the page capture worker (edge function ondemand-crawl) checks the cookie name with its own pattern, which s1914 widened only in
-- the database. Those courses were also stamped for the 7-day cadence, because a capture is stamped when it is requested, so a failure waits a week.
-- Change: (1) ondemand-crawl accepts cookie names with "-" (same pattern as ondemand_page_capture_v2 since s1914); (2) the cycle treats a course
-- whose last capture failed, was refused, or was held for a failing host as due again after course_cycle.retry_failed_hours (default 6, the same
-- as course_cycle.view_fail_window_hours, so a held host is tried again once its window has passed).
-- Replaces: a failed or refused capture waiting the whole 7-day cadence
-- Retires: nothing
-- G1: no job. G2: course_cycle.retry_failed_hours. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'course_cycle.retry_failed_hours', 'Course page cycle: hours before a failed capture is tried again',
        'A course whose last cycle capture failed, was refused, or was held for a failing host is due again after this many hours (otherwise a capture waits the 7-day cadence).',
        'number', to_jsonb(6), 1, 168, 'hours', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3937, 'CF-247 s1916')
on conflict do nothing;

do $$
declare v_def text; v_n integer;
  a1 text := '(t.capture_at is null or t.capture_at < now() - make_interval(days => v_days))';
  b1 text := '(t.capture_at is null or t.capture_at < now() - make_interval(days => v_days)'
          || ' or ((t.capture_outcome in (''capture_failed'', ''capture_refused'', ''view_fails_on_host'') or t.capture_outcome like ''refused:%'')'
          || ' and t.capture_at < now() - make_interval(hours => v_retry)))';
  a2 text := E'  v_due integer := 0;';
  b2 text := E'  v_retry integer := greatest(1, least(168, security.pipeline_num_v1(''course_cycle.retry_failed_hours'', 6)))::integer;  -- CF-247 s1916 (fixed: the setting''s own range)\n'
          || a2;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> 'c009edab99571f06cf0009639c933793' then
    raise exception 's1916: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1914)';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1); if v_n <> 2 then raise exception 's1916: due test found % time(s), expected 2', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2); if v_n <> 1 then raise exception 's1916: declaration found % time(s)', v_n; end if;
  execute replace(replace(v_def, a1, b1), a2, b2);
  if position('CF-247 s1916' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1916: the edit did not take';
  end if;
end
$$;
