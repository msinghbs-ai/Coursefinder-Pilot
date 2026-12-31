-- Guards: CF-247 s2354 English-OverallWithStatedParts (COORD-S1 release 634). Run after its own migration, then rolled back.
--   (A) invented statements, the same list the reader's twin answers in tests/uat/cf-247-s2354-english-stated-parts-contract.spec.mjs: what stands with some skills only, and what must be held; without the rule
--       every one of them answers as before;
--   (B) no university carries the new part today, and the rule set for one university moves its English fingerprint only;
--   (C) one real course picked at run time, whose own page states an overall score and one skill for a test besides IELTS and which shows another score today: with the rule the proofs give exactly the stated
--       ones, the replace route puts them in, both v3 feeds show them with the other skills empty, the write gate lets nothing else through, and the way back is exact;
--   (D) the write gate holds a row with one more skill, another score, or a copy of another course;
--   (F) the same form for IELTS on every bound page of the university, picked at run time, that prints it most: how many pages give exactly the skills the block named before, and that every quote is printed;
--   (E) no one but the owner may call the new functions.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '105s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; v_n int := 0; v_got text; c record; x record; r jsonb; s jsonb; s2 jsonb; k text; b jsonb; v_prov uuid; v_year int := security.d74_reporting_year_v1();
  v_course uuid; v_ev uuid; v_code text; v_row jsonb; v_back jsonb; v_key text; v_feed jsonb; v_seen int := 0; v_status text; v_try uuid[] := '{}'; v_why text := ''; v_other uuid;
  v_stop constant text := '(others?|remaining|bands?|components?|each|all)';
  v_base constant jsonb := '{"groups": [], "every": [], "conn": "(?:\\s*,\\s*and\\s+|\\s*,\\s*|\\s+and\\s+)", "end_rx": "\\m(AAA|BBB)\\M"}';
  v_cases constant jsonb := $cases$[
    {"n": "an overall score and one skill", "t": "IELTS Academic: overall 6.5, writing 6.0\nAAA: overall 79, writing 21", "want": "6.5/writing 6", "q": "IELTS Academic: overall 6.5, writing 6.0"},
    {"n": "an overall score and two skills with one score", "t": "IELTS overall 6.5 with 6.0 in writing and 6.0 in speaking", "want": "6.5/speaking 6 writing 6"},
    {"n": "a skill above the overall score is given as printed", "t": "IELTS overall 6.5, writing 7.0", "want": "6.5/writing 7"},
    {"n": "a value for every skill beside the named one gives all four", "t": "IELTS overall 7.0, writing 7.0, no band less than 6.5", "want": "four"},
    {"n": "a value for every skill that is held stays held", "t": "IELTS overall 7.0, writing 7.0, no band less than 6.5\nSpeaking is tested as well.", "want": null},
    {"n": "a skill named further on", "t": "IELTS overall 6.5, writing 6.0\nReading is asked for as well.", "want": null},
    {"n": "a skill named after the next test is another test's", "t": "IELTS overall 6.5, writing 6.0\nAAA reading 20", "want": "6.5/writing 6"},
    {"n": "a skill named without a score", "t": "IELTS overall 6.5, writing 6.0 and reading", "want": null},
    {"n": "a stop word", "t": "IELTS overall 6.5, writing 6.0, other parts to be agreed", "want": null},
    {"n": "a number nobody owns", "t": "IELTS overall 6.5, writing 6.0 or 58 elsewhere", "want": null},
    {"n": "a range", "t": "IELTS 6.0-6.5 overall, writing 6.0", "want": null},
    {"n": "two columns", "t": "IELTS overall 6.0 writing 6.0 overall 6.5 writing 6.0", "want": null},
    {"n": "the same statement twice", "t": "IELTS 7.0 overall with a writing score of 7.0; or AAA 94 with 27\nTests\nIELTS Academic: overall 7.0, writing 7.0\nBBB 65", "want": "7/writing 7"},
    {"n": "a bare repeat of the overall score", "t": "IELTS 6.5\nAAA 60\nIELTS overall 6.5, writing 6.0", "want": "6.5/writing 6"},
    {"n": "a bare other overall score", "t": "IELTS 7.0\nAAA 60\nIELTS overall 6.5, writing 6.0", "want": null},
    {"n": "two statements that differ in the skill", "t": "IELTS overall 6.5, writing 6.0\nAAA 60\nIELTS overall 6.5, writing 6.5", "want": null},
    {"n": "a later statement without an overall score", "t": "IELTS overall 6.5, writing 6.0\nAAA 60\nIELTS writing 7.0 for some", "want": null},
    {"n": "all four skills later on the page come first", "t": "IELTS overall 6.5, writing 6.0\nAAA 60\nIELTS overall 7.0, listening 7.0, reading 7.0, writing 7.0, speaking 7.0", "want": "four"},
    {"n": "a value for every band in the next sentence", "t": "IELTS overall 6.5, writing 6.0. No band below 5.5.", "want": null},
    {"n": "the other components in the next sentence", "t": "IELTS overall 6.5, writing 6.0. The other three components must be at least 5.5.", "want": null},
    {"n": "a score behind a semicolon", "t": "IELTS overall 6.5, writing 6.0; 5.5 minimum elsewhere", "want": null},
    {"n": "a value for every band on the next line", "t": "IELTS overall 6.5, writing 6.0\nNo band below 5.5.", "want": null},
    {"n": "the other components on the next line", "t": "IELTS overall 6.5, writing 6.0\nThe other three components must be at least 5.5.", "want": null},
    {"n": "a score alone two lines on", "t": "IELTS overall 6.5, writing 6.0\nSee below.\n5.5 minimum elsewhere", "want": null},
    {"n": "sub-scores in the statement", "t": "IELTS overall 6.5, writing 6.0 (with sub-scores of at least 5.5)", "want": null},
    {"n": "a word for the skills beside a whole number, far down, before any other test", "t": "IELTS overall 6.5, writing 6.0\nFiller text about the campus and its library and its gardens and the way to get there by train or by bus or on foot from the station in the town, with a map and a list of what to see on the way. Filler text about the campus and its library and its gardens and the way to get there by train or by bus or on foot from the station in the town, with a map and a list of what to see on the way.\nThe minimum in every section is 5", "want": null},
    {"n": "fees and dates on the next lines", "t": "IELTS overall 6.5, writing 6.0\nDomestic fees\n2027 first year: $27,870.00\nStarts 1 March 2027", "want": "6.5/writing 6"},
    {"n": "the same words behind the next test", "t": "IELTS overall 6.5, writing 6.0\nAAA overall 79. No band below 5.5.", "want": "6.5/writing 6"},
    {"n": "no skill at all", "t": "IELTS overall 6.5", "want": null}
  ]$cases$;
