-- Guards: CF-247 s2269 Entry-CountryRowsOnCoursePage (COORD-S1 releases 439 section 4 and 447 section 1). Run after its migration in one transaction, then rolled back.
-- Universities, labels and wording are test data of this file only; the migration names none. The rule values set here are rolled back. The container is not
-- called: the signed answers are stand-ins this test makes from the stored page text and stores through the store function. What the container reads is proved
-- in the operation's own spec, and on the new reader build after deployment.
--   (A) the rule check refuses a bad value; with no value every course is held RULE_NOT_SET; with a value and no signed answer, NO_SIGNED_READING, and nothing is written;
--   (B) the proofs on bound pages of three universities whose pages print the label (counts by outcome); each verified quote is the page text's own span, and
--       each of the three verifies at least one course;
--   (C) the preview writes nothing; the writer adds exactly the verified rows, one receipt each, and both feeds give the qualification, mark and scale; a second run
--       writes nothing (ALREADY); the reverse withdraws one row, after which the same mark is held WITHDRAWN_BEFORE;
--   (D) a quote that is not on the copy, a signed hold and a changed rule: held by name, nothing written (a lock, a sibling's page and a stale hash: the spec);
--   (E) the functions are closed to anon and authenticated; a short reason and too many courses are refused.
-- Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_src uuid; v_run uuid; v_fenced int := 0;
  t0 timestamptz := clock_timestamp(); q record; r jsonb; v_n int; v_out text := ''; v_ids uuid[]; v_take uuid[]; v_pick uuid[]; v_c0 bigint; v_c1 bigint; v_max bigint; v_cnt jsonb; p record; v_row uuid; v_course uuid; v_bad int;
  v_co int; v_part uuid[]; i int; v_build text := security.reader_build_intended_v1() ->> 'build'; u record; v_m text[]; v_k int; v_g text; v_ans jsonb; v_stored int; v_tx text; v_f1 int := 0; v_f2 int := 0;
begin
  if v_build is null then raise exception 's2269 setup: no confirmed reader build'; end if;
  -- (A)
  begin
    perform security.reader_rule_set_v1('provider', '543b87b8-f0dd-4bc7-80d6-76252cfaabec', 'aer', 'course_country_rows', '["row:AA|percentage|under|A=Label"]'::jsonb, 's2269 rolled-back proof');
    raise exception 's2269 (A): a bad value was taken';
  exception when others then if sqlerrm like 's2269%' then raise; end if; if strpos(sqlerrm, 'the place is below or beside') = 0 then raise exception 's2269 (A): %', sqlerrm; end if; end;
  select count(*) into v_n from security.admit_now_country_rows_proofs_v1(array(select c.id from catalogue.courses c where c.provider_id = '543b87b8-f0dd-4bc7-80d6-76252cfaabec' and c.lifecycle_status = 'active' order by c.id limit 5)) z where z.reason <> 'RULE_NOT_SET';
  if v_n <> 0 then raise exception 's2269 (A): a course without the rule was not held'; end if;
  -- (B) to (D)
  for p in select * from (values
      ('543b87b8-f0dd-4bc7-80d6-76252cfaabec'::uuid, 'All India Senior School Certificate Examination', '["row:IN|percentage|below|All India Senior School Certificate Examination=All India Senior School Certificate Examination","row:IN|percentage|below|Indian School Certificate Examination=Indian School Certificate Examination","year=Entry Score - ([0-9]{4}) intake","note=Overall average of .*"]'::jsonb, 'All India Senior School Certificate Examination\n+[ ]*([0-9]{2}(?:\.[0-9]+)?[ ]*%?)(?=\n|$)'),
      ('2c4f515c-c146-4e90-ba8a-294130aa1f40'::uuid, 'All India Senior School Certificate', '["row:IN|percentage|beside|All India Senior School Certificate (CBSE)=All India Senior School Certificate[^\\n]{0,80}\\(CBSE\\) with an overall average of ([0-9.]+%?)"]'::jsonb, 'All India Senior School Certificate[^\n]{0,80}\(CBSE\) with an overall average of ([0-9.]+[0-9]%?)'),
      ('982fb12f-41ed-4358-9d1b-d7422b3089dd'::uuid, 'India (CBSE and ISC)', '["row:IN|percentage|below|CBSE and ISC=India \\(CBSE and ISC\\)(?: %)?","row:IN|percentage|below|HSC=India \\(HSC\\)(?: %)?"]'::jsonb, 'India \(CBSE and ISC\)(?: %)?\n+[ ]*([0-9]{2}(?:\.[0-9]+)?[ ]*%?)(?=\n|$)')) v(pid, label, rule, rx) loop
    perform security.reader_rule_set_v1('provider', p.pid, 'aer', 'course_country_rows', p.rule, 's2269 rolled-back proof');
    v_ids := array(select g.course_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id = g.evidence_id
                    where c.provider_id = p.pid and g.status = 'bound' and exists (select 1 from pipeline.reader_job_results x where x.evidence_id = e.id and x.evidence_sha256 = e.content_hash
                          and x.route = 'page_text_v1' and x.status = 'ok' and strpos(x.output ->> 'text', p.label) > 0) order by g.course_id);
    -- no signed answer yet: every course that passes the page checks is held, and the writer writes nothing
    r := security.admit_now_country_rows_v1(v_ids[1:10], 's2269 rolled-back proof', false);
    if (r ->> 'admitted')::int <> 0 or r -> 'counts' ? 'ROW_VERIFIED' or coalesce((r -> 'counts' ->> 'NO_SIGNED_READING')::int, 0) = 0 then raise exception 's2269 (A): with no signed answer %', r -> 'counts'; end if;
    v_stored := 0;
    for u in select z.* from security.untether_op_cases_v1('course_country_rows', p.pid) z where z.intake_id = any (v_ids[1:60]) loop
      select array_agg(distinct btrim(m[1])) into v_m from regexp_matches(u.printed, p.rx, 'g') m;
      if coalesce(cardinality(v_m), 0) <> 1 then continue; end if;
      v_k := regexp_instr(u.printed, p.rx); v_g := regexp_substr(u.printed, p.rx);
      v_ans := jsonb_build_object('op', 'course_country_rows', 'ok', true, 'build', v_build, 'signature', repeat('ab', 32), 'unbacked_values', '[]'::jsonb, 'evidence_sha256', u.ref ->> 'copy',
        'request', jsonb_build_object('evidence_id', u.evidence_id), 'spans', jsonb_build_array(jsonb_build_object('id', 'r0', 'start', v_k - 1, 'end', v_k - 1 + length(v_g), 'text', v_g)),
        'result', jsonb_build_object('hold', null, 'course', u.intake_id, 'year', null, 'codes', '[]'::jsonb, 'rows', jsonb_build_array(jsonb_build_object('country', 'IN', 'scale', 'percentage', 'qualification', p.label,
                    'hold', null, 'times', 1, 'mark', v_m[1], 'value', (regexp_match(v_m[1], '[0-9.]+'))[1]::numeric, 'percent', strpos(v_m[1], '%') > 0, 'span', 'r0'))));
      -- (D) two answers are wrong from the start: the fifth names a place where its words do not stand, the sixth is a hold
      v_ans := case v_stored when 4 then jsonb_set(v_ans, '{spans,0,start}', to_jsonb(v_k)) when 5 then jsonb_set(v_ans, '{result}', '{"hold":"YEAR_NOT_PRINTED"}') else v_ans end;
      r := public.svc_untether_op_answer_store_v1('course_country_rows', u.evidence_id, u.ref, v_ans, 's2269 test');
      if (r ->> 'stored')::boolean is distinct from true and r ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2269 (B): the store refused a stand-in answer: %', r; end if;
      v_stored := v_stored + 1;
      exit when clock_timestamp() - t0 > interval '80 seconds';
    end loop;
    v_cnt := '{}'::jsonb; v_take := '{}'; v_pick := '{}'; v_bad := 0; v_co := 0;
    for i in 0 .. (least(cardinality(v_ids), 60) - 1) / 10 loop
      exit when clock_timestamp() - t0 > interval '80 seconds';
      v_part := v_ids[i * 10 + 1 : i * 10 + 10]; v_co := v_co + cardinality(v_part);
      for q in select z.* from security.admit_now_country_rows_proofs_v1(v_part) z loop
        v_cnt := jsonb_set(v_cnt, array[q.reason], to_jsonb(coalesce((v_cnt ->> q.reason)::int, 0) + 1));
        if q.reason = 'ROW_VERIFIED' then
          select x.output ->> 'text' into v_tx from pipeline.reader_job_results x where x.evidence_id = q.evidence_id and x.job_id = q.job_id and x.route = 'page_text_v1' limit 1;
          if substr(v_tx, q.start_at, length(q.quote)) is distinct from q.quote or strpos(q.quote, q.mark) = 0 then v_bad := v_bad + 1; end if;
          if not q.course_id = any (v_take) then v_take := v_take || q.course_id; end if;
        end if;
      end loop;
    end loop;
    if v_bad > 0 then raise exception 's2269 (B): % quotes are not the page text', v_bad; end if;
    v_out := v_out || format(' | %s: %s of %s pages judged %s, %s courses verified', (select left(z.display_name, 22) from catalogue.providers z where z.id = p.pid), v_co, cardinality(v_ids), v_cnt, cardinality(v_take));
    v_f1 := v_f1 + coalesce((v_cnt ->> 'SIGNED_READING_NOT_ON_COPY')::int, 0); v_f2 := v_f2 + coalesce((v_cnt ->> 'YEAR_NOT_PRINTED')::int, 0);
    v_pick := v_take[1:4]; if coalesce(cardinality(v_pick), 0) = 0 then raise exception 's2269 (B): no course verified%', v_out; end if;
    select count(*) into v_c0 from catalogue.provider_entry_matrix; select coalesce(max(id), 0) into v_max from pipeline.admin_control_events;
    r := security.admit_now_country_rows_v1(v_pick, 's2269 rolled-back proof');
    if (select count(*) from catalogue.provider_entry_matrix) <> v_c0 or (r ->> 'admitted')::int <> 0 or not (r ->> 'preview')::boolean then raise exception 's2269 (C): the preview wrote: %', r; end if;
    v_n := (r -> 'counts' ->> 'ROW_VERIFIED')::int;
    r := security.admit_now_country_rows_v1(v_pick, 's2269 rolled-back proof', false);
    select count(*) into v_c1 from catalogue.provider_entry_matrix;
    if (r ->> 'admitted')::int <> v_n or v_c1 - v_c0 <> v_n then raise exception 's2269 (C): % verified, answer % (% new rows)', v_n, r, v_c1 - v_c0; end if;
    if (select count(*) from pipeline.admin_control_events e join catalogue.provider_entry_matrix m on m.id::text = e.target where e.id > v_max and e.action = 'course_country_row_insert' and m.status = 'active'
          and m.course_id = any (v_pick) and m.matrix_kind = 'course_minimum' and e.detail -> 'after' ->> 'quote' = m.quote and e.detail ->> 'reversible' = 'true') <> v_n then raise exception 's2269 (C): the receipts do not match the rows'; end if;
    v_out := v_out || format(', %s stand-in answers, wrote %s rows on %s courses, feeds %s', v_stored, v_n, r ->> 'courses', r -> 'feeds');
    if (r #>> '{feeds,website,showing}')::int is distinct from v_n or (r #>> '{feeds,zoho,showing}')::int is distinct from v_n then raise exception 's2269 (C): the feeds: %', r -> 'feeds'; end if;
    r := security.admit_now_country_rows_v1(v_pick, 's2269 rolled-back proof', false);
    if (r ->> 'admitted')::int <> 0 or (r -> 'counts' ->> 'ALREADY')::int is distinct from v_n then raise exception 's2269 (C): the second run: %', r; end if;
    select m.id, m.course_id into v_row, v_course from catalogue.provider_entry_matrix m where m.course_id = v_pick[1] and m.status = 'active' and m.provenance ->> 'contract' = 's2269' order by m.id limit 1;
    -- one route a course: a read of the older route that proposes other words for the same course and country is left out by the machine and refused on approval; without the live
    -- own row it is not
    select s.id into v_src from pipeline.entry_matrix_sources s where s.provider_id = p.pid order by s.id limit 1;
    if v_src is not null then
      insert into pipeline.entry_matrix_runs (provider_id, source_id, content_hash, state, rows_admitted, result) values (p.pid, v_src, repeat('9', 64), 'done', 1, '{}') returning id into v_run;
      insert into catalogue.provider_entry_matrix (provider_id, course_id, course_label, matrix_kind, level_label, study_level_id, country_id, country_code, qualification_name, min_grade, min_value, grade_scale, conditions,
                                                   quote, source_url, source_id, evidence_id, content_hash, run_id, confidence, status, provenance)
      select m.provider_id, m.course_id, m.course_label, 'course_minimum', m.level_label, m.study_level_id, m.country_id, m.country_code, 's2269 other words', '61%', 61, 'percentage', '{}', 's2269 other words | 61%', m.source_url,
             v_src, m.evidence_id, m.content_hash, v_run, 1, 'proposed', '{"reader":"s2269 test"}' from catalogue.provider_entry_matrix m where m.id = v_row;
      if (security.aer_matrix_machine_exclusions_v1(v_run) #>> '{by_rule,course_own_row_live}')::int is distinct from 1 then raise exception 's2269 (C): the machine does not leave the other route''s row out: %', security.aer_matrix_machine_exclusions_v1(v_run) -> 'by_rule'; end if;
      begin
        perform security.entry_matrix_review_apply_v1(null, 'approve', '{}', 's2269 rolled-back proof', v_run); raise exception 's2269 (C): the other route''s row was approved beside the course''s own';
      exception when unique_violation then if sqlerrm not like 'Held (COURSE_OWN_ROW_LIVE)%' then raise; end if; end;
      v_fenced := v_fenced + 1;
    end if;
    r := security.entry_matrix_row_withdraw_v1(array[v_row], 's2269 rolled-back proof', 's2269 test', null, null);
    if v_src is not null and security.aer_matrix_machine_exclusions_v1(v_run) #> '{by_rule,course_own_row_live}' is not null
       and not exists (select 1 from catalogue.provider_entry_matrix m join catalogue.provider_entry_matrix w on w.id = v_row where m.course_id = w.course_id and m.country_code = w.country_code and m.status = 'active' and m.provenance ->> 'contract' = 's2269') then
      raise exception 's2269 (C): the row is left out although no own row is live'; end if;
    if (r ->> 'withdrawn')::int is distinct from 1 then raise exception 's2269 (C): the reverse: %', r; end if;
    r := security.admit_now_country_rows_v1(array[v_course], 's2269 rolled-back proof', false);
    if (r -> 'counts' ->> 'WITHDRAWN_BEFORE')::int is distinct from 1 or (r ->> 'admitted')::int <> 0 then raise exception 's2269 (C): after the reverse: %', r; end if;
    -- (D) a changed rule: the stored answers no longer count
    if cardinality(v_take) > 1 then
      perform security.reader_rule_set_v1('provider', p.pid, 'aer', 'course_country_rows', p.rule || '["note=never printed"]'::jsonb, 's2269 rolled-back proof');
      r := security.admit_now_country_rows_v1(array[v_take[2]], 's2269 rolled-back proof', false);
      if r -> 'counts' is distinct from '{"NO_SIGNED_READING": 1}'::jsonb then raise exception 's2269 (D): a changed rule: %', r -> 'counts'; end if;
    end if;
  end loop;
  -- (E)
  if has_function_privilege('anon', 'security.admit_now_country_rows_v1(uuid[], text, boolean)', 'execute') or has_function_privilege('authenticated', 'security.admit_now_country_rows_proofs_v1(uuid[])', 'execute') then
    raise exception 's2269 (E): open to a signed-in or public role'; end if;
  begin perform security.admit_now_country_rows_v1(v_ids[1:1], 'x'); raise exception 's2269 (E): a short reason was taken'; exception when others then if sqlerrm not like 'INVALID_INPUT%' then raise; end if; end;
  begin perform security.admit_now_country_rows_v1(array(select gen_random_uuid() from generate_series(1, 1000)), 's2269 rolled-back proof'); raise exception 's2269 (E): too many courses were taken';
  exception when others then if sqlerrm not like 'INVALID_INPUT%' then raise; end if; end;
  if v_f1 = 0 or v_f2 = 0 then raise exception 's2269 (D): the wrong answers were not held: % %', v_f1, v_f2; end if;
  if v_fenced = 0 then raise exception 's2269 (C): the fence between the two routes was not seen'; end if;
  raise exception 'CF-DBTEST-PASSED s2269%; % s', v_out, round(extract(epoch from clock_timestamp() - t0));
end $t$;
