-- CF-247 s1505 (1 Dec 2026, S1-Build single engineering channel; Platform Admin 14:45 AEDT, BL-10 approved): Portal search v2 broad searches.
-- Searches with no programme keep every course in scope for the alternatives ("engin in perth": 2,617 exact, 21,391 alternatives). Stage timing
-- (rolled-back probe 46571022517): "engin in perth" 4.0 s, "perth" 2.6 s, "sydney under 30K" 3.2 s in a quiet database, and 10 to 15 s when busy,
-- against the signed-in 8 s limit. The largest single cost is stage 18, which folds every kept course title (security.portal_fold_v1, about 25 us a
-- title: 0.9 s for the 36,000 active courses) once to find a title equal to the typed text and once more for each ranking word.
-- Change, in the s1502 function (live body md5 checked first), by replacing three checked fragments:
--   1. Two indexes on the folded course title (the very expression stage 17 keeps as the card title): a b-tree for "the title is exactly what was
--      typed" and a trigram index for "the title holds this word". Built once; the courses table is written by its own writers as before.
--   2. Stage 18 reads the courses whose folded title equals the typed text (index) and, for each ranking word of three or more letters, the courses
--      whose folded title holds it (trigram index, then the same whole-word test as before); a shorter word is tested on the kept courses as before.
--      The ranking, the exact list, the alternatives and their counts are the same, row for row (checked below against the replaced function).
--   3. Stage 17 keeps only the courses that can be shown: a course missing more constraints than alternative_max_unmet is never read again (every
--      later step takes unmet <= that setting), so it is no longer written to the call's table ("sydney under 30K": 9,597 of 24,008 kept). The fee
--      of a course is worked out once (it was re-run at each of up to seven uses when a budget is set).
-- G1: no job. G2: no value (the three-letter floor is the trigram size, fixed with the reason). G3: no consumer object (checked). Locks and cron
-- unchanged. No spend. portal.search_function_version stays v2.
-- Replaces: catalogue.portal_course_search_v2 as changed by 20261210060000 (s1502)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the index builds and the function replace

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'catalogue.portal_course_search_v2(jsonb)'::regprocedure) <> '09ecbab6d6c9b0c74423ed5c23eafa98' then
    raise exception 'pre-check: catalogue.portal_course_search_v2 changed since it was read';
  end if;
end $g$;

create temp table s1505_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron;  -- every job, active or not: the idle guard pauses and releases jobs while this runs

do $c$
begin
  execute replace(pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure), 'FUNCTION catalogue.portal_course_search_v2(', 'FUNCTION pg_temp.s1505_v2_before(');
end $c$;

create index if not exists courses_portal_fold_title_idx on catalogue.courses (security.portal_fold_v1(coalesce(nullif(display_title, ''), canonical_title)));
create index if not exists courses_portal_fold_title_trgm_idx on catalogue.courses using gin (security.portal_fold_v1(coalesce(nullif(display_title, ''), canonical_title)) extensions.gin_trgm_ops);
comment on index catalogue.courses_portal_fold_title_idx is 'CF-247 s1505: Portal search v2 stage 18, the course whose folded title equals the typed text.';
comment on index catalogue.courses_portal_fold_title_trgm_idx is 'CF-247 s1505: Portal search v2 stage 18, the courses whose folded title holds a ranking word.';

do $r$
-- the fragments are text of the function body, dollar-quoted as function bodies are
declare d text := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);
        f text[] := array[
$function$v_prog text; v_prog_from text; v_prog_corr boolean := false; v_topic text;$function$,
$function$  v_qtitle := nullif(security.portal_fold_v1(v_q_raw), '');$function$,
$function$(v_qtitle is not null and security.portal_fold_v1(z.title) = v_qtitle) desc$function$,
$function$(select count(*) from unnest(v_words) w where (' ' || security.portal_fold_v1(s.title) || ' ') like '% ' || w || ' %')::real fts
                            from pg_temp.portal_v2_pass s where s.unmet <= v_max_unmet) t) f) z;$function$,
