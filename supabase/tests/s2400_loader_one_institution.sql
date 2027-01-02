-- CF-247 s2400 Loader-OneInstitution, rolled back. The institutions are picked at run time: (A) one that already has the list of a loader of its own, (B) one of another country that never had a list.
--   (1) A's own list, read by the general route, is the same courses: none made, none doubled, its institution untouched; (2) B: three invented codes become three unpublished courses, a second load makes none;
--   (3) a course closed here stays closed though it is listed, and a missing one stays open; (4) a list that lost too many entries is stopped by the source's own percentages, a small change is not;
--   (5) a register's scheme, a source without a scheme, the stored copy of another list and a caller that is not the service are refused; (6) the spec check: "fixed" frees the two institution fields and nothing else;
--   (7) a completed load is the measure for the next one; a run that skipped a portion does not complete.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare a record; b record; v jsonb; r jsonb; s uuid; ev uuid; ev2 uuid; ru uuid := gen_random_uuid(); hs text := encode(sha256('s2400 test list'::bytea), 'hex'); hn text := encode(sha256('s2400 newer list'::bytea), 'hex'); n int; m int; before jsonb; v_run uuid; sp jsonb; rt jsonb; v_reg text; v_id uuid; refused int := 0; v_odd int; c text;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  select x.* into a from (
    select p.id, k.iso_alpha2::text cc, i.scheme, i.source_id, count(*) n, count(*) filter (where co.lifecycle_status = 'active') act
      from catalogue.course_identifiers i join catalogue.courses co on co.id = i.course_id join catalogue.providers p on p.id = i.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id
      join pipeline.sources so on so.id = i.source_id and so.provider_id = p.id join pipeline.layer1_source_operations o on o.source_id = so.id
     where not exists (select 1 from ref.registration_schemes z where z.scheme = i.scheme) group by 1, 2, 3, 4) x
   where x.n between 50 and 400 and security.layer1_source_institution_v1(x.source_id) is null order by x.n desc, x.id limit 1;
  if a.id is null then raise exception 'test setup: no institution with a list of its own'; end if;
  select p.id, k.iso_alpha2::text cc, p.country_id into b from catalogue.providers p join ref.countries k on k.id = p.country_id and k.iso_alpha2::text <> a.cc
    join catalogue.provider_identifiers i on i.provider_id = p.id join ref.registration_schemes z on z.scheme = lower(i.scheme) and z.kind = 'provider_registration' and z.status = 'active' and z.country_code = k.iso_alpha2
   where p.lifecycle_status = 'active' and not exists (select 1 from pipeline.sources so join pipeline.layer1_source_operations o on o.source_id = so.id where so.provider_id = p.id) order by (k.iso_alpha2::text = 'NZ') desc, p.id limit 1;
  if b.id is null then raise exception 'test setup: no institution of another country'; end if;
  ev := public.svc_layer1_record_evidence(p_source_id => a.source_id, p_job_id => null, p_source_url => (select so.url from pipeline.sources so where so.id = a.source_id), p_storage_path => null, p_content_hash => hs, p_mime_type => 'application/json', p_metadata => jsonb_build_object('run_id', ru));
  -- now() is the same for the whole test: the copy of this test is the newest
  update pipeline.evidence_artifacts set captured_at = now() + interval '1 minute' where id = ev;
  if ev is null then raise exception 'test setup: no stored copy of the list'; end if;

  -- (1) the same identity as the loader before it
  update pipeline.layer1_source_operations set course_scheme = a.scheme, previous_accepted_count = 100, variance_warn_percent = 5, variance_block_percent = 20, min_expected_records = null, max_expected_records = null where source_id = a.source_id;
  select to_jsonb(p) into before from catalogue.providers p where p.id = a.id;
  select count(*) into n from catalogue.courses where provider_id = a.id;
  select jsonb_agg(jsonb_build_object('course_code', i.identifier, 'course_name', co.canonical_title)) into r
    from catalogue.course_identifiers i join catalogue.courses co on co.id = i.course_id where i.provider_id = a.id and i.scheme = a.scheme;
  -- a title held with a double space is tidied, and nothing else is changed
  select count(*) into v_odd from catalogue.course_identifiers i join catalogue.courses co on co.id = i.course_id and co.lifecycle_status = 'active'
   where i.provider_id = a.id and i.scheme = a.scheme and co.canonical_title is distinct from btrim(regexp_replace(co.canonical_title, '\s+', ' ', 'g'));
  v := public.svc_layer1_apply_institution_courses_v1(a.source_id, ev, r, ru, hs);
  select count(*) into m from catalogue.courses where provider_id = a.id;
  if (v->>'course_created')::int <> 0 or m <> n or (v->>'course_existing')::int <> (select count(*) from catalogue.course_identifiers i join catalogue.courses co on co.id = i.course_id and co.lifecycle_status = 'active' where i.provider_id = a.id and i.scheme = a.scheme)
     or (v->>'titles_changed')::int <> v_odd or (v->>'conflicts')::int <> 0 then raise exception '(1) the known list answers %, courses % then %', v, n, m; end if;
  if (select to_jsonb(p) from catalogue.providers p where p.id = a.id) is distinct from before then raise exception '(1) the institution changed'; end if;

  -- (2) another country, never had a list
  insert into pipeline.sources (source_type, system_id, provider_id, country_id, url, label, status) select so.source_type, so.system_id, b.id, b.country_id, so.url || '#s2400-test', 's2400 test list', 'active' from pipeline.sources so where so.id = a.source_id returning id into s;
  insert into pipeline.layer1_source_operations (source_id, authority_name, authority_domains, expected_format, expected_count_kind, course_scheme)
    select s, o.authority_name, o.authority_domains, o.expected_format, o.expected_count_kind, 's2400_test_code' from pipeline.layer1_source_operations o where o.source_id = a.source_id on conflict (source_id) do update set course_scheme = excluded.course_scheme;
  ev2 := public.svc_layer1_record_evidence(p_source_id => s, p_job_id => null, p_source_url => (select so.url from pipeline.sources so where so.id = s), p_storage_path => null, p_content_hash => hs, p_mime_type => 'application/json', p_metadata => jsonb_build_object('run_id', ru));
  select to_jsonb(p) into before from catalogue.providers p where p.id = b.id;
  r := '[{"course_code":"T-1","course_name":"First  test course"},{"course_code":"T-2","course_name":"Second test course"},{"course_code":"T-3","course_name":"Third test course"},{"course_code":"","course_name":"No code"}]';
  begin perform public.svc_layer1_apply_institution_courses_v1(s, ev, r, ru, hs); raise exception using errcode = 'P0099', message = '(2) the copy of another list is taken'; exception when sqlstate '22023' then null; end;
  if exists (select 1 from catalogue.course_identifiers i where i.provider_id = b.id and i.scheme = 's2400_test_code') then raise exception '(2) a refused load left a course'; end if;
  v := public.svc_layer1_apply_institution_courses_v1(s, ev2, r, ru, hs);
  if (v->>'course_created')::int <> 3 or (v->>'conflicts')::int <> 1 then raise exception '(2) first load %', v; end if;
  if (select count(*) from catalogue.courses c0 join catalogue.course_identifiers i on i.course_id = c0.id where c0.provider_id = b.id and i.scheme = 's2400_test_code' and c0.publication_status = 'unpublished' and c0.canonical_title !~ '  ') <> 3 then raise exception '(2) the three are not there, unpublished'; end if;
  v := public.svc_layer1_apply_institution_courses_v1(s, ev2, r, ru, hs);
  if (v->>'course_created')::int <> 0 or (v->>'course_existing')::int <> 3 then raise exception '(2) second load %', v; end if;
  if (select to_jsonb(p) from catalogue.providers p where p.id = b.id) is distinct from before then raise exception '(2) the institution changed'; end if;

  -- an older copy of the same source is refused once a different one is stored; the newest is taken, and the same list again makes none
  update pipeline.evidence_artifacts set captured_at = now() - interval '2 days' where id = ev2;
  v_id := public.svc_layer1_record_evidence(p_source_id => s, p_job_id => null, p_source_url => (select so.url from pipeline.sources so where so.id = s), p_storage_path => null, p_content_hash => hn, p_mime_type => 'application/json', p_metadata => jsonb_build_object('run_id', ru));
  begin perform public.svc_layer1_apply_institution_courses_v1(s, ev2, r, ru, hs); raise exception using errcode = 'P0099', message = '(2) an older copy of the list is taken'; exception when sqlstate '22023' then null; end;
  ev2 := v_id; v := public.svc_layer1_apply_institution_courses_v1(s, ev2, r, ru, hn);
  if (v->>'course_created')::int <> 0 or (v->>'course_existing')::int <> 3 then raise exception '(2) the newest copy %', v; end if;

  -- (3) closed stays closed, missing stays open
  select i.course_id into v_id from catalogue.course_identifiers i where i.provider_id = b.id and i.scheme = 's2400_test_code' and i.identifier = 'T-1';
  update catalogue.courses set lifecycle_status = 'inactive' where id = v_id;
  v := public.svc_layer1_apply_institution_courses_v1(s, ev2, '[{"course_code":"T-1","course_name":"First test course, renamed"},{"course_code":"T-2","course_name":"Second test course, renamed"}]', ru, hn);
  if (v->>'listed_but_closed')::int <> 1 or (v->>'titles_changed')::int <> 1 or (select lifecycle_status from catalogue.courses where id = v_id) is distinct from 'inactive' or (select canonical_title from catalogue.courses where id = v_id) like '%renamed'
     or (select c0.lifecycle_status from catalogue.courses c0 join catalogue.course_identifiers i on i.course_id = c0.id where i.provider_id = b.id and i.scheme = 's2400_test_code' and i.identifier = 'T-3') is distinct from 'active' then raise exception '(3) %', v; end if;

  -- (4) the count, by the source's own percentages
  v := public.svc_layer1_record_validation(a.source_id, true, 70, 's2400', 'test'); if v->>'variance_decision' is distinct from 'block' then raise exception '(4) 70 of 100 gives %', v; end if;
  v := public.svc_layer1_record_validation(a.source_id, true, 97, 's2400', 'test'); if v->>'variance_decision' is distinct from 'pass' then raise exception '(4) 97 of 100 gives %', v; end if;

  -- (5) refusals
  select z.scheme into v_reg from ref.registration_schemes z where z.kind = 'course_registration' and z.status = 'active' and z.country_code = b.cc limit 1;
  for c in select unnest(array['register', 'none', 'caller', 'other copy', 'other run', 'other file', 'no file']) loop
    begin
      if c = 'register' then update pipeline.layer1_source_operations set course_scheme = v_reg where source_id = s; end if;
      if c = 'none' then update pipeline.layer1_source_operations set course_scheme = null where source_id = s; end if;
      if c like 'other%' or c = 'no file' then update pipeline.layer1_source_operations set course_scheme = 's2400_test_code' where source_id = s; end if;
      if c = 'caller' then perform set_config('request.jwt.claims', '{"role":"authenticated"}', true); end if;
      perform public.svc_layer1_apply_institution_courses_v1(s, case when c = 'other copy' then ev else ev2 end, r, case when c = 'other run' then gen_random_uuid() else ru end, case c when 'other file' then hs when 'no file' then null else hn end);
      raise exception using errcode = 'P0099', message = '(5) not refused: ' || c;
    exception when sqlstate '22023' or sqlstate '42501' then refused := refused + 1; end;
    perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  end loop;
  if refused <> 7 then raise exception '(5) % of 7 refused', refused; end if;

  -- (6) the spec check
  sp := jsonb_build_object('spec_version', 1, 'record_type', 'course_register', 'target_table', 'catalogue.courses', 'format', 'json', 'source', '{"provider":"fixed","rows_path":"$"}'::jsonb, 'attribution_text', 'test',
    'unique_key', '["course_code"]'::jsonb, 'fields', '[{"source":"id","target":"course_code","type":"code","required":true},{"source":"title","target":"course_name","type":"text","required":true}]'::jsonb);
  rt := security.layer1_parser_spec_validate_v1(sp, 'course_register'); if not (rt->>'ok')::boolean then raise exception '(6) the fixed spec is refused: %', rt; end if;
  rt := security.layer1_parser_spec_validate_v1(sp #- '{source,provider}', 'course_register'); if (rt->>'ok')::boolean or rt::text not like '%provider_code%' then raise exception '(6) a register without its institution column passes: %', rt; end if;
  rt := security.layer1_parser_spec_validate_v1(jsonb_set(sp, '{source,provider}', '"some name"'), 'course_register'); if (rt->>'ok')::boolean then raise exception '(6) an institution named in the spec passes'; end if;
  rt := security.layer1_parser_spec_validate_v1(jsonb_set(sp, '{fields,1,target}', '"website"'), 'course_register'); if (rt->>'ok')::boolean then raise exception '(6) a field that would not be written passes'; end if;

  -- (7) the next measure
  v_run := public.svc_layer1_declarative_run_start_v1(a.source_id, null, 'apply', 'course_register', 's2400 test');
  -- 96 of 97 seen: a portion was skipped, the run does not complete and the measure stays
  perform public.svc_layer1_declarative_stage_v1(v_run, (select jsonb_agg(jsonb_build_object('key', 'S2400-' || g, 'hash', md5(g::text), 'record', '{}'::jsonb)) from generate_series(1, 96) g), true);
  begin perform public.svc_layer1_declarative_run_finish_v1(v_run, 'completed', '{"listed":97}'::jsonb, 'test'); raise exception using errcode = 'P0099', message = '(7) a run that skipped a portion completes'; exception when sqlstate '22023' then null; end;
  if (select previous_accepted_count from pipeline.layer1_source_operations where source_id = a.source_id) is not distinct from 97 then raise exception '(7) a skipped portion moved the measure'; end if;
  perform public.svc_layer1_declarative_stage_v1(v_run, '[{"key":"S2400-97","hash":"x","record":{}}]', true);
  perform public.svc_layer1_declarative_run_finish_v1(v_run, 'completed', '{"listed":97}'::jsonb, 'test');
  if (select previous_accepted_count from pipeline.layer1_source_operations where source_id = a.source_id) is distinct from 97 then raise exception '(7) the measure did not move'; end if;
  v_run := public.svc_layer1_declarative_run_start_v1(a.source_id, null, 'apply', 'course_register', 's2400 test');
  perform public.svc_layer1_declarative_run_finish_v1(v_run, 'failed', '{"listed":12}'::jsonb, 'test');
  if (select previous_accepted_count from pipeline.layer1_source_operations where source_id = a.source_id) is distinct from 97 then raise exception '(7) a failed run moved the measure'; end if;

  raise exception 'CF-DBTEST-PASSED s2400: % known courses of an institution in % found again and none made; three made and then known in %; closed stays closed; 70 of 100 stopped; an older copy, a copy of another list, another run, another file and three callers refused', a.n, a.cc, b.cc;
end $t$;
