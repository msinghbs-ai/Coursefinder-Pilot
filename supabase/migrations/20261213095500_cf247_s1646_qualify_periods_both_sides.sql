-- CF-247 s1646 (S2-Build, 5 Dec 2026; COORD-20261205-162, -165 (2), DEVC-20261205-030): qualification compares intakes like with like on both sides.
--   Issue: when a mapping declares its teaching periods (mapping.calendar.periods), security.uni_adapter_mapping_qualify_v2 (s1607 logic, carried by
--   s1645) kept only the pilot's (or baseline's) intakes in those periods, but every intake the mapping read. A July the pilot side dropped (outside
--   the periods) was still on the mapping side, so the sets never matched (Adelaide intakes 41 of 220).
--   Fix: the mapping side is filtered by the same periods: by month (v_tp) for month comparisons and by period name (v_tpn) for label comparisons.
--   Nothing else changes; without declared periods both sides compare whole sets as before.
-- Replaces: security.uni_adapter_mapping_qualify_v2 (md5 32d73687e0693fa00d4139cd093f5935), in place: two exact replacements, each found once.
-- Retires: the one-sided teaching-period filter.
-- No table, setting, cron or edge function. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) <> '32d73687e0693fa00d4139cd093f5935' then
    raise exception 's1646 pre-check: security.uni_adapter_mapping_qualify_v2 is not the expected definition'; end if;
end $pre$;

do $s1646$
declare d text; o text;
begin
  d := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
  -- month comparison: the mapping's months for the year, kept to the declared teaching-period months
  o := $o$from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) z where (z->>'year')::int = v_year) q where q.m is not null)$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1646: mapping month set not found once'; end if;
  d := replace(d, o, $n$from jsonb_array_elements(coalesce(f.o->'intakes', '[]'::jsonb)) z where (z->>'year')::int = v_year) q where q.m is not null and (v_tp is null or q.m = any (v_tp)))$n$);
  -- label comparison: the mapping's periods for the year, kept to the declared period names
  o := $o$                 where (z->>'year')::int = v_year) end ci,$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1646: mapping label set not found once'; end if;
  d := replace(d, o, $n$                 where (z->>'year')::int = v_year and (v_tpn is null or z->>'period' = any (v_tpn))) end ci,$n$);
  execute d;
end $s1646$;
