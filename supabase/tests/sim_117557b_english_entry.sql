-- Simulation of UPDATE-CYCLE-V743.md section 7 on course 117557B after a merge (COORD-S1 release 542), lines 5, 7 and 8: English and entry wording. Live functions and settings; everything is rolled back.
-- Ends with CF-DBTEST-PASSED. Not part of a pull request.
set local statement_timeout = '110s';
do $t$
declare
  c record; q0 jsonb; e0 jsonb; r jsonb; v jsonb; z jsonb; ev bigint; v_doc uuid; v_out text := ''; v_ielts uuid := (select id from ref.english_tests where code = 'IELTS'); v_want text; t0 timestamptz := clock_timestamp(); v_def text; v_was jsonb;
begin
  select k.id, k.stable_key into strict c from catalogue.courses k join catalogue.course_identifiers i on i.course_id = k.id where i.identifier = '117557B' and k.lifecycle_status = 'active' limit 1;
  select to_jsonb(q) into q0 from catalogue.course_english_requirements q where q.course_id = c.id and q.status = 'active' and q.english_test_id = v_ielts;
  select to_jsonb(q) into e0 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active' and q.provenance->>'contract' = 's2226';
  select max(id) into ev from pipeline.admin_control_events;
  -- 7: today's page is the page of the live values
  r := security.admit_now_english_replace_v1(array[c.id], 'simulation 117557B, rolled back', false); v_out := '7 English unchanged: ' || (r#>>'{rows,0,outcome}');
  r := security.admit_now_entry_replace_v1(array[c.id], 'simulation 117557B, rolled back', false); v_out := v_out || ', entry unchanged: ' || (r#>>'{rows,0,outcome}');
  v_out := v_out || ', receipts ' || (select count(*) from pipeline.admin_control_events e where e.id > ev and e.detail->>'course_id' = c.id::text);
  -- 5: the live values become those of a copy 30 days older, half a band lower and with another wording: today's page is then the changed one
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('c', 64), 'captured_at', a.captured_at - interval '30 days', 'evidence_group_key', null, 'capture_version', null))).*
    from pipeline.evidence_artifacts a where a.id = (q0->>'evidence_id')::uuid returning id into v_doc;
  update catalogue.course_english_requirements q set evidence_id = v_doc, overall_score = q.overall_score - 0.5, component_scores = (select jsonb_object_agg(b.key, to_jsonb(b.value::numeric - 0.5)) from jsonb_each_text(q.component_scores) b) where q.id = (q0->>'id')::uuid;
  update catalogue.course_entry_requirements q set evidence_id = v_doc, description = 'An older wording of the clause, before the page changed.', quote = 'An older wording of the clause, before the page changed.' where q.id = (e0->>'id')::uuid;
  -- 8: a feed that shows something else
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_english_requirements q where q.course_id = c.id;
  v_def := pg_get_functiondef('public.website_v3_course(text)'::regprocedure);
  execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ begin return '{"item":{"english_requirements":[{"test_code":"IELTS","min_overall_score":1,"min_band_score":1}],"entry":{"requirements_note":"something else"}}}'::jsonb; end $function$$z$);
  r := security.admit_now_english_replace_v1(array[c.id], 'simulation 117557B, rolled back', false); v_out := v_out || ' | 8 English failed: ' || (r#>>'{rows,0,outcome}');
  r := security.admit_now_entry_replace_v1(array[c.id], 'simulation 117557B, rolled back', false); v_out := v_out || ', entry failed: ' || (r#>>'{rows,0,outcome}');
  execute v_def;
  v_out := v_out || ', old score ' || case when (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = c.id) is not distinct from v_was then 'stays' else 'CHANGED' end;
  -- 5
  select max(id) into ev from pipeline.admin_control_events;
  r := security.admit_now_english_replace_v1(array[c.id], 'simulation 117557B, rolled back', false); v_out := v_out || ' | 5 English: ' || (r#>>'{rows,0,outcome}');
  r := security.admit_now_entry_replace_v1(array[c.id], 'simulation 117557B, rolled back', false); v_out := v_out || ', entry: ' || (r#>>'{rows,0,outcome}');
  v_out := v_out || ', receipts ' || (select count(*) from pipeline.admin_control_events e where e.id > ev and e.detail->>'course_id' = c.id::text);
  v := public.website_v3_course(c.stable_key)->'item'; z := public.zoho_v3_course(c.stable_key)->'item'; v_want := regexp_replace(btrim(e0->>'description'), '\s+', ' ', 'g');
  v_out := v_out || format(', website IELTS %s, zoho %s, live %s; wording on website %s, on zoho %s', (select x->>'min_overall_score' from jsonb_array_elements(v->'english_requirements') x where x->>'test_code' = 'IELTS'), (select x->>'min_overall_score' from jsonb_array_elements(z->'english_requirements') x where x->>'test_code' = 'IELTS'),
     (select q.overall_score from catalogue.course_english_requirements q where q.course_id = c.id and q.status = 'active' and q.english_test_id = v_ielts), regexp_replace(btrim(v#>>'{entry,requirements_note}'), '\s+', ' ', 'g') = v_want, regexp_replace(btrim(z#>>'{entry,requirements_note}'), '\s+', ' ', 'g') = v_want);
  if clock_timestamp() > timestamptz '2000-01-01' then raise exception 'SIM sim 117557B: % (% s)', v_out, round(extract(epoch from clock_timestamp() - t0)); end if;
  raise exception 'CF-DBTEST-PASSED sim 117557B: % (% s)', v_out, round(extract(epoch from clock_timestamp() - t0));
end $t$;
