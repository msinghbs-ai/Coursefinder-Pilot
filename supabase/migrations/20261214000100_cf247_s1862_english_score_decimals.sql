-- CF-247 s1862 (9 Dec 2026, COORD; Platform Admin 9 Dec 05:31: "A: show bands as 6.0"; main-green fix). Portal reads only.
-- Since s1855 the Portal no longer shows the internal note, so Course details printed IELTS band minimums as "6" where the test publishes
-- "6.0". How many decimals a test's scores carry is configuration of the test, not code: ref.english_tests.score_scale.decimals (IELTS 1,
-- set live as a configuration row). portal.course_english_json_v1 now passes it to the Portal as score_decimals, and the Portal formats every
-- score of that test with it. No test name or university value is written in code (Rule 0, multi-country).
-- Guards: the live body is md5-checked first and the edit must be found exactly once. G1: no job. G2: no operational value (the decimals are
-- the test's configuration). G3: no consumer object (portal schema only). No spend. Nothing is dropped or deleted.
-- Replaces: portal.course_english_json_v1 (prosrc md5 3ada24c4b120ab6d3243d84e9d8480ae): each row gains score_decimals from the test's score scale
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
declare
  v_def text; v_new text;
  v_old constant text := $o$'test_code', t.code, 'test_name', t.name,$o$;
  v_rep constant text := $n$'test_code', t.code, 'test_name', t.name, 'score_decimals', nullif(t.score_scale->>'decimals', '')::int,  /* s1862 */$n$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'portal.course_english_json_v1(uuid)'::regprocedure) <> '3ada24c4b120ab6d3243d84e9d8480ae' then
    raise exception 's1862: portal.course_english_json_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('portal.course_english_json_v1(uuid)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 's1862: the edit point is not found exactly once';
  end if;
  v_new := replace(v_def, v_old, v_rep);
  execute v_new;
  if (select prosrc from pg_proc where oid = 'portal.course_english_json_v1(uuid)'::regprocedure) not like '%''score_decimals'', nullif(t.score_scale->>''decimals'', '''')::int%' then
    raise exception 's1862: edit not applied';
  end if;
end
$do$;
