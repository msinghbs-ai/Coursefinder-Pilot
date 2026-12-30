-- Guards: CF-247 s2326 Cycle-UpdateAllFields steps 4 and 5 (UPDATE-CYCLE-V743.md section 7). Run after s2321, s2325 and its own migration, then rolled back.
-- Universities, courses and awards are picked at run time. Older values are made inside the test from the live ones. The container is not called: a unit whose reading needs it is not run here; its
-- comparison is proved on a real reading cycle that ended.
--   (D) English at one university: a changed score CHANGED with two receipts (line 5), and a course without a score through the first-fill writer, with its reason.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; x record; f text; v_p uuid; v_ids uuid[]; v_c uuid; v_row uuid; v_copy uuid; v_doc uuid; v_run uuid; v_ev bigint; v_was jsonb; v_def text; v_none uuid; v_open uuid; v_closed uuid; u pipeline.admit_now_units; v_due jsonb; v_id bigint; v_b jsonb;
begin
  update pipeline.platform_toolset_settings set value = '1' where toolset_key = 'pipeline' and key = 'cycle.update_on';
  update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back

  -- (D)
  -- the course with the most live tests first: each look at one takes seconds
  for x in select c.provider_id, c.id, q.id row_id from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' join pipeline.evidence_artifacts b on b.id = g.evidence_id
      join catalogue.course_english_requirements q on q.course_id = c.id and q.status = 'active' and q.source_requirement_key like 'd74:%' join ref.english_tests t on t.id = q.english_test_id and t.code = 'IELTS' join pipeline.evidence_artifacts o on o.id = q.evidence_id
      join pipeline.mapping_module_state m on m.provider_id = c.provider_id and m.module = 'english' and m.active_version is not null
     where c.lifecycle_status = 'active' and o.content_hash <> b.content_hash and o.captured_at < b.captured_at
     order by (select count(*) from catalogue.course_english_requirements z where z.course_id = c.id and z.status = 'active') desc, c.id limit 4 loop
    exit when security.admit_now_english_replace_v1(array[x.id], 'rolled-back test s2326') #>> '{rows,0,outcome}' = 'UNCHANGED';
    x := null;
  end loop;
  if x.id is null then raise exception 's2326 setup: no English course'; end if;
  select c.id into v_none from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' where c.provider_id = x.provider_id and c.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = c.id and q.status = 'active') order by c.id limit 1;
  update catalogue.course_english_requirements q set overall_score = q.overall_score - 0.5, component_scores = (select jsonb_object_agg(b.key, to_jsonb(b.value::numeric - 0.5)) from jsonb_each_text(q.component_scores) b) where q.id = x.row_id;
  r := security.cycle_update_start_v1(x.provider_id, jsonb_build_array(jsonb_build_object('course', x.id, 'fields', '["english"]'::jsonb)) || case when v_none is not null then jsonb_build_array(jsonb_build_object('course', v_none, 'fields', '["english"]'::jsonb)) else '[]'::jsonb end, null, 'rolled-back test s2326');
  v_run := (r->>'run')::uuid;
  for v_id in 0 .. jsonb_array_length(r->'units') - 1 loop
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = cardinality(course_ids) where id = (r #>> array['units', v_id::text, 'unit'])::uuid;
    for i in 1 .. 4 loop perform security.admit_now_chunk_v1((r #>> array['units', v_id::text, 'unit'])::uuid, 50); exit when (select state from pipeline.admit_now_units where id = (r #>> array['units', v_id::text, 'unit'])::uuid) <> 'running'; end loop;
  end loop;
  if not exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity_id = x.id and o.outcome = 'CHANGED' and jsonb_array_length(o.receipts) = 2) or exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and (o.outcome is null or o.outcome = 'HELD' and o.why is null)) then
    raise exception '(D) the outcomes: %', (select jsonb_agg(jsonb_build_array(o.outcome, o.why, o.receipts)) from pipeline.cycle_outcomes o where o.run_id = v_run); end if;
  v_say := v_say || format('English: 1 CHANGED with 2 receipts; a course without a score: %s', coalesce((select o.outcome || ' ' || o.why from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity_id = v_none), 'none at this university'));

  raise exception 'CF-DBTEST-PASSED s2326 English: %; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
