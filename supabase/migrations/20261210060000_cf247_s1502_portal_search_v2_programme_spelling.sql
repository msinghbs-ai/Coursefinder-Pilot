-- CF-247 s1502 (1 Dec 2026, S1-Build single engineering channel; Platform Admin 12:33 AEDT, PC-20261201-NO-CI-CHURN priority 1): Portal search v2,
-- Study in Australia, "nursin in sydne under 30K" failed (57014 statement timeout at 8 s) or, when it answered, returned 1,225 courses in Sydney under
-- A$30,000 instead of the 4 nursing courses "nursing in sydney under 30K" returns.
--   * "sydne" was already read as Sydney (stage 11, city spelling), but "nursin" is no whole word of any course title, so it was only a ranking word:
--     no programme constraint, every course in Sydney under the budget, and an embedding asked for the unknown word.
--   * Stage timing (rolled-back probe 46554662323): stage 17 took 2.1 to 2.7 s for every query, the 4-course nursing query included. Its programme
--     test "title holds the programme or the meaning is close" is an OR with the left-joined meaning table, so every course in scope (24,009 AU) was read.
-- Change, in the s1499 function (live md5 checked first), by replacing four checked fragments:
--   1. stage 12b: with no programme found, a left word of 5 or more letters that no title holds whole is a programme word typed short or misspelt when
--      exactly one title word completes it (1 to 3 more letters), or, with none, exactly one title word sharing its first four letters is nearest within
--      the spelling distances stage 11 uses for cities (v_d_short, v_d_long). It becomes the programme constraint; its chip carries "from" and "corrected"
--      ("Nursing (you typed nursin)", as a corrected city). Two or more candidates: the word stays a ranking word, as before.
--   2. stage 17: the courses a programme may hold (title holds it, or close in meaning) are listed first in a temporary table, and only those are read.
--      The same courses as the OR, without reading every course in scope.
-- Every query whose words are all title words, or that has no programme, answers as before (checked below against the function it replaces).
-- G1: no job. G2: no new value (the completion length and the four-letter stem are fixed with the reason). G3: no consumer object (checked). Locks and
-- cron unchanged. No spend. portal.search_function_version is unchanged (v2 live since 1 Dec 00:25 UTC).
-- Replaces: catalogue.portal_course_search_v2 as changed by 20261210030000 (s1499)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure)) <> '8b596179492832be9488968afdee2cf3' then
    raise exception 'pre-check: catalogue.portal_course_search_v2 changed since it was read';
  end if;
end $g$;

create temp table s1502_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron;

do $c$
begin
  execute replace(pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure), 'FUNCTION catalogue.portal_course_search_v2(', 'FUNCTION pg_temp.s1502_v2_before(');
end $c$;

