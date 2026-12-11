-- CF-247 s1910: the course page cycle keeps time for its read step, so every stored capture goes to fields_v1 and D74 (fix to s1905).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 and 23:06/23:07. A reported fix that ships live at once (Immediate Live
-- Activation). Generic engine work.
--
-- Measured 00:05 AEDT 12 Dec: after s1909 the cycle captures (10 and 16 a tick; 28 crawls done, 12 stored) but reads 0: each capture is a
-- synchronous Firecrawl call, so the capture step used the rest of the 45-second tick and the read step never ran. Captures now stop at
-- course_cycle.capture_share_percent (35) of the tick after the re-point share, so the read step (one fields_v1 submission per university, $0)
-- always has the rest. The live tick body is md5-checked and each edit found once.
-- Replaces: the cycle's capture step running until the whole tick budget is spent
-- Retires: nothing
-- G1: no job. G2: course_cycle.capture_share_percent. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'course_cycle.capture_share_percent', 'Course page cycle: share of a tick for captures',
        'Captures stop once the re-point share plus this share of the tick''s time (gap.run_seconds) is used, so the read step always runs.',
        'number', to_jsonb(35), 5, 90, 'percent', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3933, 'CF-247 s1910 (fix to s1905)')
on conflict do nothing;

do $$
declare v_def text; v_n integer;
  a1 text := '/ 100.0);  -- CF-247 s1908 (fixed: the setting''s own range)';
  b1 text := '/ 100.0);  -- CF-247 s1908 (fixed: the setting''s own range)' || chr(10)
          || '  v_cut_capture timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1(''gap.run_seconds'', 45)' || chr(10)
          || '                              * least(95, greatest(5, least(95, security.pipeline_num_v1(''course_cycle.repoint_share_percent'', 50)))' || chr(10)
          || '                                        + greatest(5, least(90, security.pipeline_num_v1(''course_cycle.capture_share_percent'', 35)))) / 100.0);  -- CF-247 s1910 (fixed: the settings'' own ranges)';
  a2 text := E'      exit when clock_timestamp() >= v_cut or v_caps >= v_batch;\n';
  b2 text := E'      exit when clock_timestamp() >= v_cut_capture or v_caps >= v_batch;  -- CF-247 s1910: captures leave time for the read step\n';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '54b58241c168b0f03232a6a437333dd1' then
    raise exception 's1910: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1908)';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1);
  if v_n <> 1 then raise exception 's1910: the s1908 declaration is found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2);
  if v_n <> 1 then raise exception 's1910: the capture loop exit is found % time(s)', v_n; end if;
  execute replace(replace(v_def, a1, b1), a2, b2);
  if position('CF-247 s1910' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1910: the tick did not take the edit';
  end if;
end
$$;
