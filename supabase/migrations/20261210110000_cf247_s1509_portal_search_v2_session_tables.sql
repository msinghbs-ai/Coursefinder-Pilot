-- CF-247 s1509 (1 Dec 2026, S1-Build; Platform Admin 17:00 AEDT, BL-10 step 2 approved): Portal search v2 keeps its working tables for the session.
-- Every signed-in search is its own transaction. catalogue.portal_course_search_v2 created its eight temporary tables "on commit drop", so each search
-- created them again, and every cached plan of the function's statements that read them was thrown away and planned again: about 1 s a search
-- (measured: the same search 1.5 s first in a transaction, 0.55 s after). Through the API under load this took broad searches to 5 to 9 s, with one
-- 57014 at 8 s.
-- Change, in the s1505 function (live body md5 checked first), by whole-text replacements counted before they are made:
--   1. the eight working tables are created once a session and emptied at the start of each search, as now (every one is truncated before it is read),
--      so a search reuses the session's tables and its cached plans;
--   2. their two names shared with the v1 function (portal_search_vec, portal_search_rank) become portal_v2_vec and portal_v2_rank, so v1 and v2 never
--      meet in one session's tables;
--   3. the two ANALYZE statements go: each one invalidated the cached plans again on every search.
-- A table belongs to the session that made it and is emptied before each use: one search never reads another's rows.
-- Every answer is the same (checked below against the replaced function, one statement each).
-- G1: no job. G2: no value. G3: no consumer object (checked). Locks and cron jobs unchanged. No spend.
-- Replaces: catalogue.portal_course_search_v2 as changed by 20261210090000 (s1505)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'catalogue.portal_course_search_v2(jsonb)'::regprocedure) <> 'cc0e38d2bab02445ab35fd2ebd374cff' then
    raise exception 'pre-check: catalogue.portal_course_search_v2 changed since it was read';
  end if;
end $g$;

create temp table s1509_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron;  -- every job, active or not: the idle guard pauses and releases jobs

do $c$
begin
  execute replace(pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure), 'FUNCTION catalogue.portal_course_search_v2(', 'FUNCTION pg_temp.s1509_v2_before(');
end $c$;

do $r$
declare d text := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);
        f text[] := array[' on commit drop;', 'portal_search_vec', 'portal_search_rank', E'  analyze pg_temp.portal_v2_pass;\n', E'    analyze pg_temp.portal_v2_prog;\n'];
        t text[] := array[';', 'portal_v2_vec', 'portal_v2_rank', '', ''];  -- ';' alone: a create may share its line with the truncate that empties it
        n int[] := array[8, 5, 5, 1, 1];
        i int;
begin
  for i in 1 .. array_length(f, 1) loop
    if (length(d) - length(replace(d, f[i], ''))) / length(f[i]) <> n[i] then
      raise exception 'pre-check: "%" is found % times, not %', f[i], (length(d) - length(replace(d, f[i], ''))) / length(f[i]), n[i];
    end if;
    d := replace(d, f[i], t[i]);
  end loop;
  if d ~ 'on commit drop' or d ~ 'portal_search_(vec|rank)' or d ~* '\manalyze\M' then raise exception 'pre-check: a replacement was missed'; end if;
  execute d;
end $r$;

-- the same answer as before, query by query (one statement each, so each comparison has the deploy's own statement time)
do $e$ declare args jsonb := jsonb_build_object('q', 'engin in perth', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb);
begin if pg_temp.s1509_v2_before(args) is distinct from catalogue.portal_course_search_v2(args) then raise exception 'post-check: "engin in perth" answers differently'; end if; end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', 'sydney under 30K', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb);
begin if pg_temp.s1509_v2_before(args) is distinct from catalogue.portal_course_search_v2(args) then raise exception 'post-check: "sydney under 30K" answers differently'; end if; end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', 'nursin in sydne under 30K', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb);
begin if pg_temp.s1509_v2_before(args) is distinct from catalogue.portal_course_search_v2(args) then raise exception 'post-check: "nursin in sydne under 30K" answers differently'; end if; end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', 'Bachelor of Business', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb);
begin if pg_temp.s1509_v2_before(args) is distinct from catalogue.portal_course_search_v2(args) then raise exception 'post-check: "Bachelor of Business" answers differently'; end if; end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', '106623K', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb);
begin if pg_temp.s1509_v2_before(args) is distinct from catalogue.portal_course_search_v2(args) then raise exception 'post-check: "106623K" answers differently'; end if; end $e$;
-- a second search in the same session reuses the tables and answers as a first one does
do $e$ declare args jsonb := jsonb_build_object('q', 'MBA in Sydney', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb, 'sort', 'best', 'offset', 20, 'page_size', 20);
begin if pg_temp.s1509_v2_before(args) is distinct from catalogue.portal_course_search_v2(args) then raise exception 'post-check: "MBA in Sydney" (best, second page) answers differently'; end if; end $e$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1509_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron then raise exception 'post-check: locks changed or a cron job was added'; end if;
  if md5(pg_get_functiondef('public.portal_course_search_v2(jsonb)'::regprocedure)) <> '09bf8782edf7492dad4097237ec936cc' then raise exception 'post-check: the public entry point changed'; end if;
end $post$;
