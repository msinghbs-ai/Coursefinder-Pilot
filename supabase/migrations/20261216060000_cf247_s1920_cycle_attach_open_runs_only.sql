-- CF-247 s1920: the course page cycle attaches the university template only to a UniScout run that is still open (fix to s1918).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (item 2) and 23:06/23:07. A defect in my own s1918, found live; it ships at
-- once. Generic engine work, no catalogue value.
--
-- Found 03:25 AEDT 12 Dec: every tick since 03:13 records the same error for one university: "run ... is closed or already follows a template".
-- security.university_run_start_v1 can close the run it opens in the same call (its plan gate); attaching a closed run raises, the error rolls back
-- the whole start, so no run is recorded and the same university is picked again every tick, taking one of the tick's UniScout starts.
-- Change: the template is attached only while the run is open (not done, failed or refused); a run the start itself closed stays recorded as it
-- is, so the university waits its cadence like any other.
-- Replaces: attaching a run the start already closed
-- Retires: nothing
-- G1: no job. G2: no new value. G3: no consumer object. Nothing dropped or deleted.

do $$
declare v_def text; v_n integer;
  a1 text := E'        if v_srun is not null then\n';
  b1 text := E'        if v_srun is not null and exists (select 1 from pipeline.university_runs ur2 where ur2.id = v_srun and ur2.template_key is null\n'
          || E'                                            and ur2.state not in (''done'', ''failed'', ''refused'')) then  -- CF-247 s1920: open runs only\n';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '953921311dd284344d0f780e144650a5' then
    raise exception 's1920: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1919)';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1); if v_n <> 1 then raise exception 's1920: attach test found % time(s)', v_n; end if;
  execute replace(v_def, a1, b1);
  if position('CF-247 s1920' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1920: the edit did not take';
  end if;
end
$$;