do $r$
-- the fragments are text of the function body, dollar-quoted as function bodies are
declare d text := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);
        f text[] := array[
$function$v_prog text; v_prog_from text; v_topic text;$function$,
$function$  v_topic := (select string_agg(z.w, ' ' order by z.n) from (select u.w, min(u.n) n from unnest(v_left)$function$,
$function$jsonb_build_object('key', 'programme', 'label', initcap(v_prog), 'value', v_prog, 'kind', 'constraint', 'removable', true);$function$,
$function$  truncate pg_temp.portal_v2_pass;
  insert into pg_temp.portal_v2_pass (course_id,$function$,
$function$     and (v_prog is null
          or (d.course_title ilike '%' || replace(v_prog, ' ', '%') || '%')
          or vv.sim >= v_simmin);$function$];
        t text[] := array[
$function$v_prog text; v_prog_from text; v_prog_corr boolean := false; v_topic text;$function$,
$function$  -- 12b. s1502: no programme found. A left word of 5 or more letters that no title holds whole is a programme word typed short or misspelt when exactly
  -- one title word completes it (1 to 3 more letters) or, with none, exactly one title word sharing its first four letters is nearest within the city
  -- spelling distances. Two or more candidates: the word stays a ranking word.
  if v_prog is null and cardinality(v_left) > 0 then
    foreach v_w in array v_left loop
      continue when length(v_w) < 5 or v_w ~ '[0-9]' or plainto_tsquery('english', v_w)::text = '';
      declare v_pc text[]; v_pmax integer := case when length(v_w) >= 7 then v_d_long else v_d_short end; v_pbest integer; v_pnext integer;
      begin
        v_pc := array(select distinct t.tw
                        from (select distinct d.course_title from search.course_documents d where d.course_title ilike '%' || v_w || '%') d
                        cross join lateral regexp_split_to_table(security.portal_fold_v1(d.course_title), ' ') t(tw)
                       where t.tw like v_w || '%' and length(t.tw) between length(v_w) + 1 and length(v_w) + 3  -- fixed: a word typed short by at most three letters
                       order by 1);
        if cardinality(v_pc) = 0 and v_pmax > 0 then
          create temp table if not exists portal_v2_ptypo (tw text primary key, dist integer) on commit drop;
          truncate pg_temp.portal_v2_ptypo;
          insert into pg_temp.portal_v2_ptypo
          select w.tw, security.portal_edit_distance_v1(v_w, w.tw, v_pmax + 1)
            from (select distinct t.tw
                    from (select distinct d.course_title from search.course_documents d where d.course_title ilike '%' || left(v_w, 4) || '%') d  -- fixed: the first four letters are taken as typed
                    cross join lateral regexp_split_to_table(security.portal_fold_v1(d.course_title), ' ') t(tw)
                   where t.tw like left(v_w, 4) || '%' and abs(length(t.tw) - length(v_w)) <= v_pmax) w
          on conflict do nothing;
          select min(dist) into v_pbest from pg_temp.portal_v2_ptypo where dist <= v_pmax;
          if v_pbest is not null then
            select min(dist) into v_pnext from pg_temp.portal_v2_ptypo where dist > v_pbest;
            v_pc := array(select tw from pg_temp.portal_v2_ptypo where dist = v_pbest order by tw);
            if cardinality(v_pc) <> 1 or (v_pnext is not null and v_pnext < v_pbest + 1) then v_pc := '{}'; end if;
          end if;
        end if;
        if cardinality(v_pc) = 1 then
          v_prog := v_pc[1]; v_prog_from := v_w; v_prog_corr := true;
          v_left := array_remove(v_left, v_w);
          exit;
        end if;
      end;
    end loop;
  end if;
  v_topic := (select string_agg(z.w, ' ' order by z.n) from (select u.w, min(u.n) n from unnest(v_left)$function$,
$function$(jsonb_build_object('key', 'programme', 'label', initcap(v_prog), 'value', v_prog, 'kind', 'constraint', 'removable', true)
                                || case when v_prog_corr then jsonb_build_object('from', v_prog_from, 'corrected', true) else '{}'::jsonb end);$function$,
$function$  truncate pg_temp.portal_v2_pass;
  -- s1502: the courses a programme may hold (the title holds it, or close in meaning) are listed first, so only those are read
  create temp table if not exists portal_v2_prog (course_id uuid primary key) on commit drop;
  truncate pg_temp.portal_v2_prog;
  if v_prog is not null then
    insert into pg_temp.portal_v2_prog select d.course_id from search.course_documents d where d.course_title ilike '%' || replace(v_prog, ' ', '%') || '%' on conflict do nothing;
    insert into pg_temp.portal_v2_prog select vv.course_id from pg_temp.portal_search_vec vv where vv.sim >= v_simmin on conflict do nothing;
    analyze pg_temp.portal_v2_prog;
  end if;
  insert into pg_temp.portal_v2_pass (course_id,$function$,
$function$     and (v_prog is null or d.course_id in (select p.course_id from pg_temp.portal_v2_prog p));  -- s1502: the same courses as the title-or-meaning test$function$];
        i int;
begin
  for i in 1 .. array_length(f, 1) loop
    if (length(d) - length(replace(d, f[i], ''))) / length(f[i]) <> 1 then raise exception 'pre-check: fragment % is not where it was read', i; end if;
    d := replace(d, f[i], t[i]);
  end loop;
  execute d;
end $r$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); q text; a jsonb; n jsonb; args jsonb; c jsonb; p jsonb;
begin
  select * into b from s1502_before;
  -- the same answer as before, query by query (programme, city, budget, provider, level, code, broad)
  foreach q in array array['nursing in sydney under 30K', 'MBA in Sydney', 'Bachelor of Nursing in Melbourne under $40,000 per year', 'University of Sydney nursing',
                           'master of data science Brisbane February 2027', '106623K', 'sydney under 30K'] loop
    args := jsonb_build_object('q', q, 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb);
    a := pg_temp.s1502_v2_before(args); n := catalogue.portal_course_search_v2(args);
    if a is distinct from n then
      raise exception 'post-check: "%" answers differently (exact % / %, alternatives % / %)', q, a->>'exact_total', n->>'exact_total', a->>'alternatives_total', n->>'alternatives_total';
    end if;
  end loop;
  -- the reported search now reads its programme and answers as the correctly spelt one
  c := catalogue.portal_course_search_v2(jsonb_build_object('q', 'nursin in sydne under 30K', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb));
  p := catalogue.portal_course_search_v2(jsonb_build_object('q', 'nursing in sydney under 30K', 'countries', jsonb_build_array('AU'), 'removed', '[]'::jsonb, 'relax', '[]'::jsonb));
  if (c->>'exact_total') is distinct from (p->>'exact_total') or (c->'exact') is distinct from (p->'exact') then
    raise exception 'post-check: "nursin in sydne under 30K" answers % exact, "nursing in sydney under 30K" %', c->>'exact_total', p->>'exact_total';
  end if;
  if not exists (select 1 from jsonb_array_elements(c->'understood') u where u->>'key' = 'programme' and u->>'value' = 'nursing' and u->>'from' = 'nursin' and (u->>'corrected')::boolean) then
    raise exception 'post-check: the programme chip is not Nursing corrected from nursin: %', c->'understood';
  end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: locks or cron changed'; end if;
  if md5(pg_get_functiondef('public.portal_course_search_v2(jsonb)'::regprocedure)) <> '09bf8782edf7492dad4097237ec936cc' then raise exception 'post-check: the public entry point changed'; end if;
end $post$;
