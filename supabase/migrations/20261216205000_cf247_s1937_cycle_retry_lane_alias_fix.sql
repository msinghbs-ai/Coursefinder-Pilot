-- CF-247 s1937: fix of my s1930 (Engine-Screenshots, Platform Admin approval by name 12 Dec 2026 07:38 and 07:59). Reported by COORD-S1 10:40.
-- Replaces: the s1930 capture-lane line of security.course_page_cycle_tick_v1, whose table alias "s" PL/pgSQL resolved to the function's own record
--           variable s ("record "s" has no field "vet_failures""), so every cycle tick has failed since 09:51 AEDT and captured nothing
-- Retires: nothing
-- The alias is renamed (cs); nothing else changes. No d74_ function; no catalogue value; nothing dropped.

do $$
declare v_def text;
  v_old text := $o$select s.vet_failures from pipeline.course_page_cycle_state s where s.course_id = c.course_id$o$;
  v_new text := $n$select cs.vet_failures from pipeline.course_page_cycle_state cs where cs.course_id = c.course_id$n$;  -- CF-247 s1937: not the record variable s
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '22c898c914a8ec4001f83e92c2254ba2' then
    raise exception 's1937: security.course_page_cycle_tick_v1 is not the version this change was written against';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 's1937: the s1930 capture-lane line was not found once';
  end if;
  execute replace(v_def, v_old, v_new);
end $$;
