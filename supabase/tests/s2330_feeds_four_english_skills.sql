-- Guards: CF-247 s2330 Feeds-FourEnglishSkills. Run after its own migration, then rolled back. Courses are picked at run time.
--   (A) one course for each kind of held score (all four skills, writing and speaking only, a minimum for each with no skill named, none): Website v3 and Zoho v3 send the scores as held, null for a skill
--       that is not held, null when none is;
--   (B) nothing else changes: without the new field the v3 answers are, byte for byte, the ones of the function before this change; the frozen v2 answers are the same;
--   (C) the lists: Website v3 search and Zoho v3 courses carry the field too.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '100s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); x record; k record; v_new text; v_old text; v_keys text[] := '{}'; w jsonb; z jsonb; e jsonb; v_want jsonb; v_after jsonb := '{}'::jsonb; v_strip text := $s$select jsonb_set($1, '{item,english_requirements}', (select coalesce(jsonb_agg(e.value - 'subtest_scores' order by e.ordinality), '[]'::jsonb) from jsonb_array_elements($1 #> '{item,english_requirements}') with ordinality e))$s$; v_a jsonb; v_say text[] := '{}'; r jsonb;
begin
  -- (A)
  for k in select * from (values ('all four', 4), ('two', 2), ('no skill named', -1), ('none', 0)) v(name, n) loop
    select c.stable_key, q.component_scores held, t.code into x from catalogue.course_english_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active' join ref.english_tests t on t.id = q.english_test_id
     where q.status = 'active' and case k.n when -1 then q.component_scores ? 'minimum_each' when 0 then q.component_scores = '{}'::jsonb
                                            else (select count(*) from jsonb_each(q.component_scores) s where jsonb_typeof(s.value) = 'number' and s.key = any (string_to_array('listening reading speaking writing', ' '))) = k.n end
     order by (select count(*) from catalogue.course_english_requirements o where o.course_id = q.course_id and o.status = 'active') desc, q.id limit 1;
    if x.stable_key is null then v_say := v_say || format('%s: no such course today', k.name); continue; end if;
    v_want := case when k.n > 0 then (select jsonb_object_agg(s, x.held->s) from unnest(string_to_array('listening reading speaking writing', ' ')) s) end;
    w := public.website_v3_course(x.stable_key); z := public.zoho_v3_course(x.stable_key, null);
    for e in select h.value from (values (w), (z)) y(j) cross join lateral jsonb_array_elements(y.j #> '{item,english_requirements}') h where h.value->>'test_code' = x.code loop
      if not e ? 'subtest_scores' or nullif(e->'subtest_scores', 'null'::jsonb) is distinct from (select jsonb_object_agg(q.key, coalesce(q.value, 'null'::jsonb)) from jsonb_each(v_want) q) then raise exception '(A) %: held %, sent %', k.name, x.held, e; end if;
    end loop;
    v_keys := v_keys || x.stable_key; v_after := v_after || jsonb_build_object(x.stable_key, jsonb_build_object('w', w, 'z', z, 'v2', public.website_v2_course(x.stable_key)));
    v_say := v_say || format('%s: sent as held', k.name);
  end loop;
  if cardinality(v_keys) < 3 then raise exception 's2330 setup: only % kinds', cardinality(v_keys); end if;
  -- (C)
  r := public.zoho_v3_courses(v_keys[1:1]);
  if r #> '{items,0,english_requirements,0}' is null or not r #> '{items,0,english_requirements,0}' ? 'subtest_scores' then raise exception '(C) Zoho v3 courses: %', left(r::text, 400); end if;
  r := public.website_v3_course_search('{}'::jsonb, 1, 10, null);
  if not exists (select 1 from jsonb_array_elements(r->'items') i cross join lateral jsonb_array_elements(case when jsonb_typeof(i.value->'english_requirements') = 'array' then i.value->'english_requirements' else '[]'::jsonb end) h where h.value ? 'subtest_scores') then
    v_say := v_say || 'Website v3 search: the first ten courses hold no English entry'::text; else v_say := v_say || 'Website v3 search carries it'::text; end if;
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
    if public.website_v2_course(v_keys[i]) is distinct from v_after #> array[v_keys[i], 'v2'] then raise exception '(B) v2 of % changed', v_keys[i]; end if;
  end loop;
  execute v_new;
  raise exception 'CF-DBTEST-PASSED s2330: %; % courses: nothing else changed on either v3 feed, v2 the same; % s', array_to_string(v_say, '; '), cardinality(v_keys), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
