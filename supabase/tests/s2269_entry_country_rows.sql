-- Guards: CF-247 s2269 Entry-CountryRowsOnCoursePage (COORD-S1 release 439 section 4). Run after its migration in one transaction, then rolled back.
-- Universities, labels and wording are test data of this file only; the migration names none. The rule values set here are rolled back.
--   (A) the locator on invented texts: mark below and beside; two marks for one label, half a number, a word, a range, a wrong sign or scale, a year not
--       printed or printed twice, and lines that do not fit the format are each held by name;
--   (B) the rule check refuses a bad value; with no value every course is held RULE_NOT_SET;
--   (C) the proofs on every bound page of three universities whose pages print the label (counts by outcome); each verified quote is the page text's own span, and
--       each of the three verifies at least one course;
--   (D) the preview writes nothing; the writer adds exactly the verified rows, one receipt each, and the entry answer for the country gives them; no other table
--       row changes; a second run writes nothing (ALREADY); the reverse withdraws one row, after which the same copy is held WITHDRAWN_FROM_THIS_COPY;
--   (E) the functions are closed to anon and authenticated; a short reason and too many courses are refused.
-- Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  t0 timestamptz := clock_timestamp(); q record; r jsonb; v_n int; v_out text := ''; v_ids uuid[]; v_take uuid[]; v_pick uuid[]; v_c0 bigint; v_c1 bigint; v_max bigint; v_cnt jsonb; p record; v_err text; v_row uuid; v_course uuid; v_bad int;
  v_tx text; v_co int; v_all jsonb := '{}'::jsonb; v_part uuid[]; i int;
