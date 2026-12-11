-- CF-247 s1919: the course page cycle's "due" count (and so its stall alarm) counts only courses the capture step can take now (fix to s1914).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 and 23:06/23:07. Generic engine work, no catalogue value.
--
-- Measured 03:05 AEDT 12 Dec: every course at a university with a proven view has been captured (0 capture-eligible left); the 8,706 still due
-- belong to universities the UniScout gate holds (s1918 now moves their runs). "due" counted all of them (15,512), so the s1917 alarm would raise a
-- false stall after 5 ticks of correctly capturing nothing. Change: "due" counts what the capture step selects: linked, proven binding, the
-- university's view open (UniScout gate), not waiting for a mapping change, and inside the cadence or retry rules. A real stall still alarms.
-- Replaces: "due" counting courses the capture step cannot take
-- Retires: nothing
-- G1: no job. G2: no new value. G3: no consumer object. Nothing dropped or deleted.

do $$
declare v_def text; v_n integer;
  a1 text := E'  select count(*) into v_due from pipeline.course_page_cycle_state t\n   where t.link_url is not null and ';
  b1 text := E'  select count(*) into v_due from pipeline.course_page_cycle_state t join unnest(v_prov, v_rk, v_open) o(provider_id, rk, view_open) using (provider_id)\n'
          || E'   where o.view_open  -- CF-247 s1919: only what the capture step can take now\n'
          || E'     and exists (select 1 from pipeline.coverage_course_pages b where b.course_id = t.course_id and b.status = ''bound''\n'
          || E'                   and (coalesce(b.identity_basis, '''') in (''cricos_code'', ''adapter_code'', ''nzqa_code'', ''manual'') or coalesce(b.basis, '''') = ''manual''))\n'
          || E'     and t.link_url is not null and ';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> 'ab1b9be3ed48381b22474621f286ddfa' then
    raise exception 's1919: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1918)';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1); if v_n <> 1 then raise exception 's1919: due count found % time(s)', v_n; end if;
  execute replace(v_def, a1, b1);
  if position('CF-247 s1919' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1919: the edit did not take';
  end if;
end
$$;
