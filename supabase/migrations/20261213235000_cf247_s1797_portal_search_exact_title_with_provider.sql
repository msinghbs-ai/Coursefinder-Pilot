-- CF-247 s1797 (7 Dec 2026, S1-Portal; Portal feedback Wave 3 item b: FB-11A.C02-C06, FB-11D Melbourne prompts 4-14, FB-11E.C04, C06):
-- the course whose title is exactly what was typed comes first (s1499), but only when the whole query is the title. A counsellor who adds the university
-- or a place ("Master of Information Technology UNSW", "Bachelor of Nursing at University of Sydney") lost the exact-title course below longer titles
-- that hold the same words (live 7 Dec: Master of Philosophy (Information Technology ...) ranked above Master of Information Technology at UNSW).
-- Also (S1-Feedback-Closure FBC-20261207-003): the full course name with the university returned 0 courses ("Master of Animation and Visual Effects
-- UNSW"), because the words left after the small words are dropped ("animation visual effects") became a strict programme filter that the title,
-- which holds "and", does not meet whole.
-- Change (eight in-place edits of catalogue.portal_course_search_v2, guarded by the live body md5 of s1505/s1511):
--   1. a new variable v_qcore: the typed text once the provider names are taken out (step 6a), and again once the places are taken out (step 6),
--      each with a leading or trailing in, at, from or near removed (edits 1 to 3);
--   2. before step 17, the courses whose title equals the typed text or one of those (the folded-title index, = any) are found once (edit 5);
--   3. such a course meets the programme test (edits 6 and 7), and comes first in the best order (edit 4, the s1499 test widened).
--   4. (FB-11E.C02-02, FBC-20261207-008) the cache hit counter of a stored query meaning never waits for a row lock (edit 8): a search that met a
--      cached query while another session held that cache row waited until the statement time limit (57014 at 09:19:24 UTC, "while updating
--      tuple ... in relation query_embedding_cache"). The row is now taken with skip locked; when it is held, that one hit is not counted.
-- Nothing else changes: level, provider, place, fee and intake constraints, the alternatives and the other sorts are as before. A provider that search does not recognise is not removed,
-- so its query behaves as today (recognition is configuration: catalogue.provider_aliases).
-- G1: no job. G2: no value (the connector words are grammar, as the step 10 stop words). G3: no consumer object (checked below). No spend.
-- Replaces: catalogue.portal_course_search_v2 as left by 20261210120000 (s1511, body md5 cc0e38d2bab02445ab35fd2ebd374cff)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $m$
declare
  v jsonb := security.consumer_api_check_v1();
  d text;
  r1_old constant text := $o$  v_codes text[] := '{}'; v_qtitle text;$o$;
  r1_new constant text := $o$  v_codes text[] := '{}'; v_qtitle text;
  v_qcore text[] := '{}';  -- s1797: the typed text less the provider names, then less the places, as exact titles$o$;
  r2_old constant text := $o$  -- 6. countries, states and campus cities (as v1)$o$;
  r2_new constant text := $o$  v_qcore := v_qcore || regexp_replace(btrim(v_t), '^((in|at|from|near) )+|( (in|at|from|near))+$', '', 'g');  -- s1797: after the provider names  -- fixed: connector words (grammar)
  -- 6. countries, states and campus cities (as v1)$o$;
  r3_old constant text := $o$  -- 7. institution type (alias_institution_type words)$o$;
  r3_new constant text := $o$  v_qcore := v_qcore || regexp_replace(btrim(v_t), '^((in|at|from|near) )+|( (in|at|from|near))+$', '', 'g');  -- s1797: after the places  -- fixed: connector words (grammar)
  -- 7. institution type (alias_institution_type words)$o$;
  r4_old constant text := $o$    v_qids := array(select c.id from catalogue.courses c where security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) = v_qtitle);$o$;
  r4_new constant text := $o$    v_qids := array(select c.id from catalogue.courses c where security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) = any(array_remove(array_remove(array[v_qtitle] || v_qcore, ''), null)));  -- s1797: or the typed text less the provider and places$o$;
  r5_old constant text := $o$  -- 17. every course in scope that meets the constraints an alternative may never miss$o$;
  r5_new constant text := $o$  -- s1797: the courses whose title is the typed text, or the typed text less the provider names or the places, meet the programme test (below)
  v_qtitle := nullif(security.portal_fold_v1(v_q_raw), '');
  v_qids := array(select c.id from catalogue.courses c where security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) = any(array_remove(array_remove(array[v_qtitle] || v_qcore, ''), null)));
  -- 17. every course in scope that meets the constraints an alternative may never miss$o$;
  r6_old constant text := $o$    insert into pg_temp.portal_v2_prog select d.course_id from search.course_documents d where d.course_title ilike '%' || replace(v_prog, ' ', '%') || '%' on conflict do nothing;$o$;
  r6_new constant text := $o$    insert into pg_temp.portal_v2_prog select d.course_id from search.course_documents d where d.course_title ilike '%' || replace(v_prog, ' ', '%') || '%' on conflict do nothing;
    insert into pg_temp.portal_v2_prog select q.id from unnest(v_qids) q(id) on conflict do nothing;  -- s1797: an exact-title course$o$;
  r7_old constant text := $o$         v_prog is null or (' ' || security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) || ' ') like '% ' || v_prog || ' %',$o$;
  r8_old constant text := $o$             expires_at = greatest(expires_at, now() + make_interval(hours => security.portal_search_num_v1('query_cache_hours', 720)::int)) where cache_key = v_key;$o$;
  r8_new constant text := $o$             expires_at = greatest(expires_at, now() + make_interval(hours => security.portal_search_num_v1('query_cache_hours', 720)::int))
       where cache_key = (select k.cache_key from search.query_embedding_cache k where k.cache_key = v_key for update skip locked);  -- s1797: a held cache row is never waited for (one hit not counted)$o$;
  r7_new constant text := $o$         v_prog is null or c.id = any(v_qids) or (' ' || security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) || ' ') like '% ' || v_prog || ' %',  -- s1797: an exact-title course meets it$o$;
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'catalogue.portal_course_search_v2(jsonb)'::regprocedure) <> 'cc0e38d2bab02445ab35fd2ebd374cff' then
    raise exception 'pre-check: the live catalogue.portal_course_search_v2 is not the s1505/s1511 body';
  end if;
  d := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);
  if (length(d) - length(replace(d, r1_old, ''))) / length(r1_old) <> 1 then raise exception 'edit 1: the declaration is not found exactly once'; end if;
  if (length(d) - length(replace(d, r2_old, ''))) / length(r2_old) <> 1 then raise exception 'edit 2: step 6 is not found exactly once'; end if;
  if (length(d) - length(replace(d, r3_old, ''))) / length(r3_old) <> 1 then raise exception 'edit 3: step 7 is not found exactly once'; end if;
  if (length(d) - length(replace(d, r4_old, ''))) / length(r4_old) <> 1 then raise exception 'edit 4: the exact-title test is not found exactly once'; end if;
  if (length(d) - length(replace(d, r5_old, ''))) / length(r5_old) <> 1 then raise exception 'edit 5: step 17 is not found exactly once'; end if;
  if (length(d) - length(replace(d, r6_old, ''))) / length(r6_old) <> 1 then raise exception 'edit 6: the programme list is not found exactly once'; end if;
  if (length(d) - length(replace(d, r7_old, ''))) / length(r7_old) <> 1 then raise exception 'edit 7: the programme test is not found exactly once'; end if;
  if (length(d) - length(replace(d, r8_old, ''))) / length(r8_old) <> 1 then raise exception 'edit 8: the cache counter update is not found exactly once'; end if;
  execute replace(replace(replace(replace(replace(replace(replace(replace(d, r1_old, r1_new), r2_old, r2_new), r3_old, r3_new), r4_old, r4_new), r5_old, r5_new), r6_old, r6_new), r7_old, r7_new), r8_old, r8_new);
  if position('s1797: or the typed text less the provider and places' in (select prosrc from pg_proc where oid = 'catalogue.portal_course_search_v2(jsonb)'::regprocedure)) = 0 then
    raise exception 'post-check: the s1797 exact-title test is not in the live body';
  end if;
end $m$;

-- post-check: the exact-title course is first when the university is typed (a live course; read only)
do $p$
declare v jsonb; v_first text;
begin
  v := catalogue.portal_course_search_v2(jsonb_build_object('q', 'Master of Information Technology UNSW'));
  v_first := v->'exact'->0->>'title';
  if v_first is distinct from 'Master of Information Technology' then
    raise exception 'post-check: "Master of Information Technology UNSW" ranks % first', coalesce(v_first, 'nothing');
  end if;
end $p$;