begin
  -- (A)
  for q in select c.* from (values
('below',E'x\nLabel A\n\n 60 %\n','["row:AA|percentage|below|A=Label A"]'::jsonb,'60 %'),
 ('two same',E'Label A\n60\nLabel A\n60%','["row:AA|percentage|below|A=Label A"]','60'),
 ('two marks',E'Label A\n60\nLabel A\n61','["row:AA|percentage|below|A=Label A"]','TWO_MARKS_FOR_ONE_LABEL'),
 ('note aside',E'Label A\n60\nLabel A\nHow it is worked out','["row:AA|percentage|below|A=Label A","note=How it is .*"]','60'),
 ('note only',E'Label A\nHow it is worked out','["row:AA|percentage|below|A=Label A","note=How it is .*"]','LABEL_NOT_PRINTED'),
 ('not a note',E'Label A\n60\nLabel A\nMust be complete','["row:AA|percentage|below|A=Label A","note=How it is .*"]','MARK_NOT_READ'),
 ('last line',E'Label A','["row:AA|percentage|below|A=Label A"]','MARK_NOT_READ'),
 ('words',E'Label A\nPass','["row:AA|percentage|below|A=Label A"]','MARK_NOT_READ'),
 ('range',E'Label A\n60-70%','["row:AA|percentage|below|A=Label A"]','MARK_NOT_READ'),
 ('101',E'Label A\n101','["row:AA|percentage|below|A=Label A"]','MARK_OUT_OF_RANGE'),
 ('sign',E'Label A\n60%','["row:AA|points|below|A=Label A"]','SCALE_DIFFERS'),
 ('points',E'Label A\n320','["row:AA|points|below|A=Label A"]','320'),
 ('part line',E'About Label A here\n60','["row:AA|percentage|below|A=Label A"]','LABEL_NOT_PRINTED'),
 ('cut',E'Label A avg 60.50%','["row:AA|percentage|beside|A=Label A.*?avg ([0-9.]+%?)"]','MARK_CUT'),
 ('sign outside',E'Label A avg 60 %','["row:AA|percentage|beside|A=Label A avg ([0-9]+)"]','MARK_CUT'),
 ('front cut',E'Label A avg 60%','["row:AA|percentage|beside|A=Label A avg .(.%)"]','MARK_CUT'),
 ('one line two',E'Label A 60% then Label A 70%','["row:AA|percentage|beside|A=Label A ([0-9]+%)"]','TWO_MARKS_FOR_ONE_LABEL'),
 ('sentence end',E'Label A of 60. Then','["row:AA|percentage|beside|A=Label A of ([0-9]+)"]','60'),
 ('year ok',E'2027 entry\nLabel A\n60','["row:AA|percentage|below|A=Label A","year=([0-9]{4}) entry"]','60'),
 ('year none',E'Label A\n60','["row:AA|percentage|below|A=Label A","year=([0-9]{4}) entry"]','YEAR_NOT_PRINTED'),
 ('year two',E'2027 entry\n2026 entry\nLabel A\n60','["row:AA|percentage|below|A=Label A","year=([0-9]{4}) entry"]','YEAR_AMBIGUOUS'),
 ('bad cc',E'x','["row:aa|percentage|below|A=Label A"]','RULE_NOT_VALID'),('bad re',E'x','["row:AA|percentage|below|A=(Label"]','RULE_NOT_VALID'),
 ('no group',E'x','["row:AA|percentage|beside|A=Label"]','RULE_NOT_VALID'),('empty','x','[]','RULE_NOT_VALID'),('no text','','["row:AA|percentage|below|A=Label A"]','NO_TEXT')
  ) c(n, t, r, want) loop
    r := security.entry_country_rows_locate_v1(q.t, q.r::jsonb);
    if coalesce(r ->> 'hold', r -> 'rows' -> 0 ->> 'hold', r -> 'rows' -> 0 ->> 'mark') is distinct from q.want then raise exception 's2269 (A) %: % (wanted %)', q.n, r, q.want; end if;
  end loop;
  -- (B)
  begin
    perform security.reader_rule_set_v1('provider', '543b87b8-f0dd-4bc7-80d6-76252cfaabec', 'aer', 'course_country_rows', '["row:AA|percentage|under|A=Label"]'::jsonb, 's2269 rolled-back proof');
    raise exception 's2269 (B): a bad value was taken';
  exception when others then if sqlerrm like 's2269%' then raise; end if; if strpos(sqlerrm, 'the place is below or beside') = 0 then raise exception 's2269 (B): %', sqlerrm; end if; end;
  select count(*) into v_n from security.admit_now_country_rows_proofs_v1(array(select c.id from catalogue.courses c where c.provider_id = '543b87b8-f0dd-4bc7-80d6-76252cfaabec' and c.lifecycle_status = 'active' order by c.id limit 5)) z where z.reason <> 'RULE_NOT_SET';
  if v_n <> 0 then raise exception 's2269 (B): a course without the rule was not held'; end if;
  -- (C) and (D)
  for p in select * from (values
      ('543b87b8-f0dd-4bc7-80d6-76252cfaabec'::uuid, 'All India Senior School Certificate Examination', '["row:IN|percentage|below|All India Senior School Certificate Examination=All India Senior School Certificate Examination","row:IN|percentage|below|Indian School Certificate Examination=Indian School Certificate Examination","year=Entry Score - ([0-9]{4}) intake","note=Overall average of .*"]'::jsonb),
      ('2c4f515c-c146-4e90-ba8a-294130aa1f40'::uuid, 'All India Senior School Certificate', '["row:IN|percentage|beside|All India Senior School Certificate (CBSE)=All India Senior School Certificate[^\\n]{0,80}\\(CBSE\\) with an overall average of ([0-9.]+%?)"]'::jsonb),
      ('982fb12f-41ed-4358-9d1b-d7422b3089dd'::uuid, 'India (CBSE and ISC)', '["row:IN|percentage|below|CBSE and ISC=India \\(CBSE and ISC\\)(?: %)?","row:IN|percentage|below|HSC=India \\(HSC\\)(?: %)?"]'::jsonb)) v(pid, label, rule) loop
    perform security.reader_rule_set_v1('provider', p.pid, 'aer', 'course_country_rows', p.rule, 's2269 rolled-back proof');
    v_ids := array(select g.course_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id = g.evidence_id
                    where c.provider_id = p.pid and g.status = 'bound' and exists (select 1 from pipeline.reader_job_results x where x.evidence_id = e.id and x.evidence_sha256 = e.content_hash
                          and x.route = 'page_text_v1' and x.status = 'ok' and strpos(x.output ->> 'text', p.label) > 0) order by g.course_id);
    v_cnt := '{}'::jsonb; v_take := '{}'; v_pick := '{}'; v_bad := 0; v_co := 0;
    for i in 0 .. (cardinality(v_ids) - 1) / 10 loop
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
    if v_bad > 0 then raise exception 's2269 (C): % quotes are not the page text', v_bad; end if;
    v_out := v_out || format(' | %s: %s of %s pages judged %s, %s courses verified', (select left(z.display_name, 22) from catalogue.providers z where z.id = p.pid), v_co, cardinality(v_ids), v_cnt, cardinality(v_take));
    v_pick := v_take[1:4]; if coalesce(cardinality(v_pick), 0) = 0 then raise exception 's2269 (C): no course verified%', v_out; end if;
    select count(*) into v_c0 from catalogue.provider_entry_matrix; select coalesce(max(id), 0) into v_max from pipeline.admin_control_events;
    r := security.admit_now_country_rows_v1(v_pick, 's2269 rolled-back proof');
    if (select count(*) from catalogue.provider_entry_matrix) <> v_c0 or (r ->> 'admitted')::int <> 0 or not (r ->> 'preview')::boolean then raise exception 's2269 (D): the preview wrote: %', r; end if;
    v_n := (r -> 'counts' ->> 'ROW_VERIFIED')::int;
    r := security.admit_now_country_rows_v1(v_pick, 's2269 rolled-back proof', false);
    select count(*) into v_c1 from catalogue.provider_entry_matrix;
    if (r ->> 'admitted')::int <> v_n or v_c1 - v_c0 <> v_n then raise exception 's2269 (D): % verified, answer % (% new rows)', v_n, r, v_c1 - v_c0; end if;
    if (select count(*) from pipeline.admin_control_events e join catalogue.provider_entry_matrix m on m.id::text = e.target where e.id > v_max and e.action = 'course_country_row_insert' and m.status = 'active'
          and m.course_id = any (v_pick) and m.matrix_kind = 'course_minimum' and e.detail -> 'after' ->> 'quote' = m.quote and e.detail ->> 'reversible' = 'true') <> v_n then raise exception 's2269 (D): the receipts do not match the rows'; end if;
    v_out := v_out || format(', wrote %s rows on %s courses, website %s', v_n, r ->> 'courses', r -> 'website_v3');
    r := security.admit_now_country_rows_v1(v_pick, 's2269 rolled-back proof', false);
    if (r ->> 'admitted')::int <> 0 or (r -> 'counts' ->> 'ALREADY')::int is distinct from v_n then raise exception 's2269 (D): the second run: %', r; end if;
    select m.id, m.course_id into v_row, v_course from catalogue.provider_entry_matrix m where m.course_id = v_pick[1] and m.status = 'active' and m.provenance ->> 'contract' = 's2269' order by m.id limit 1;
    r := security.entry_matrix_row_withdraw_v1(array[v_row], 's2269 rolled-back proof', 's2269 test', null, null);
    if (r ->> 'withdrawn')::int is distinct from 1 then raise exception 's2269 (D): the reverse: %', r; end if;
    r := security.admit_now_country_rows_v1(array[v_course], 's2269 rolled-back proof', false);
    if (r -> 'counts' ->> 'WITHDRAWN_FROM_THIS_COPY')::int is distinct from 1 or (r ->> 'admitted')::int <> 0 then raise exception 's2269 (D): after the reverse: %', r; end if;
  end loop;
  -- (E)
  if has_function_privilege('anon', 'security.admit_now_country_rows_v1(uuid[], text, boolean)', 'execute') or has_function_privilege('authenticated', 'security.admit_now_country_rows_proofs_v1(uuid[])', 'execute') then
    raise exception 's2269 (E): open to a signed-in or public role'; end if;
  begin perform security.admit_now_country_rows_v1(v_ids[1:1], 'x'); raise exception 's2269 (E): a short reason was taken'; exception when others then if sqlerrm not like 'INVALID_INPUT%' then raise; end if; end;
  begin perform security.admit_now_country_rows_v1(array(select gen_random_uuid() from generate_series(1, 1000)), 's2269 rolled-back proof'); raise exception 's2269 (E): too many courses were taken';
  exception when others then if sqlerrm not like 'INVALID_INPUT%' then raise; end if; end;
  raise exception 'CF-DBTEST-PASSED s2269%; % s', v_out, round(extract(epoch from clock_timestamp() - t0));
end $t$;
