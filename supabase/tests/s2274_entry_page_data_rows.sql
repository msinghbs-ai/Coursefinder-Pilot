-- Guards: CF-247 s2274 Entry-CountryRowsFromPageData (COORD-S1 release 444 section 1). Run after the migrations of s2269 and s2274 in one transaction, then rolled back.
-- The container is not called: the signed answers are stand-ins stored through the store function.
-- One university is test data (its course pages pass the page checks of s2269); its rule, its mapping and the signed readings below are invented and rolled back.
--   (A) the rule line: data=json_rows alone is taken; another shape, or row lines beside it, is refused;
--   (B) without a mapping, a reading, a proven reading or the present mapping's reading each course has one named hold;
--   (C) an invented reading of the bound copy's own bytes: two countries verified, and a row of no country, a band's row and two marks for one qualification held;
--       a reading of other bytes counts for nothing;
--   (D) the preview writes nothing; the writer adds exactly the verified rows with a receipt each and what the reading says; the entry answer gives them; a second
--       run writes nothing; the reverse withdraws one;
--   (F) an answer of its own: while one page of the university has no signed code reading, no code is said to be one course's (OWN_CODES_NOT_ALL_READ). The whole
--       route with every hold runs on a scratch database in tests/uat/cf-247-s2274-page-data-chain-contract.spec.mjs;
--   (E) the submit: a copy already read is not sent again, an unread one is one job with this university's mapping; closed to anon and authenticated.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh), the submitted request with it. No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare p uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; v_ids uuid[]; v_c uuid; v_c2 uuid; v_ev uuid; v_sha text; v_url text; v_ver int; q record; r jsonb; v_n int; v_c0 bigint; v_max bigint; v_row uuid; v_cc text[]; v_held jsonb; v_job uuid;
  v_rows jsonb; v_out jsonb; v_pool uuid[];
