-- Guards: CF-247 s2332 AdmitNow-EnglishFromPolicy, release 560 section 2: a test of the course's own page beside the live ones. Run after its own migration, then rolled back. The course is picked at run time: its own page
-- proves two or more tests today.
--   (A) not open to a caller without the service role; a preview writes nothing;
--   (B) one live test taken away and asked for again: that one goes on with one receipt, in both feeds, and the others are the same byte for byte; a second call finds nothing to add;
--   (C) held by name, nothing written: a live test whose score is not the one on the page, a lock, a course with nothing live;
--   (F) the first fill from the own page writes as before, and a row that held a policy score before is no longer called one.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; x record; r jsonb; v_c uuid; v_code text; v_row jsonb; v_was jsonb; v_ev bigint; v_key text; v_w jsonb; v_got text; v_tried integer := 0; v_n integer;
begin
  if has_function_privilege('authenticated', 'security.admit_now_english_add_tests_v1(uuid[],text,boolean)', 'execute') or has_function_privilege('anon', 'security.admit_now_english_add_proofs_v1(uuid[])', 'execute') then raise exception '(A) a route is open'; end if;
  for x in select c.id from pipeline.mapping_module_state s join catalogue.courses c on c.provider_id = s.provider_id and c.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
            join catalogue.course_english_requirements q on q.course_id = c.id and q.status = 'active' where s.module = 'english' group by c.id, g.evidence_id, g.bound_at
           having count(*) >= 2 and bool_and(q.evidence_id = g.evidence_id and q.source_requirement_key like 'd74:%') order by max(q.last_verified_at) desc limit 40 loop
    exit when v_tried >= 12 or clock_timestamp() - v_t0 > interval '60 seconds'; v_tried := v_tried + 1;
    select t.code, to_jsonb(q) into v_code, v_row from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id where q.course_id = x.id and q.status = 'active' order by t.code = 'IELTS' desc, t.code limit 1;
    begin
      delete from catalogue.course_english_requirements q where q.id = (v_row->>'id')::uuid;
      r := security.admit_now_english_add_tests_v1(array[x.id], 'rolled-back test s2332');
      if exists (select 1 from jsonb_array_elements(r->'rows') z where z.value->>'test' = v_code and z.value->>'outcome' = 'ROW_VERIFIED') then v_c := x.id; else raise exception 'next' using errcode = 'P0099'; end if;
    exception when sqlstate 'P0099' then null; end;
    exit when v_c is not null;
  end loop;
  if v_c is null then raise exception 's2332 setup: no course whose own page proves two tests among % tried: %', v_tried, left(r::text, 600); end if;
  if r->>'preview' <> 'true' or r->>'route' <> 'security.admit_now_english_add_tests_v1' then raise exception '(A) %', left(r::text, 600); end if;
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_english_requirements q where q.course_id = v_c; select max(id) into v_ev from pipeline.admin_control_events; select stable_key into v_key from catalogue.courses where id = v_c;
  -- (C)
  for x in select * from (values ('LIVE_TEST_NOT_THE_SAME'), ('MANUAL_LOCK'), ('NOTHING_LIVE')) z(want) loop
    begin
      case x.want when 'LIVE_TEST_NOT_THE_SAME' then update catalogue.course_english_requirements q set overall_score = q.overall_score + 1 where q.course_id = v_c;
                  when 'MANUAL_LOCK' then insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'course', v_c, 'english', (select l.mode from pipeline.manual_locks l where l.entity = 'course' limit 1);
                  else delete from catalogue.course_english_requirements q where q.course_id = v_c; end case;
      r := security.admit_now_english_add_tests_v1(array[v_c], 'rolled-back test s2332', false);
      v_got := coalesce((select z.value->>'outcome' from jsonb_array_elements(r->'rows') z where z.value->>'test' = v_code), r #>> '{rows,0,outcome}');
      if (r->>'admitted')::integer <> 0 then v_got := v_got || ', but written'; end if;
      raise exception 'undo' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; when others then v_got := 'set-up refused: ' || left(sqlerrm, 160); end;
    if v_got is distinct from x.want and not (x.want = 'MANUAL_LOCK' and v_got = 'LIVE_ROW_HELD') then raise exception '(C) % expected, % answered: %', x.want, v_got, left(r::text, 900); end if;
    v_say := v_say || v_got;
  end loop;
  -- (B2) live rows that hold an overall score and no part (as three courses of release 560 section 2 do): the page proves the same overall score, so the missing test goes on; the live rows stay without parts
  begin
    update catalogue.course_english_requirements q set component_scores = '{}'::jsonb where q.course_id = v_c;
    select jsonb_agg(to_jsonb(q) order by q.id) into v_w from catalogue.course_english_requirements q where q.course_id = v_c and q.status = 'active';
    r := security.admit_now_english_add_tests_v1(array[v_c], 'rolled-back test s2332', false);
    v_got := (select z.value->>'outcome' from jsonb_array_elements(r->'rows') z where z.value->>'test' = v_code);
    if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = v_c and q.id in (select (w.value->>'id')::uuid from jsonb_array_elements(v_w) w)) is distinct from v_w then v_got := v_got || ', a live row changed'; end if;
    raise exception 'undo' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if v_got is distinct from 'ADMITTED' then raise exception '(B2) live rows without parts: % %', v_got, left(r::text, 1200); end if;
  v_say := v_say || 'live rows without parts: ADMITTED'::text;
  -- (B)
  r := security.admit_now_english_add_tests_v1(array[v_c], 'rolled-back test s2332', false);
  if not exists (select 1 from jsonb_array_elements(r->'rows') z where z.value->>'test' = v_code and z.value->>'outcome' = 'ADMITTED') then raise exception '(B) %', left(r::text, 1500); end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = v_c and q.id in (select (w.value->>'id')::uuid from jsonb_array_elements(v_was) w)) is distinct from v_was then raise exception '(B) a live row changed'; end if;
  if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and e.detail->>'course_id' = v_c::text) <> (r->>'admitted')::integer then raise exception '(B) receipts'; end if;
  if (select count(*) from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id and t.code = v_code where q.course_id = v_c and q.status = 'active' and q.overall_score = (v_row->>'overall_score')::numeric and q.component_scores = v_row->'component_scores') <> 1 then raise exception '(B) not the score that was taken away'; end if;
  foreach v_w in array array[public.website_v3_course(v_key), public.zoho_v3_course(v_key)] loop
    if (select count(*) from jsonb_array_elements(v_w #> '{item,english_requirements}') e where e.value->>'test_code' = v_code and (e.value->>'min_overall_score')::numeric = (v_row->>'overall_score')::numeric) <> 1 or jsonb_array_length(v_w #> '{item,english_requirements}') < 1 + jsonb_array_length(v_was) then
      raise exception '(B) a feed: %', left((v_w #> '{item,english_requirements}')::text, 600); end if;
  end loop;
  r := security.admit_now_english_add_tests_v1(array[v_c], 'rolled-back test s2332', false);
  if (r->>'admitted')::integer <> 0 then raise exception '(B) a second call wrote: %', left(r::text, 900); end if;
  -- (F) the first fill from the own page: as before, and the feeds call it the course's own although a policy score stood there before
  select max(id) into v_ev from pipeline.admin_control_events;
  v_n := 0;
  for x in select c.id from pipeline.mapping_module_state s join catalogue.courses c on c.provider_id = s.provider_id and c.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
            join catalogue.course_english_requirements q on q.course_id = c.id and q.status = 'active' and q.english_test_id = (select id from ref.english_tests where code = 'IELTS') and q.evidence_id = g.evidence_id and q.source_requirement_key like 'd74:%' where s.module = 'english' order by g.bound_at desc limit 12 loop
    exit when clock_timestamp() - v_t0 > interval '90 seconds' or v_n = 1;
    begin
      delete from catalogue.course_english_requirements q where q.course_id = x.id and q.english_test_id <> (select id from ref.english_tests where code = 'IELTS');
      update catalogue.course_english_requirements q set status = 'withdrawn', overall_score = q.overall_score - 1, notes = 'Default of the policy for the level' where q.course_id = x.id;  -- a general score that was taken off
      r := security.admit_now_english_v1(array[x.id], 'rolled-back test s2332', false);
      if (r->>'admitted')::integer > 0 then
        if exists (select 1 from catalogue.course_english_requirements q where q.course_id = x.id and q.status = 'active' and (q.source_requirement_key not like 'd74:%' or q.notes not like '%own page (s2294)%'))
           or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.action = 'admit_now_english' and e.detail->>'course_id' = x.id::text and (e.detail ? 'policy' or e.detail->>'decision' not like '%476%' or e.detail->>'write' <> 'insert')) then raise exception '(F) the own-page write changed: %', left(r::text, 900); end if;
        select stable_key into v_key from catalogue.courses where id = x.id;
        if not exists (select 1 from jsonb_array_elements(public.website_v2_course(v_key) #> '{item,english_requirements}') e where e.value->>'test_code' = 'IELTS' and e.value->>'source' = 'course_page') then raise exception '(F) the feed does not say that the score is the course''s own: %', left((public.website_v2_course(v_key) #> '{item,english_requirements}')::text, 500); end if;
        v_n := 1;
      end if;
      raise exception 's2332 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;
  if v_n <> 1 then raise exception '(F) no course whose own page is written today'; end if;
  raise exception 'CF-DBTEST-PASSED s2332 add: % put back beside % live, one receipt, both feeds, live rows the same; again: nothing; held: %; the first fill from the own page as before, shown as the course''s own (% s)', v_code, jsonb_array_length(v_was), array_to_string(v_say, ', '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
