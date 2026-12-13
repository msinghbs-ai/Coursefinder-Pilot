-- CF-247 s1917: the course page cycle's "waiting for a mapping change" test no longer drops courses that have no capture outcome yet; and the stall
-- alarm watches captures on their own (fix to s1914).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (item 3) and 23:06/23:07. A defect in my own s1914, found live; it ships at
-- once. Generic engine work, no catalogue value.
--
-- Found 02:05 AEDT 12 Dec: captures 0 in every tick since 01:51 although 16,832 courses are due and the credit gate is open. Cause: s1914's filter
-- "not (t.capture_outcome = 'no_buildable_view' and ...)" is NULL, not true, for a course with no outcome yet (16,768 of them), so those courses were
-- left out of the capture step altogether (the selection returned 0 rows, measured with explain analyze). The stall alarm did not fire because the
-- read step kept reading the stored backlog (200 a tick), and s1914 raised it only when captures AND reads were both 0.
-- Change: (1) the test reads the outcome with coalesce, so only courses marked no_buildable_view wait for a mapping change; (2) the alarm fires when
-- course_cycle.stall_ticks ticks in a row captured nothing while courses were due and the credit gate was open, whatever the read step did.
-- Replaces: s1914's NULL-unsafe no-view filter; the stall alarm needing reads to be 0 too
-- Retires: nothing
-- G1: no job. G2: no new value (course_cycle.stall_ticks reused). G3: no consumer object. Nothing dropped or deleted.

do $$
declare v_def text; v_n integer;
  a1 text := 'and not (t.capture_outcome = ''no_buildable_view''';
  b1 text := 'and not (coalesce(t.capture_outcome, '''') = ''no_buildable_view''  /* CF-247 s1917: NULL-safe */';
  a2 text := E'  if v_due > 0 and v_caps = 0 and v_reads_sub = 0\n';
  b2 text := E'  if v_due > 0 and v_caps = 0 and v_gate_open  -- CF-247 s1917: captures on their own\n';
  a3 text := '(select r.counts from pipeline.course_page_cycle_runs r order by r.id desc limit v_stall) z';
  b3 text := '(select r.counts, r.detail from pipeline.course_page_cycle_runs r order by r.id desc limit v_stall) z';
  a4 text := 'and coalesce((z.counts->>''reads'')::int, 0) = 0 and';
  b4 text := 'and coalesce((z.detail->>''gate_open'')::boolean, true) and';
  a5 text := 'format(''Course page cycle stalled: %s ticks with no capture and no read'', v_stall)';
  b5 text := 'format(''Course page cycle stalled: %s ticks with no capture'', v_stall)';
  a6 text := 'the last %s ticks captured and read nothing';
  b6 text := 'the last %s ticks captured nothing with the credit gate open (reads this tick %s)';
  a7 text := 'v_due, v_stall, v_noview,';
  b7 text := 'v_due, v_stall, v_reads_sub, v_noview,';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '66bec9501b0e239053d8e0364913235b' then
    raise exception 's1917: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1916)';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1); if v_n <> 1 then raise exception 's1917: no-view filter found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2); if v_n <> 1 then raise exception 's1917: alarm test found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a3, ''))) / length(a3); if v_n <> 1 then raise exception 's1917: alarm window found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a4, ''))) / length(a4); if v_n <> 1 then raise exception 's1917: alarm reads test found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a5, ''))) / length(a5); if v_n <> 1 then raise exception 's1917: alarm title found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a6, ''))) / length(a6); if v_n <> 1 then raise exception 's1917: alarm body found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a7, ''))) / length(a7); if v_n <> 1 then raise exception 's1917: alarm arguments found % time(s)', v_n; end if;
  execute replace(replace(replace(replace(replace(replace(replace(v_def, a1, b1), a2, b2), a3, b3), a4, b4), a5, b5), a6, b6), a7, b7);
  if position('CF-247 s1917' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1917: the edit did not take';
  end if;
end
$$;