begin
  -- (A)
  if security.entry_country_rows_rule_v1('["data=json_rows"]') -> 'data' is distinct from 'true'::jsonb or not security.entry_country_rows_rule_v1('["data=other"]') ? 'problem'
     or not security.entry_country_rows_rule_v1('["data=json_rows","code=(x)"]') ? 'problem' or not security.entry_country_rows_rule_v1('["data=json_rows","code=x","address={code}"]') ? 'problem'
     or not security.entry_country_rows_rule_v1('["data=json_rows","row:AA|gpa|below|A=x"]') ? 'problem' then raise exception 's2274 (A): the rule line'; end if;
  perform security.reader_rule_set_v1('provider', p, 'aer', 'course_country_rows', '["data=json_rows"]'::jsonb, 's2274 rolled-back proof');
  -- two courses whose bound page passes every page check, with a stand-in for the container's signed answer about each page
  v_pool := array(select g.course_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
                   where c.provider_id = p and g.status = 'bound' and g.evidence_id is not null order by g.course_id limit 60);
  if exists (select 1 from security.admit_now_country_rows_proofs_v1(v_pool[1:10]) z where z.reason like 'PAGE_DATA%') then raise exception 's2274 (B): data was looked for without a signed page answer'; end if;
  for q in select z.* from security.untether_op_cases_v1('course_country_rows', p) z where z.intake_id = any (v_pool) loop
    r := public.svc_untether_op_answer_store_v1('course_country_rows', q.evidence_id, q.ref, jsonb_build_object('op', 'course_country_rows', 'ok', true, 'build', security.reader_build_intended_v1() ->> 'build', 'signature', repeat('ab', 32),
           'unbacked_values', '[]'::jsonb, 'evidence_sha256', q.ref ->> 'copy', 'request', jsonb_build_object('evidence_id', q.evidence_id), 'spans', '[]'::jsonb,
           'result', jsonb_build_object('hold', null, 'course', q.intake_id, 'year', null, 'rows', '[]'::jsonb, 'codes', '[]'::jsonb, 'data', true)), 's2274 test');
    if (r ->> 'stored')::boolean is distinct from true and r ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2274: the store refused a stand-in answer: %', r; end if;
  end loop;
  for q in select z.course_id, z.reason from security.admit_now_country_rows_proofs_v1(v_pool) z where z.reason like 'PAGE_DATA%' loop
    if q.reason <> 'PAGE_DATA_NO_MAPPING' then raise exception 's2274 (B): no mapping is answered %', q.reason; end if;
    v_ids := v_ids || q.course_id; end loop;
  if coalesce(cardinality(v_ids), 0) < 2 then raise exception 's2274: fewer than two courses pass the page checks'; end if;
  v_c := v_ids[1];
  select g.evidence_id, e.content_hash, e.source_url into v_ev, v_sha, v_url from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id where g.course_id = v_c and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
  select g.course_id into v_c2 from pipeline.coverage_course_pages g where g.course_id = any (v_ids) and g.status = 'bound' and g.evidence_id <> v_ev order by g.course_id limit 1;
  if v_c2 is null then raise exception 's2274: the two courses share one page'; end if;
  select coalesce(max(m.version), 0) + 1 into v_ver from pipeline.aer_table_mappings m where m.provider_id = p;
  insert into pipeline.aer_table_mappings (provider_id, url_like, version, mapping, reason, created_by) values (p, 'https://%', v_ver, '{"shape":"json_rows","study_level":"Undergraduate"}', 's2274 rolled-back proof', 's2274 test');
  -- (B)
  if (select string_agg(z.reason, ',') from security.admit_now_country_rows_proofs_v1(array[v_c]) z) is distinct from 'PAGE_DATA_NOT_READ' then raise exception 's2274 (B): an unread copy'; end if;
  -- (C) countries with no live row on this course, so that the invented rows can be verified
  v_cc := array(select k.iso_alpha2 from ref.countries k where k.iso_alpha2 ~ '^[A-Z]{2}$' and not exists (select 1 from catalogue.provider_entry_matrix m where m.course_id = v_c and m.country_code = k.iso_alpha2)
                 and security.entry_resolve_v1(v_c, k.iso_alpha2) ->> 'step' is distinct from '1' order by k.iso_alpha2 limit 3);
  v_rows := jsonb_build_array(
    jsonb_build_object('country_code', v_cc[1], 'qualification_name', 'Award One', 'grade_scale', 'percentage', 'min_grade', '61%', 'min_value', 61, 'quote', 'Land | Award One | 61%', 'conditions', '{"further":[{"scale":"gpa","value":"2.9"}]}'::jsonb),
    jsonb_build_object('country_code', v_cc[2], 'qualification_name', 'Award Two', 'grade_scale', 'gpa', 'min_grade', '2.8', 'min_value', 2.8, 'quote', 'Land | Award Two | 2.8'),
    jsonb_build_object('country_code', '', 'qualification_name', 'World Award', 'grade_scale', 'points', 'min_grade', '24', 'min_value', 24, 'quote', 'World Award | 24'),
    jsonb_build_object('country_code', v_cc[3], 'qualification_name', 'Award Band', 'grade_scale', 'percentage', 'min_grade', '70', 'min_value', 70, 'quote', '70', 'benchmark_band', '80'),
    jsonb_build_object('country_code', v_cc[3], 'qualification_name', 'Award Four', 'grade_scale', 'percentage', 'min_grade', '70', 'min_value', 70, 'quote', '70'),
    jsonb_build_object('country_code', v_cc[3], 'qualification_name', 'award four', 'grade_scale', 'percentage', 'min_grade', '75', 'min_value', 75, 'quote', '75'));
  v_out := jsonb_build_object('ok', true, 'proven', true, 'reader', 's2274-test', 'result', jsonb_build_object('rows', v_rows, 'mapping_version', p::text || ':v' || v_ver));
  for q in select * from (values
      ('other bytes', repeat('ab', 32), v_out, 1, 'PAGE_DATA_NOT_READ'), ('another build', v_sha, v_out, 0, 'PAGE_DATA_NOT_READ'), ('another mapping', v_sha, jsonb_set(v_out, '{result,mapping_version}', '"x:v0"'), 2, 'PAGE_DATA_NOT_READ'),
      ('not proven', v_sha, '{"ok":true,"proven":false,"reason":"NO_MATCH"}'::jsonb, 3, 'PAGE_DATA_NOT_PROVEN'), ('no row', v_sha, jsonb_set(v_out, '{result,rows}', '[]'), 4, 'PAGE_DATA_NO_ROW'),
      ('the reading', v_sha, v_out, 5, null)) v(n, sha, o, at, want) order by 4 loop
    -- a stored job that read another page: the live table takes a result only for a job it holds
    select j.id into strict v_job from pipeline.reader_jobs j where not exists (select 1 from pipeline.reader_job_results x where x.job_id = j.id and x.evidence_id = v_ev) order by j.id limit 1;
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, recorded_at, evidence_sha256)
    values (v_ev, 'entry_tables_v1', 's2274-test-' || q.at || '#' || case q.n when 'another build' then 'x' else security.reader_build_intended_v1() ->> 'build' end || '#t', v_job, 'ok', q.o, now() + make_interval(mins => q.at), q.sha);
    if q.want is not null and (select string_agg(z.reason, ',') from security.admit_now_country_rows_proofs_v1(array[v_c]) z) is distinct from q.want then
      raise exception 's2274 (B, C) %: %', q.n, (select string_agg(z.reason, ',') from security.admit_now_country_rows_proofs_v1(array[v_c]) z); end if;
  end loop;
  select jsonb_object_agg(z.reason, z.n) into v_held from (select y.reason, count(*) n from security.admit_now_country_rows_proofs_v1(array[v_c]) y group by 1) z;
  if v_held is distinct from '{"ROW_VERIFIED":2,"NO_COUNTRY":1,"BAND_ROW":1,"TWO_MARKS_FOR_ONE_LABEL":2}'::jsonb then raise exception 's2274 (C): %', v_held; end if;
  if exists (select 1 from security.admit_now_country_rows_proofs_v1(array[v_c]) z where z.reason = 'ROW_VERIFIED' and (z.job_id <> v_job or z.detail ->> 'reader' <> 'entry_tables_v1')) then raise exception 's2274 (C): the reading is not named'; end if;
  -- (D)
  select count(*) into v_c0 from catalogue.provider_entry_matrix; select coalesce(max(id), 0) into v_max from pipeline.admin_control_events;
  r := security.admit_now_country_rows_v1(array[v_c], 's2274 rolled-back proof');
  if (select count(*) from catalogue.provider_entry_matrix) <> v_c0 then raise exception 's2274 (D): the preview wrote'; end if;
  r := security.admit_now_country_rows_v1(array[v_c], 's2274 rolled-back proof', false);
  if (r ->> 'admitted')::int <> 2 or (select count(*) from catalogue.provider_entry_matrix) - v_c0 <> 2 then raise exception 's2274 (D): %', r; end if;
  select count(*) into v_n from pipeline.admin_control_events e join catalogue.provider_entry_matrix m on m.id::text = e.target
   where e.id > v_max and e.action = 'course_country_row_insert' and m.course_id = v_c and m.status = 'active' and m.conditions ->> 'reader' = 'entry_tables_v1' and m.conditions ->> 'audience' = 'international'
     and m.conditions ->> 'mapping_version' = p::text || ':v' || v_ver and strpos(m.quote, m.min_grade) > 0 and m.content_hash = v_sha;
  if v_n <> 2 then raise exception 's2274 (D): % of 2 rows with their receipt and reading', v_n; end if;
  if not exists (select 1 from catalogue.provider_entry_matrix m where m.course_id = v_c and m.qualification_name = 'Award One' and m.conditions #>> '{further,0,value}' = '2.9') then raise exception 's2274 (D): the further mark is lost'; end if;
  v_out := r -> 'feeds';
  r := security.admit_now_country_rows_v1(array[v_c], 's2274 rolled-back proof', false);
  if (r ->> 'admitted')::int <> 0 or (r -> 'counts' ->> 'ALREADY')::int is distinct from 2 then raise exception 's2274 (D): the second run: %', r; end if;
  select m.id into v_row from catalogue.provider_entry_matrix m where m.course_id = v_c and m.qualification_name = 'Award Two';
  r := security.entry_matrix_row_withdraw_v1(array[v_row], 's2274 rolled-back proof', 's2274 test', null, null);
  if (r ->> 'withdrawn')::int is distinct from 1 then raise exception 's2274 (D): the reverse: %', r; end if;
  -- (E)
  r := security.entry_page_data_submit_v1(array[v_c, v_c2, gen_random_uuid()], 's2274 rolled-back proof', 's2274 test');
  if jsonb_array_length(r -> 'jobs') <> 1 or (r ->> 'items')::int <> 1 or r -> 'held' is distinct from '{"ALREADY_READ":1,"COURSE_UNKNOWN":1}'::jsonb then raise exception 's2274 (E): the submit: %', r; end if;
  if not exists (select 1 from pipeline.reader_submissions s where s.job_id = (r -> 'jobs' ->> 0)::uuid and s.route = 'entry_tables_v1' and s.items = 1 and s.pilot_tag = 'aer-page-data') then raise exception 's2274 (E): the submission is not logged'; end if;
  if has_function_privilege('anon', 'security.entry_page_data_rows_v1(uuid, uuid, text, text)', 'execute') or has_function_privilege('authenticated', 'security.entry_page_data_submit_v1(uuid[], text, text)', 'execute') then
    raise exception 's2274 (E): open to a signed-in or public role'; end if;
  begin perform security.entry_page_data_submit_v1(array[v_c], 'x'); raise exception 's2274 (E): a short reason was taken'; exception when others then if sqlerrm not like 'INVALID_INPUT%' then raise; end if; end;
  -- (F) a rule with a code line asks every page again; with one page answered, its code is not yet said to be one course's
  perform security.reader_rule_set_v1('provider', p, 'aer', 'course_country_rows', '["data=json_rows","code=([0-9]{6}[0-9A-Z])","address=/s2274-answer/{code}$"]'::jsonb, 's2274 rolled-back proof');
  select z.* into q from security.untether_op_cases_v1('course_country_rows', p) z where z.intake_id = v_c;
  r := public.svc_untether_op_answer_store_v1('course_country_rows', q.evidence_id, q.ref, jsonb_build_object('op', 'course_country_rows', 'ok', true, 'build', security.reader_build_intended_v1() ->> 'build', 'signature', repeat('ab', 32),
         'unbacked_values', '[]'::jsonb, 'evidence_sha256', q.ref ->> 'copy', 'request', jsonb_build_object('evidence_id', q.evidence_id),
         'spans', jsonb_build_array(jsonb_build_object('id', 'c0', 'start', 0, 'end', 4, 'text', left(q.printed, 4))),
         'result', jsonb_build_object('hold', null, 'course', v_c, 'year', null, 'rows', '[]'::jsonb, 'data', true, 'codes', jsonb_build_array(jsonb_build_object('own', upper(left(q.printed, 4)), 'beside', null, 'span', 'c0')))), 's2274 test');
  if (r ->> 'stored')::boolean is distinct from true then raise exception 's2274 (F): the store refused a stand-in answer: %', r; end if;
  if (select string_agg(z.reason, ',') from security.admit_now_country_rows_proofs_v1(array[v_c]) z) is distinct from 'OWN_CODES_NOT_ALL_READ' then
    raise exception 's2274 (F): %', (select string_agg(z.reason, ',') from security.admit_now_country_rows_proofs_v1(array[v_c]) z); end if;
  raise exception 'CF-DBTEST-PASSED s2274: % of 60 bound pages pass the page checks; reading %; 2 rows written, read back (feeds %), one reversed; submit: one read copy skipped, one job for the other', cardinality(v_ids), v_held, v_out;
end $t$;
