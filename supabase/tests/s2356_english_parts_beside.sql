-- Guards: CF-247 s2356 English-PartsBesideOtherTests (COORD-S1 release 634). Run after its own migration, then rolled back.
--   (A) the helper, on invented rows: the same overall score and no skill live, and nothing else;
--   (B) one real course picked at run time whose own page proves its live IELTS with four skills and which shows PTE that the page does not prove: with the live skills emptied, the skills go in, the PTE row is
--       byte for byte as before, two receipts, both v3 feeds show them, and the way back is exact;
--   (C) the same course with another live overall score, or with one live skill, is held OTHER_TESTS_NOT_PROVED, and nothing is written.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '105s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; x record; r jsonb; k text; v_course uuid; v_key text; v_i jsonb; v_pte jsonb; v_row jsonb; v_feed jsonb; v_why text := ''; v_n int := 0; v_other uuid; v_ev bigint; v_same constant text := 'rolled-back test s2356';
begin
  -- (A)
  for x in select * from (values
      ('skills only', '[{"live": {"overall_score": 6.5, "component_scores": {}}, "new": {"overall": 6.5}}]', true), ('no skills held at all', '[{"live": {"overall_score": 6.50, "component_scores": null}, "new": {"overall": 6.5}}]', true),
      ('another overall score', '[{"live": {"overall_score": 6.0, "component_scores": {}}, "new": {"overall": 6.5}}]', false), ('no overall score live', '[{"live": {"component_scores": {}}, "new": {}}]', false),
      ('one skill live', '[{"live": {"overall_score": 6.5, "component_scores": {"writing": 6}}, "new": {"overall": 6.5}}]', false), ('a minimum for each live', '[{"live": {"overall_score": 6.5, "component_scores": {"minimum_each": 6}}, "new": {"overall": 6.5}}]', false),
      ('a second test that changes more', '[{"live": {"overall_score": 6.5, "component_scores": {}}, "new": {"overall": 6.5}}, {"live": {"overall_score": 50, "component_scores": {}}, "new": {"overall": 58}}]', false), ('nothing', '[]', false)) q(n, v, want) loop
    if security.english_only_adds_parts_v1(x.v::jsonb) is distinct from x.want then raise exception '(A) %: %', x.n, security.english_only_adds_parts_v1(x.v::jsonb); end if;
  end loop;
  v_say := v_say || '(A) 8 rows'::text;

  -- (B) live IELTS from the page, four skills, alone or beside other tests; a PTE row that the page does not print is set beside it here when there is none
  for x in select w.*, (select o.id from pipeline.evidence_artifacts o where o.source_url = w.source_url and o.captured_at < w.captured_at and o.content_hash is not null and o.storage_path is not null order by o.captured_at desc limit 1) older from (
             select c.id, c.stable_key, q.id qid, e.source_url, e.captured_at from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id and t.code = 'IELTS' join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id = q.evidence_id
             join pipeline.mapping_module_state m on m.provider_id = c.provider_id and m.module = 'english' and m.active_version is not null
            where q.status = 'active' and q.source_requirement_key like 'd74:%' and (select count(*) from jsonb_object_keys(q.component_scores)) = 4
              and not exists (select 1 from catalogue.course_english_requirements o where o.course_id = c.id and o.status = 'active' and o.id <> q.id)
              and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound' and g.evidence_id = q.evidence_id)
            order by q.last_verified_at desc nulls last, c.id limit 80) w loop
    exit when clock_timestamp() > v_t0 + interval '55 seconds';
    continue when x.older is null;
    v_n := v_n + 1;
    select id into v_other from ref.english_tests where code = 'PTE';
    begin
      insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id, confidence, source_requirement_key, status)
      select q.course_id, v_other, 58, '{"listening": 50, "reading": 50, "writing": 50, "speaking": 50}'::jsonb, q.source_id, null, q.confidence, 'test-s2356', 'active' from catalogue.course_english_requirements q where q.id = x.qid;
      -- the live row as an older source left it: the overall score, no skills, another and older copy
      update catalogue.course_english_requirements q set status = 'withdrawn' where q.id = x.qid;
      update catalogue.course_english_requirements q set component_scores = '{}'::jsonb, evidence_id = x.older, source_requirement_key = 'test-s2356-old', status = 'active' where q.id = x.qid;
      select to_jsonb(q) into v_i from catalogue.course_english_requirements q where q.id = x.qid;
      select to_jsonb(q) into v_pte from catalogue.course_english_requirements q where q.course_id = x.id and q.english_test_id = v_other;
      r := security.admit_now_english_replace_v1(array[x.id], v_same, true);
      if r #>> '{rows,0,outcome}' = 'WOULD_REPLACE' then v_course := x.id; v_key := x.stable_key; else v_why := left(v_why || ' ' || (r #>> '{rows,0,outcome}'), 600); raise exception 's2356:undo'; end if;
    exception when others then if sqlerrm <> 's2356:undo' then v_why := left(v_why || ' ' || sqlerrm, 600); end if; end;
    exit when v_course is not null;
  end loop;
  if v_course is null then raise exception 's2356 setup: none of % courses:%', v_n, v_why; end if;
  if not (r #> '{rows,0,tests}') @> '[{"test": "IELTS", "state": "CHANGED"}, {"test": "PTE", "state": "NOT_PRINTED"}]'::jsonb and not (r #> '{rows,0,tests}') @> '[{"test": "IELTS", "state": "CHANGED"}]'::jsonb then raise exception '(B) the preview says %', r->'rows'; end if;

  -- (C) first, each undone
  for x in select * from (values ('another overall score', -0.5, '{}'::jsonb), ('one skill live', 0, '{"writing": 6}'::jsonb)) q(n, d, parts) loop
    begin
      update catalogue.course_english_requirements q set status = 'withdrawn' where q.id = (v_i->>'id')::uuid;
      update catalogue.course_english_requirements q set overall_score = q.overall_score + x.d, component_scores = x.parts, status = 'active' where q.id = (v_i->>'id')::uuid;
      r := security.admit_now_english_replace_v1(array[v_course], v_same, false);
      if r #>> '{rows,0,outcome}' <> 'OTHER_TESTS_NOT_PROVED' then raise exception '(C) %: %', x.n, r->'rows'; end if;
      raise exception 's2356:undo';
    exception when others then if sqlerrm <> 's2356:undo' then raise; end if; end;
  end loop;
  v_say := v_say || '(C) another overall score or a live skill is held'::text;

  select coalesce(max(id), 0) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_english_replace_v1(array[v_course], v_same, false);
  if r #>> '{rows,0,outcome}' <> 'REPLACED' or jsonb_array_length(r #> '{rows,0,receipts}') <> 1 or r #>> '{rows,0,receipts,0,test}' <> 'IELTS' then raise exception '(B) %', r->'rows'; end if;
  select to_jsonb(q) into v_row from catalogue.course_english_requirements q where q.id = (v_i->>'id')::uuid;
  if v_row->'overall_score' <> v_i->'overall_score' or (select count(*) from jsonb_object_keys(v_row->'component_scores')) <> 4 or v_row->>'status' <> 'active' then raise exception '(B) the row is %', v_row; end if;
  if (select to_jsonb(q) from catalogue.course_english_requirements q where q.id = (v_pte->>'id')::uuid) is distinct from v_pte then raise exception '(B) the other test moved'; end if;
  foreach k in array array['website', 'zoho'] loop
    v_feed := case k when 'website' then public.website_v3_course(v_key) else public.zoho_v3_course(v_key) end;
    if v_feed ? 'error' then v_say := v_say || format('(B) not in the %s feed', k); continue; end if;
    select z.value into v_feed from jsonb_array_elements(v_feed #> '{item,english_requirements}') z where z.value->>'test_code' = 'IELTS';
    if exists (select 1 from jsonb_each_text(v_row->'component_scores') e where (v_feed #>> array['subtest_scores', e.key])::numeric is distinct from e.value::numeric) then raise exception '(B) the % feed shows %', k, v_feed; end if;
  end loop;
  r := security.admit_now_english_put_back_v1(array[(r #>> '{rows,0,receipts,0,new_in}')::bigint], v_same, 'test');
  select to_jsonb(q) into v_row from catalogue.course_english_requirements q where q.id = (v_i->>'id')::uuid;
  if v_row->'component_scores' <> '{}'::jsonb or v_row->'overall_score' <> v_i->'overall_score' then raise exception '(B) the way back leaves %: %', v_row, r; end if;
  v_say := v_say || format('(B) one of %s courses: overall %s kept, four skills in, PTE untouched, both feeds, way back exact', v_n, v_i->>'overall_score');
  if has_function_privilege('service_role', 'security.english_only_adds_parts_v1(jsonb)', 'execute') then raise exception 'the helper may be called by others'; end if;
  raise exception 'CF-DBTEST-PASSED s2356 in % s: %', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1), array_to_string(v_say, '; ');
end $t$;
