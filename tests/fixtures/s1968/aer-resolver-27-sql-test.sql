-- CF-247 s1968 Engine-AER53: Programme Control's 27 resolver scenarios (#3210, PC-AER-RESOLVER-TESTS.csv) against the real resolver
-- (security.entry_resolve_v3). One existing course is borrowed; its course rows and its provider's university rows are replaced inside the
-- transaction with the scenario's synthetic rows (structure only: the qualification and requirement words are the CSV's own labels).
-- Triggers are off (replica role) so only the resolver acts. Rolled back; every row must say ok = true.
begin;
set local session_replication_role = replica;
create temp table s1968_case(n int, label text, cc text, matrix jsonb, course jsonb, want text) on commit drop;
insert into s1968_case values
 ( 1, 'No evidence', 'IN', '[]', '[]', 'No rows'),
 ( 2, 'Prerequisite alone', 'IN', '[]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'Maths required'),
 ( 3, 'Prerequisite alone', 'NP', '[]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'Maths required'),
 ( 4, 'Minimum and prerequisite', 'IN', '[{"q":"CBSE 60 percent","cc":"IN"}]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'CBSE 60 percent + Maths required'),
 ( 5, 'Minimum and prerequisite', 'NP', '[{"q":"NEB 2.6 GPA4","cc":"NP"}]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'Maths required + NEB 2.6 GPA4'),
 ( 6, 'Unrelated country', 'GB', '[{"q":"CBSE 60 percent","cc":"IN"}]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'Maths required'),
 ( 7, 'After matrix withdrawal', 'IN', '[{"q":"CBSE 60 percent","cc":"IN","status":"inactive"}]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'Maths required'),
 ( 8, 'Minimum only', 'IN', '[{"q":"CBSE 60 percent","cc":"IN"}]', '[]', 'CBSE 60 percent'),
 ( 9, 'Minimum only', 'NP', '[{"q":"NEB 2.6 GPA4","cc":"NP"}]', '[]', 'NEB 2.6 GPA4'),
 (10, 'No country match', 'GB', '[{"q":"CBSE 60 percent","cc":"IN"}]', '[]', 'No rows'),
 (11, 'Domestic matrix excluded', 'IN', '[{"q":"CBSE 60 percent","cc":"IN","audience":"domestic"}]', '[]', 'No rows'),
 (12, 'Domestic matrix excluded', 'NP', '[{"q":"NEB 2.6 GPA4","cc":"NP","audience":"domestic"}]', '[]', 'No rows'),
 (13, 'Explicit override', 'IN', '[{"q":"CBSE 60 percent","cc":"IN"}]', '[{"kind":"override","text":"Explicit override"},{"kind":"subject_prerequisite","text":"Maths required"}]', 'Explicit override'),
 (14, 'Override isolated', 'NP', '[{"q":"NEB 2.6 GPA4","cc":"NP"}]', '[{"kind":"override","text":"Explicit override","cc":"IN"}]', 'NEB 2.6 GPA4'),
 (15, 'Unmatched level', 'NP', '[{"q":"NEB 2.6 GPA4","cc":"NP","level":"other"}]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'Maths required'),
 (16, 'Proposed matrix ignored', 'IN', '[{"q":"CBSE 60 percent","cc":"IN","status":"proposed"}]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'Maths required'),
 (17, 'Domestic course excluded', 'IN', '[]', '[{"kind":"subject_prerequisite","text":"Maths required","audience":"domestic"}]', 'No rows'),
 (18, 'Withdrawn course excluded', 'IN', '[]', '[{"kind":"subject_prerequisite","text":"Maths required","status":"inactive"}]', 'No rows'),
 (19, 'No prerequisite is not a requirement', 'IN', '[]', '[{"kind":"subject_prerequisite","text":"None"}]', 'No rows'),
 (20, 'Qualification alone', 'IN', '[]', '[{"kind":"prior_qualification","text":"Degree required"}]', 'Degree required'),
 (21, 'Minimum and prior qualification', 'IN', '[{"q":"CBSE 60 percent","cc":"IN"}]', '[{"kind":"prior_qualification","text":"Degree required"}]', 'CBSE 60 percent + Degree required'),
 (22, 'Threshold alone', 'IN', '[]', '[{"kind":"minimum_grade","text":"Course threshold","score":70}]', 'Course threshold'),
 (23, 'Course threshold retained', 'IN', '[{"q":"CBSE 60 percent","cc":"IN"}]', '[{"kind":"minimum_grade","text":"Course threshold","score":70}]', 'CBSE 60 percent + Course threshold'),
 (24, 'Country-specific prerequisite', 'NP', '[{"q":"NEB 2.6 GPA4","cc":"NP"}]', '[{"kind":"subject_prerequisite","text":"Maths required","cc":"NP"}]', 'Maths required + NEB 2.6 GPA4'),
 (25, 'Country-specific isolation', 'IN', '[{"q":"CBSE 60 percent","cc":"IN"}]', '[{"kind":"subject_prerequisite","text":"Maths required","cc":"NP"}]', 'CBSE 60 percent'),
 (26, 'Course matrix plus prerequisite', 'IN', '[{"q":"CBSE 60 percent","cc":"IN","course":true}]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'CBSE 60 percent + Maths required'),
 (27, 'Band plus prerequisite', 'NP', '[{"q":"NEB 2.6 GPA4","cc":"NP","band":"B1"}]', '[{"kind":"subject_prerequisite","text":"Maths required"},{"kind":"other","text":"Band carrier","band":"B1"}]', 'Maths required + NEB 2.6 GPA4'),
 -- QA #3262 (S3-Release-QA 13:19): a domestic course row never hides the international provider minimum below it
 (28, 'Domestic course row, international minimum', 'IN', '[{"q":"CBSE 60 percent","cc":"IN","course":true,"audience":"domestic"},{"q":"CBSE 70 percent","cc":"IN"}]', '[{"kind":"subject_prerequisite","text":"Maths required"}]', 'CBSE 70 percent + Maths required'),
 (29, 'Mixed audience course rows', 'IN', '[{"q":"CBSE 60 percent","cc":"IN","course":true,"audience":"domestic"},{"q":"CBSE 65 percent","cc":"IN","course":true}]', '[]', 'CBSE 65 percent');
create temp table s1968_out(n int, label text, cc text, got text, want text, rule text, ok boolean, web text, web_ok boolean) on commit drop;
do $t$
declare c record; r record; x jsonb; res jsonb; got text; v_other uuid; v_ev uuid := gen_random_uuid(); w jsonb; web text;
begin
  -- a Bachelor course the Website serves (QA #3262: the Website v3 answer is checked on every case too)
  select co.id, co.provider_id, co.study_level_id, d.course_stable_key into c from catalogue.courses co join ref.study_levels l on l.id = co.study_level_id
    join search.course_documents d on d.course_id = co.id and d.course_stable_key is not null
   where security.entry_label_levels_v1('Bachelor') @> array[co.study_level_id] and public.website_v2_course(d.course_stable_key, 'IN') ? 'item' order by co.id limit 1;
  select id into v_other from ref.study_levels where id <> c.study_level_id and not (security.entry_label_levels_v1('Bachelor') @> array[id]) order by id limit 1;
  for r in select * from s1968_case order by n loop
    delete from catalogue.provider_entry_matrix where provider_id = c.provider_id;
    delete from catalogue.course_entry_requirements where course_id = c.id;
    for x in select * from jsonb_array_elements(r.matrix) loop
      insert into catalogue.provider_entry_matrix(provider_id, course_id, matrix_kind, benchmark_band, level_label, study_level_id, country_id, country_code,
             qualification_name, min_grade, grade_scale, audience, quote, source_url, status, as_at)
      values (c.provider_id, case when (x->>'course')::boolean then c.id end,
              case when x ? 'band' then 'band_ladder' else 'provider_minimum' end, x->>'band',
              case when x->>'level' = 'other' then 'Unmatched' else 'Bachelor' end, case when x->>'level' = 'other' then v_other else c.study_level_id end,
              (select id from ref.countries where iso_alpha2 = x->>'cc'), x->>'cc', x->>'q', x->>'q', 'none',
              coalesce(x->>'audience', 'international'), x->>'q', 'https://example.test/entry', coalesce(x->>'status', 'active'), current_date);
    end loop;
    for x in select * from jsonb_array_elements(r.course) loop
      insert into catalogue.course_entry_requirements(course_id, kind, audience, country_id, description, min_entry_score, min_entry_score_basis, benchmark_band,
             quote, source_url, evidence_id, status, as_at)
      values (c.id, x->>'kind', coalesce(x->>'audience', 'international'), (select id from ref.countries where iso_alpha2 = x->>'cc'), x->>'text',
              (x->>'score')::numeric, case when x ? 'score' then 'selection rank' end, x->>'band', x->>'text', 'https://example.test/course', v_ev,
              coalesce(x->>'status', 'active'), current_date);
    end loop;
    res := security.entry_resolve_v3(c.id, r.cc);
    select coalesce(string_agg(t, ' + ' order by t), 'No rows') into got
      from (select coalesce(z->>'qualification', z->>'text') t from jsonb_array_elements(coalesce(res->'rows', '[]'::jsonb)) z) s;
    w := public.website_v3_course(c.course_stable_key, r.cc) #> '{item,entry,resolution}';
    select coalesce(string_agg(t, ' + ' order by t), 'No rows') into web
      from (select coalesce(z->>'qualification', z->>'text') t from jsonb_array_elements(coalesce(w->'rows', '[]'::jsonb)) z) s;
    insert into s1968_out values (r.n, r.label, r.cc, got, r.want, res->>'rule', got = r.want, web, web = r.want);
  end loop;
end $t$;
select n, label, cc, got, want, rule, ok, web, web_ok from s1968_out order by n;
select count(*) filter (where ok) passed, count(*) filter (where web_ok) website_passed, count(*) total from s1968_out;
rollback;