$function$  insert into pg_temp.portal_v2_pass (course_id, title, level_code, level_sort, fee, fee_cur, prog_ok, city_ok, state_ok, budget_ok, fee_year_ok, itype_ok, prov_ok, dur_ok, intake_ok, sim, next_start)
  select d.course_id,$function$,
$function$(select p.course_id from pg_temp.portal_v2_prog p));  -- s1502: the same courses as the title-or-meaning test$function$,
$function$end fee) f  -- fixed: the fee of the requested year, the budget's currency first$function$];
        t text[] := array[
$function$v_prog text; v_prog_from text; v_prog_corr boolean := false; v_qids uuid[] := '{}'; v_topic text;$function$,
$function$  v_qtitle := nullif(security.portal_fold_v1(v_q_raw), '');
  -- s1505 (BL-10): the folded titles are read through their indexes, not folded course by course: the course whose title is exactly the typed text,
  -- and, for each ranking word of three or more letters, the courses whose title holds it (the same whole-word test); a shorter word is tested below
  if v_qtitle is not null then
    v_qids := array(select c.id from catalogue.courses c where security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) = v_qtitle);
  end if;
  create temp table if not exists portal_v2_wordhit (course_id uuid primary key, n integer) on commit drop; truncate pg_temp.portal_v2_wordhit;
  if exists (select 1 from unnest(v_words) w where length(w) >= 3) then  -- fixed: a trigram index needs three letters
    insert into pg_temp.portal_v2_wordhit
    select h.id, count(*) from (
      select c.id from unnest(v_words) w
        join catalogue.courses c on security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) like '%' || w || '%'
                                and (' ' || security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) || ' ') like '% ' || w || ' %'
       where length(w) >= 3) h
    group by h.id;
  end if;$function$,
$function$(z.course_id = any(v_qids)) desc$function$,
$function$(coalesce(wh.n, 0) + case when exists (select 1 from unnest(v_words) w where length(w) < 3)
                                                      then (select count(*) from unnest(v_words) w where length(w) < 3 and (' ' || security.portal_fold_v1(s.title) || ' ') like '% ' || w || ' %') else 0 end)::real fts
                            from pg_temp.portal_v2_pass s left join pg_temp.portal_v2_wordhit wh on wh.course_id = s.course_id where s.unmet <= v_max_unmet) t) f) z;$function$,
$function$  -- s1505 (BL-10): only a course that can be shown is kept (every later read takes unmet <= alternative_max_unmet; the same count as the update below)
  insert into pg_temp.portal_v2_pass (course_id, title, level_code, level_sort, fee, fee_cur, prog_ok, city_ok, state_ok, budget_ok, fee_year_ok, itype_ok, prov_ok, dur_ok, intake_ok, sim, next_start)
  select x.* from (select d.course_id,$function$,
$function$(select p.course_id from pg_temp.portal_v2_prog p))  -- s1502: the same courses as the title-or-meaning test
  ) x(course_id, title, level_code, level_sort, fee, fee_cur, prog_ok, city_ok, state_ok, budget_ok, fee_year_ok, itype_ok, prov_ok, dur_ok, intake_ok, sim, next_start)
  where (case when x.prog_ok then 0 else 1 end) + (case when x.city_ok then 0 else 1 end) + (case when x.state_ok then 0 else 1 end)
       + (case when v_budget is not null then (case when x.budget_ok and x.fee_year_ok then 0 else 1 end) else (case when x.fee_year_ok then 0 else 1 end) end) + (case when x.itype_ok then 0 else 1 end) + (case when x.prov_ok then 0 else 1 end)
       + (case when x.dur_ok then 0 else 1 end) + (case when x.intake_ok then 0 else 1 end) <= v_max_unmet;$function$,
