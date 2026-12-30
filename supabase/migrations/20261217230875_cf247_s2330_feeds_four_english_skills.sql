-- CF-247 s2330 Feeds-FourEnglishSkills (approved by name by COORD-S1, release 546, 30 Dec 2026 23:03 AEDT, delegated, additive on v3; author lane S1-Build-3; S1-Build numbers, merges and deploys).
--   Both v3 feeds give an English test's overall score and its lowest band. The score asked for each skill is held, but not sent, so a course that asks 7 in speaking and 6 elsewhere reads as "6".
--   Each entry of english_requirements on Website v3 and Zoho v3 (course, courses, search) gains one field beside today's:
--     subtest_scores: {"listening": n, "reading": n, "speaking": n, "writing": n}, each as held, null for a skill whose score is not held; null when none of the four is held.
--   Nothing is worked out: a printed "no band below" with no skill named stays in min_band_score only. No field is renamed or removed.
-- Consumer API: v3 only (pipeline.api_versions: Website v3 and Zoho v3 are open to additions). v1 and v2 are not touched (G3). Database only. No job, setting, rule row, drop or deletion. Spend: none.
-- Replaces: security.course_v3_fields_v1 (md5 fd283cc1), by two exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2330-feeds-four-english-skills-contract.spec.mjs; rolled-back database test supabase/tests/s2330_feeds_four_english_skills.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.course_v3_fields_v1(jsonb,uuid)'::regprocedure)) is distinct from 'fd283cc10dc65f8c304bab17ab1e36f4' then raise exception 's2330 pre-flight: security.course_v3_fields_v1 is not the live definition this change reads'; end if;
  if (select count(*) from pipeline.api_versions a where a.api_version = 'v3' and a.platform in ('website', 'zoho') and not a.frozen) <> 2 then raise exception 's2330 pre-flight: a v3 feed is frozen; adding a field needs the Platform Admin'; end if;
end $pre$;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    ($a$        select jsonb_build_object('score_grade', r.score_grade, 'subtest_grades', r.subtest_grades)$a$,
     $b$        select jsonb_build_object('score_grade', r.score_grade, 'subtest_grades', r.subtest_grades,
                 -- s2330: the score held for each of the four skills, null where a skill's is not held; null when none is
                 'subtest_scores', case when jsonb_typeof(r.component_scores) = 'object' then (select case when count(z.v) > 0 then jsonb_object_agg(z.k, z.v) end
                   from (select k, case when jsonb_typeof(r.component_scores->k) = 'number' then r.component_scores->k end v from unnest(string_to_array('listening reading speaking writing', ' ')) k) z) end)$b$),
    ($a$jsonb_build_object('score_grade', null, 'subtest_grades', null))$a$, $b$jsonb_build_object('score_grade', null, 'subtest_grades', null, 'subtest_scores', null))$b$)) v(a, b) loop
    d := pg_get_functiondef('security.course_v3_fields_v1(jsonb,uuid)'::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2330: a place in course_v3_fields_v1 is not found exactly once: %', left(r.a, 60); end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

do $post$
declare v jsonb;
begin
  -- one course with all four scores held: both feeds send them as held
  select jsonb_build_object('held', q.component_scores, 'sent', (select e.value->'subtest_scores' from jsonb_array_elements(public.website_v3_course(c.stable_key) #> '{item,english_requirements}') e where e.value->>'test_code' = t.code),
                            'zoho', (select e.value->'subtest_scores' from jsonb_array_elements(public.zoho_v3_course(c.stable_key, null) #> '{item,english_requirements}') e where e.value->>'test_code' = t.code)) into v
    from catalogue.course_english_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active' join ref.english_tests t on t.id = q.english_test_id
   where q.status = 'active' and q.component_scores ?& string_to_array('listening reading speaking writing', ' ') and public.website_v3_course(c.stable_key) #> '{item,english_requirements,0}' is not null order by q.id limit 1;
  if v is null or v->'sent' is distinct from v->'held' or v->'zoho' is distinct from v->'held' then raise exception 's2330 read-back: %', v; end if;
end $post$;
