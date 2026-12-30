-- Guards: CF-247 s2330 Feeds-FourEnglishSkills. Run after its own migration, then rolled back. Courses are picked at run time.
--   (A) one course for each kind of held score (all four skills, writing and speaking only, a minimum for each with no skill named, none): Website v3 and Zoho v3 send the scores as held, null for a skill
--       that is not held, null when none is. The five v3 answers are read (Website v3 course and search, Zoho v3 course, courses and search); an answer without the course or its test fails;
--   (B) nothing else changes: without the new field the v3 answers are, byte for byte, the ones of the function before this change; the frozen v2 answers of both feeds are the same;
--   (C) all five answers were read for every kind, two skills with two nulls among them.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '100s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); x record; k record; v_new text; v_old text; v_keys text[] := '{}'; w jsonb; z jsonb; e jsonb; v_want jsonb; v_after jsonb := '{}'::jsonb; v_strip text := $s$select jsonb_set($1, '{item,english_requirements}', (select coalesce(jsonb_agg(e.value - 'subtest_scores' order by e.ordinality), '[]'::jsonb) from jsonb_array_elements($1 #> '{item,english_requirements}') with ordinality e))$s$; v_a jsonb; v_say text[] := '{}'; y record; v_seen jsonb := '{}'::jsonb; v_nulls integer := 0;
begin
  -- (A)
  for k in select * from (values ('all four', 4), ('two', 2), ('no skill named', -1), ('none', 0)) v(name, n) loop
    select c.stable_key, c.canonical_title, p.stable_key provider_key, q.component_scores held, t.code into x from catalogue.course_english_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active' join catalogue.providers p on p.id = c.provider_id join ref.english_tests t on t.id = q.english_test_id
     where q.status = 'active' and case k.n when -1 then q.component_scores ? 'minimum_each' when 0 then q.component_scores = '{}'::jsonb
                                            else (select count(*) from jsonb_each(q.component_scores) s where jsonb_typeof(s.value) = 'number' and s.key = any (string_to_array('listening reading speaking writing', ' '))) = k.n end
     order by (select count(*) from catalogue.course_english_requirements o where o.course_id = q.course_id and o.status = 'active') desc, q.id limit 1;
    if x.stable_key is null then v_say := v_say || format('%s: no such course today', k.name); continue; end if;
    v_want := case when k.n > 0 then (select jsonb_object_agg(s, x.held->s) from unnest(string_to_array('listening reading speaking writing', ' ')) s) end;
    w := public.website_v3_course(x.stable_key); z := public.zoho_v3_course(x.stable_key, null);
    -- the same entry in the five v3 answers that carry it: each must hold the course and its test, and send the score of each skill as held (null for a skill that is not held, null for the whole when none is)
    for y in select * from (values ('Website v3 course', w->'item'), ('Zoho v3 course', z->'item'),
               ('Website v3 search', (select i.value from jsonb_array_elements(public.website_v3_course_search(jsonb_build_object('provider_ids', jsonb_build_array(x.provider_key), 'keyword', x.canonical_title, 'has_english', true), 1, 50, null)->'items') i where i.value->>'course_id' = x.stable_key)),
               ('Zoho v3 search', (select i.value from jsonb_array_elements(public.zoho_v3_course_search(jsonb_build_object('provider_ids', jsonb_build_array(x.provider_key), 'keyword', x.canonical_title, 'has_english', true), 1, 50, null)->'items') i where i.value->>'course_id' = x.stable_key)),
               ('Zoho v3 courses', (select i.value from jsonb_array_elements(public.zoho_v3_courses(array[x.stable_key])->'items') i where i.value->>'course_id' = x.stable_key))) q(feed, j) loop
      select h.value into e from jsonb_array_elements(case when jsonb_typeof(y.j->'english_requirements') = 'array' then y.j->'english_requirements' else '[]'::jsonb end) h where h.value->>'test_code' = x.code;
      if e is null then raise exception '(A) %, %: the answer does not hold the test %: %', k.name, y.feed, x.code, left(y.j::text, 300); end if;
      if not e ? 'subtest_scores' or nullif(e->'subtest_scores', 'null'::jsonb) is distinct from (select jsonb_object_agg(q.key, coalesce(q.value, 'null'::jsonb)) from jsonb_each(v_want) q) then raise exception '(A) %, %: held %, sent %', k.name, y.feed, x.held, e; end if;
      if k.n > 0 and (select count(*) from jsonb_object_keys(e->'subtest_scores')) <> 4 then raise exception '(A) %, %: not four skills: %', k.name, y.feed, e; end if;
      v_seen := v_seen || jsonb_build_object(y.feed, coalesce((v_seen->>y.feed)::integer, 0) + 1);
      if k.n = 2 then v_nulls := v_nulls + 1; end if;
    end loop;
    v_keys := v_keys || x.stable_key; v_after := v_after || jsonb_build_object(x.stable_key, jsonb_build_object('w', w, 'z', z, 'v2', public.website_v2_course(x.stable_key), 'z2', public.zoho_v2_course(x.stable_key), 'z2s', public.zoho_v2_courses(array[x.stable_key])));
    v_say := v_say || format('%s: sent as held', k.name);
  end loop;
  if cardinality(v_keys) < 3 then raise exception 's2330 setup: only % kinds', cardinality(v_keys); end if;
  -- (C) every answer was really read, for a course with all four skills and for one with two and two nulls
  if (select count(*) from jsonb_each_text(v_seen) q where q.value::integer = cardinality(v_keys)) <> 5 or v_nulls < 5 then raise exception '(C) answers read: %, with nulls: %', v_seen, v_nulls; end if;
  v_say := v_say || format('answers read: %s', v_seen);
  -- (B) the function as it was, for the comparison
  v_new := pg_get_functiondef('security.course_v3_fields_v1(jsonb,uuid)'::regprocedure);
  v_old := regexp_replace(v_new, E',\\n\\s+-- s2330[^\\n]*\\n\\s+''subtest_scores'', case when.*? z\\) end\\)', ')');
  v_old := replace(v_old, ', ''subtest_scores'', null', '');
  if md5(v_old) <> 'fd283cc10dc65f8c304bab17ab1e36f4' then raise exception '(B) the earlier function was not rebuilt exactly: %', md5(v_old); end if;
  execute v_old;
  for i in 1 .. cardinality(v_keys) loop
    for x in select * from (values ('w', public.website_v3_course(v_keys[i])), ('z', public.zoho_v3_course(v_keys[i], null))) v(f, j) loop
      execute v_strip into v_a using v_after #> array[v_keys[i], x.f];
      if (v_a - 'generated_at' - 'as_of') is distinct from (x.j - 'generated_at' - 'as_of') then raise exception '(B) % of % changed elsewhere', x.f, v_keys[i]; end if;
    end loop;
    for x in select * from (values ('v2', public.website_v2_course(v_keys[i])), ('z2', public.zoho_v2_course(v_keys[i])), ('z2s', public.zoho_v2_courses(v_keys[i:i]))) v(f, j) loop
      if x.j is null or x.j ? 'error' then raise exception '(B) % of %: no answer', x.f, v_keys[i]; end if;
      if (x.j - 'generated_at' - 'as_of') is distinct from ((v_after #> array[v_keys[i], x.f]) - 'generated_at' - 'as_of') then raise exception '(B) % of % changed', x.f, v_keys[i]; end if;
      if x.j::text like '%subtest_scores%' or (v_after #> array[v_keys[i], x.f])::text like '%subtest_scores%' then raise exception '(B) % of % carries the new field', x.f, v_keys[i]; end if;
    end loop;
  end loop;
  execute v_new;
  raise exception 'CF-DBTEST-PASSED s2330: %; % courses: nothing else changed on either v3 feed; Website v2 and Zoho v2 (one course and several) the same; % s', array_to_string(v_say, '; '), cardinality(v_keys), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