$function$end fee offset 0) f  -- s1505: worked out once a course (offset 0 keeps it from being re-run at each use); fixed: the fee of the requested year, the budget's currency first$function$];
        i int;
begin
  for i in 1 .. array_length(f, 1) loop
    if (length(d) - length(replace(d, f[i], ''))) / length(f[i]) <> 1 then raise exception 'pre-check: fragment % is not where it was read', i; end if;
    d := replace(d, f[i], t[i]);
  end loop;
  execute d;
end $r$;

-- the same answer as before, query by query (one statement each, so each comparison has the deploy's own statement time):
-- broad, typed title, short word, programme, city, budget, code, and the best sort on its second page
do $e$ declare args jsonb := jsonb_build_object('q', 'engin in perth', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb); a jsonb; n jsonb;
begin a := pg_temp.s1505_v2_before(args); n := catalogue.portal_course_search_v2(args);
  if a is distinct from n then raise exception 'post-check: "engin in perth" answers differently (exact % / %, alternatives % / %)', a->>'exact_total', n->>'exact_total', a->>'alternatives_total', n->>'alternatives_total'; end if;
end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', 'sydney under 30K', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb); a jsonb; n jsonb;
begin a := pg_temp.s1505_v2_before(args); n := catalogue.portal_course_search_v2(args);
  if a is distinct from n then raise exception 'post-check: "sydney under 30K" answers differently (exact % / %, alternatives % / %)', a->>'exact_total', n->>'exact_total', a->>'alternatives_total', n->>'alternatives_total'; end if;
end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', 'Bachelor of Business', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb); a jsonb; n jsonb;
begin a := pg_temp.s1505_v2_before(args); n := catalogue.portal_course_search_v2(args);
  if a is distinct from n then raise exception 'post-check: "Bachelor of Business" answers differently (exact % / %, alternatives % / %)', a->>'exact_total', n->>'exact_total', a->>'alternatives_total', n->>'alternatives_total'; end if;
end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', 'it in sydney', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb); a jsonb; n jsonb;
begin a := pg_temp.s1505_v2_before(args); n := catalogue.portal_course_search_v2(args);
  if a is distinct from n then raise exception 'post-check: "it in sydney" answers differently (exact % / %, alternatives % / %)', a->>'exact_total', n->>'exact_total', a->>'alternatives_total', n->>'alternatives_total'; end if;
end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', 'nursing in sydney under 30K', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb); a jsonb; n jsonb;
begin a := pg_temp.s1505_v2_before(args); n := catalogue.portal_course_search_v2(args);
  if a is distinct from n then raise exception 'post-check: "nursing in sydney under 30K" answers differently (exact % / %, alternatives % / %)', a->>'exact_total', n->>'exact_total', a->>'alternatives_total', n->>'alternatives_total'; end if;
end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', '106623K', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb); a jsonb; n jsonb;
begin a := pg_temp.s1505_v2_before(args); n := catalogue.portal_course_search_v2(args);
  if a is distinct from n then raise exception 'post-check: "106623K" answers differently (exact % / %, alternatives % / %)', a->>'exact_total', n->>'exact_total', a->>'alternatives_total', n->>'alternatives_total'; end if;
end $e$;
do $e$ declare args jsonb := jsonb_build_object('q', 'engin in perth', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb, 'sort', 'best', 'offset', 20, 'page_size', 20);
begin if pg_temp.s1505_v2_before(args) is distinct from catalogue.portal_course_search_v2(args) then raise exception 'post-check: best sort, second page answers differently'; end if;
end $e$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1505_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron then raise exception 'post-check: locks changed or a cron job was added'; end if;
  if md5(pg_get_functiondef('public.portal_course_search_v2(jsonb)'::regprocedure)) <> '09bf8782edf7492dad4097237ec936cc' then raise exception 'post-check: the public entry point changed'; end if;
end $post$;