begin
  -- (A)
  for c in select e.value->>'n' n, e.value->>'t' t, e.value->>'want' want, e.value->>'q' q from jsonb_array_elements(v_cases) e loop
    s := security.ielts_named_block_v2(c.t, v_base); r := security.ielts_named_block_v2(c.t, v_base || jsonb_build_object('stated_stop', v_stop));
    v_got := case when r->>'complete' is distinct from 'true' then null when r->'stated_only' is null then 'four'
                  else trim_scale((r->>'overall')::numeric) || '/' || (select string_agg(f.key || ' ' || trim_scale(f.value::numeric), ' ' order by f.key) from jsonb_each_text(r) f where f.key in ('listening', 'reading', 'writing', 'speaking')) end;
    if v_got is distinct from c.want then raise exception '(A) %: % and not %', c.n, r, c.want; end if;
    if c.q is not null and r->>'quote' is distinct from c.q then raise exception '(A) %: the quote is "%"', c.n, r->>'quote'; end if;
    if r is not null and not security.gdam_printed_v1(c.t, r->>'quote') then raise exception '(A) %: the quote is not on the page', c.n; end if;
    if s ? 'stated_only' or (s->>'complete' = 'true') <> (c.want is not distinct from 'four') then raise exception '(A) %: without the rule the answer is %', c.n, s; end if;
    v_n := v_n + 1;
  end loop;
  v_say := v_say || format('(A) %s statements', v_n);

  -- (B)
  if exists (select 1 from pipeline.reader_rules q where q.field = 'english' and q.rule_key = 'stated_part_stop_words') then raise exception '(B) the rule has a value'; end if;

  -- (C) universities whose own words name another test; their courses that show an active score for it, newest reading first
  for x in
    select w.pid, w.course, w.ev, w.code, w.txt from (
      select c1.provider_id pid, c1.id course, g.evidence_id ev, t.code, z.txt, row_number() over (partition by c1.provider_id order by md5(c1.id::text)) n
        from (select distinct q.provider_id from pipeline.uni_adapter_mapping_versions q where q.state = 'active' and q.mapping::text ~ 'block_label_patterns_(pte|toefl_ibt)'
              union select distinct q.provider_id from pipeline.reader_rules q where q.state = 'active' and q.field = 'english' and q.rule_key in ('block_label_patterns_toefl_ibt', 'block_label_patterns_pte') and q.provider_id is not null) u
        join catalogue.courses c1 on c1.provider_id = u.provider_id and c1.lifecycle_status = 'active'
        join catalogue.course_english_requirements e on e.course_id = c1.id and e.status = 'active' join ref.english_tests t on t.id = e.english_test_id and t.code = 'TOEFL_IBT'
        cross join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = c1.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
        join pipeline.evidence_artifacts a on a.id = g.evidence_id
        cross join lateral (select rr.output->>'text' txt from pipeline.reader_job_results rr where rr.evidence_id = a.id and rr.evidence_sha256 = a.content_hash and rr.route = 'page_text_v1' and rr.status = 'ok' order by rr.recorded_at desc limit 1) z
       where z.txt ~ 'TOEFL' and z.txt ~* 'writing') w
     where w.n <= 40 order by w.n, md5(w.course::text)  -- fixed: a sample of each university
  loop
    exit when clock_timestamp() > v_t0 + interval '60 seconds';
    b := security.english_test_named_block_v2(x.txt, x.code, x.pid);
    continue when b is null or b->>'complete' = 'true' or b->>'overall' is null or (select count(*) from jsonb_object_keys(coalesce(b->'named', '{}'::jsonb))) not between 1 and 3;
    v_seen := v_seen + 1;
    if not exists (select 1 from pipeline.reader_rules q where q.provider_id = x.pid and q.rule_key = 'stated_part_stop_words') then
      s := security.d74_proof_snapshot_v1(x.pid, v_year);
      insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason) values ('provider', x.pid, 'english', 'stated_part_stop_words', '["others?", "remaining", "bands?", "each", "all"]', 'active', 'rolled-back test s2354');
      s2 := security.d74_proof_snapshot_v1(x.pid, v_year);
      if s2 #>> '{ielts_block,stated_stop}' is null or security.d74_proof_snapshot_v2(x.pid, v_year, s2->'year_context', null) is distinct from s2 then raise exception '(B) the snapshots do not carry the rule'; end if;
      for k in select f.key from jsonb_each_text(s->'field_shas') f loop
        if (s2->'field_shas'->>k is distinct from s->'field_shas'->>k) <> (k = 'english') then raise exception '(B) the fingerprint of % %', k, case when k = 'english' then 'did not move' else 'moved' end; end if;
      end loop;
    end if;
    r := security.english_test_named_block_v2(x.txt, x.code, x.pid);
    continue when r->'stated_only' is distinct from 'true'::jsonb;
    if (r->>'overall')::numeric <> (b->>'overall')::numeric or (r - array['test', 'complete', 'stated_only', 'overall', 'lowest', 'quote']) <> b->'named' then raise exception '(C) the page states % and the reader gives %', b, r; end if;
    r := security.admit_now_english_replace_v1(array[x.course], 'rolled-back test s2354', true);
    v_why := left(v_why || ' ' || (r #>> '{rows,0,outcome}'), 3000);
    continue when r #>> '{rows,0,outcome}' is distinct from 'WOULD_REPLACE' or not (r #> '{rows,0,tests}') @> '[{"test": "TOEFL_IBT", "state": "CHANGED"}]'::jsonb;
    select to_jsonb(q) into v_back from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id and t.code = x.code where q.course_id = x.course and q.status = 'active';
    r := security.admit_now_english_replace_v1(array[x.course], 'rolled-back test s2354', false);
    if r #>> '{rows,0,outcome}' <> 'REPLACED' then
      begin  -- what a feed shows after such a write, for the message only
        update catalogue.course_english_requirements q set component_scores = (select n.value->'new_parts' from jsonb_array_elements(r #> '{rows,0,tests}') n where n.value->>'test' = x.code), overall_score = (select (n.value->>'new_overall')::numeric from jsonb_array_elements(r #> '{rows,0,tests}') n where n.value->>'test' = x.code) where q.id = (v_back->>'id')::uuid;
        s := security.gdam_publish_v1(array[x.course], 'courses', 'english');
        select jsonb_agg(z.value) into s2 from catalogue.courses q cross join lateral jsonb_array_elements(public.website_v3_course(q.stable_key) #> '{item,english_requirements}') z where q.id = x.course;
        raise exception 's2354:undo';
      exception when others then if sqlerrm <> 's2354:undo' then raise; end if; end;
      v_why := left(v_why || ' ' || (r #>> '{rows,0,outcome}') || ' ' || coalesce(r #>> '{rows,0,detail}', '') || ' publish ' || coalesce(s::text, '-') || ' feed ' || coalesce(s2::text, '-'), 3000);
      continue;
    end if;
    v_course := x.course; v_ev := x.ev; v_code := x.code; v_prov := x.pid; exit;
  end loop;
  if v_course is null then raise exception 's2354 setup: % pages state some skills only, no course to replace:%', v_seen, v_why; end if;
  v_say := v_say || '(B) no rule today; only the English fingerprint moves'::text;
  select to_jsonb(q) into v_row from catalogue.course_english_requirements q where q.id = (v_back->>'id')::uuid;
  b := security.english_test_named_block_v2((select rr.output->>'text' from pipeline.reader_job_results rr join pipeline.evidence_artifacts a on a.id = rr.evidence_id and a.content_hash = rr.evidence_sha256
                                              where rr.evidence_id = (v_row->>'evidence_id')::uuid and rr.route = 'page_text_v1' and rr.status = 'ok' order by rr.recorded_at desc limit 1), v_code, v_prov);
  if v_row->>'status' <> 'active' or (v_row->>'overall_score')::numeric <> (b->>'overall')::numeric or v_row->'component_scores' <> (b - array['test', 'complete', 'stated_only', 'overall', 'lowest', 'quote']) then raise exception '(C) written % for %', v_row, b; end if;
  -- the same statement with more behind it, for this test too: held; with the next lines of an ordinary page: as stated
  for x in select * from (values (E'', true), (E'\nNo section below 15.', false), (E'. The other three sections must be at least 15.', false), (E'\n15 minimum elsewhere', false), (E'\nDomestic fees\n2027 first year: $27,870.00', true)) q(behind, want) loop
    r := security.english_test_named_block_v2(E'Tests\n' || (b->>'quote') || x.behind, v_code, v_prov);
    if coalesce(r->'stated_only' = 'true'::jsonb, false) <> x.want then raise exception '(C) with "%" behind it: %', x.behind, r; end if;
  end loop;
  select q.stable_key into v_key from catalogue.courses q where q.id = v_course;
  foreach k in array array['website', 'zoho'] loop
    v_feed := case k when 'website' then public.website_v3_course(v_key) else public.zoho_v3_course(v_key) end;
    if v_feed ? 'error' then v_say := v_say || format('(C) not in the %s feed', k); continue; end if;
    select z.value into r from jsonb_array_elements(v_feed #> '{item,english_requirements}') z where z.value->>'test_code' = v_code;
    if (r->>'min_overall_score')::numeric is distinct from (b->>'overall')::numeric or exists (select 1 from unnest(array['listening', 'reading', 'writing', 'speaking']) f where (r #>> array['subtest_scores', f])::numeric is distinct from (b->>f)::numeric) then
      raise exception '(C) the % feed shows %', k, r; end if;
  end loop;
  v_say := v_say || format('(C) one course of %s pages: overall %s with %s, before %s %s; answers on the way:%s', v_seen, b->>'overall', v_row->'component_scores', v_back->>'overall_score', v_back->'component_scores', left(v_why, 1500));

  -- (D) the write gate: only what the copy states
  for x in select * from (values
      ('another skill beside', (v_row->>'overall_score')::numeric, (v_row->'component_scores') || (select jsonb_build_object(f, (select min(e.value::numeric) from jsonb_each_text(v_row->'component_scores') e)) from unnest(array['listening', 'reading', 'writing', 'speaking']) f where not v_row->'component_scores' ? f order by f limit 1), v_ev),
      ('another overall score', (v_row->>'overall_score')::numeric - 1, v_row->'component_scores', v_ev),
      ('no skill', (v_row->>'overall_score')::numeric, '{}'::jsonb, v_ev),
      ('no copy', (v_row->>'overall_score')::numeric, v_row->'component_scores', null::uuid),
      ('as stated', (v_row->>'overall_score')::numeric, v_row->'component_scores', v_ev)) q(n, ov, parts, ev) loop
    begin
      if not exists (select 1 from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id and t.code = 'IELTS' where q.course_id = v_course and q.status = 'active') then  -- the gate asks only beside a live IELTS score
        insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id, confidence, source_requirement_key, status)
        select q.course_id, t.id, 6.5, '{"listening": 6, "reading": 6, "writing": 6, "speaking": 6}'::jsonb, q.source_id, q.evidence_id, q.confidence, 'test-s2354', 'active' from catalogue.course_english_requirements q, ref.english_tests t where q.id = (v_row->>'id')::uuid and t.code = 'IELTS'
        on conflict (course_id, english_test_id) do update set status = 'active';
      end if;
      update catalogue.course_english_requirements q set status = 'withdrawn' where q.id = (v_row->>'id')::uuid;
      update catalogue.course_english_requirements q set overall_score = x.ov, component_scores = x.parts, evidence_id = x.ev, status = 'active' where q.id = (v_row->>'id')::uuid returning q.status into v_status;
      raise exception 's2354:undo';
    exception when others then if sqlerrm <> 's2354:undo' then raise; end if; end;
    if (v_status = 'active') <> (x.n = 'as stated') then raise exception '(D) %: the row is %', x.n, v_status; end if;
  end loop;
  v_say := v_say || '(D) the gate lets only the stated scores through'::text;

  -- the way back
  r := security.admit_now_english_put_back_v1(array(select e.id from pipeline.admin_control_events e where e.area = 'english' and e.action = 'admit_now_english_replace' and e.detail->>'course_id' = v_course::text and e.detail->>'reason' = 'rolled-back test s2354'), 'rolled-back test s2354', 'test');
  select to_jsonb(q) into v_row from catalogue.course_english_requirements q where q.id = (v_back->>'id')::uuid;
  if v_row->'overall_score' <> v_back->'overall_score' or v_row->'component_scores' <> v_back->'component_scores' then raise exception '(C) the way back leaves %: %', v_row, r; end if;

  -- (F)
  v_prov := null; v_n := 0; v_seen := 0; v_status := null;
  select w.pid into v_prov from (
    select c1.provider_id pid, security.ielts_named_block_v2(z.txt, security.ielts_block_rules_v2(c1.provider_id)) b
      from (select c0.id, c0.provider_id, row_number() over (partition by c0.provider_id order by md5(c0.id::text)) n from catalogue.courses c0 join catalogue.providers p0 on p0.id = c0.provider_id and p0.lifecycle_status = 'active'
              where c0.lifecycle_status = 'active' and exists (select 1 from pipeline.uni_adapter_mapping_versions q where q.provider_id = c0.provider_id and q.state = 'active')) c1
      cross join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = c1.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
      join pipeline.evidence_artifacts a on a.id = g.evidence_id
      cross join lateral (select rr.output->>'text' txt from pipeline.reader_job_results rr where rr.evidence_id = a.id and rr.evidence_sha256 = a.content_hash and rr.route = 'page_text_v1' and rr.status = 'ok' order by rr.recorded_at desc limit 1) z
     where c1.n <= 4 and strpos(z.txt, 'IELTS') > 0) w
   where w.b->>'complete' = 'false' and (select count(*) from jsonb_object_keys(coalesce(w.b->'named', '{}'::jsonb))) between 1 and 3 group by w.pid order by count(*) desc, w.pid limit 1;  -- fixed: four pages of each university
  if v_prov is not null then
    insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason) select 'provider', v_prov, 'english', 'stated_part_stop_words', '["others?", "remaining", "bands?", "each", "all"]', 'active', 'rolled-back test s2354'
     where not exists (select 1 from pipeline.reader_rules q where q.provider_id = v_prov and q.rule_key = 'stated_part_stop_words');
    s := security.ielts_block_rules_v2(v_prov); s2 := s - 'stated_stop';
    for x in select z.txt from catalogue.courses c1 cross join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = c1.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
                    join pipeline.evidence_artifacts a on a.id = g.evidence_id
                    cross join lateral (select rr.output->>'text' txt from pipeline.reader_job_results rr where rr.evidence_id = a.id and rr.evidence_sha256 = a.content_hash and rr.route = 'page_text_v1' and rr.status = 'ok' order by rr.recorded_at desc limit 1) z
              where c1.provider_id = v_prov and c1.lifecycle_status = 'active' loop
      exit when clock_timestamp() > v_t0 + interval '85 seconds';
      b := security.ielts_named_block_v2(x.txt, s2); r := security.ielts_named_block_v2(x.txt, s);
      if b->>'complete' = 'true' and r is distinct from b then raise exception '(F) a page with four skills reads % and with the rule %', b, r; end if;
      continue when b is null or b->>'complete' = 'true';
      v_seen := v_seen + 1;
      if r->'stated_only' = 'true'::jsonb then
        v_n := v_n + 1;
        if not security.gdam_printed_v1(x.txt, r->>'quote') then raise exception '(F) a quote is not on its page: %', r; end if;
      elsif v_status is null then v_status := left(b->>'quote', 160); end if;
    end loop;
    v_say := v_say || format('(F) IELTS at one university: %s pages held before, %s give the stated skills now, first one still held: %s', v_seen, v_n, coalesce(v_status, 'none'));
  end if;

  -- (E)
  foreach k in array array['security.english_stated_parts_ok_v1(text,numeric,jsonb,text,boolean)', 'security.english_stated_parts_pick_v1(jsonb)', 'security.english_more_asked_v1(text,text,text,text,text)', 'security.english_stated_parts_proved_v1(uuid,uuid,text,numeric,jsonb)'] loop
    if has_function_privilege('anon', k, 'execute') or has_function_privilege('authenticated', k, 'execute') or has_function_privilege('service_role', k, 'execute') then raise exception '(E) % may be called by others', k; end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2354 in % s: %', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1), array_to_string(v_say, '; ');
end $t$;
