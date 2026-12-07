-- CF-247 s1797 (7 Dec 2026, S1-Portal; Portal feedback Wave 3 item b: FB-11A.C02-C06, FB-11D Melbourne prompts 4-14, FB-11E.C04, C06):
-- the course whose title is exactly what was typed comes first (s1499), but only when the whole query is the title. A counsellor who adds the university
-- or a place ("Master of Information Technology UNSW", "Bachelor of Nursing at University of Sydney") lost the exact-title course below longer titles
-- that hold the same words (live 7 Dec: Master of Philosophy (Information Technology ...) ranked above Master of Information Technology at UNSW).
-- Change (three in-place edits of catalogue.portal_course_search_v2, guarded by the live body md5 of s1505/s1511):
--   1. a new variable v_qcore: the typed text once the provider names are taken out (step 6a), and again once the places are taken out (step 6),
--      each with a leading or trailing in, at, from or near removed;
--   2. the exact-title test (step 18) also takes a course whose title equals one of those, through the same folded-title index (= any).
-- Nothing else changes: the constraints, the alternatives and the other sorts are as before. A provider that search does not recognise is not removed,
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
  execute replace(replace(replace(replace(d, r1_old, r1_new), r2_old, r2_new), r3_old, r3_new), r4_old, r4_new);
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
