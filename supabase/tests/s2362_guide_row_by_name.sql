-- Guards: CF-247 s2362 Guide-OneRowByName (COORD-S1 release 648 section 1). Run after its migration in one transaction, then rolled back.
-- Universities, addresses and patterns are test data of this file only; the migration names none. The rule values set here are rolled back.
--   (A) off: without a rule every course is held RULE_NOT_SET and nothing is written; bad rules are refused;
--   (B) starts: the rows of two courses in the stored matrix; every active course of that university has one outcome; no start without a calendar date;
--   (C) preview writes nothing; the writer adds the verified starts, one receipt each, both feeds show them; a second run writes nothing; three starts without a date get it on the same rows, and are put back exactly; the put back withdraws one, which then stays held;
--   (D) refusals by changed rules: a list cut short, a row that spans two courses, a machine's rendering of a PDF, words the document does not print, a missing document;
--   (E) marks: four diplomas verified and written, shown on both feeds, the one with a condition of its own beside it; another level, a wrong level and a wrong qualification are held;
--       the edition: another reporting year, words not on the copy (starts and marks); the note: on the row and on both feeds, not printed once, not a sentence;
--   (F) closed to anon and authenticated; a short reason, no courses and an unknown part are refused.
-- Ends with CF-DBTEST-PASSED and the counts. No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  a uuid := 'f34fae5e-b5b9-4c82-a6ca-44bf0803020e'; b uuid := 'f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6'; f uuid := '0a42da16-8df1-4439-a929-4dfdd04b6d83';
  nur uuid; pit uuid; fil uuid; v_old jsonb; r jsonb; v_c0 bigint; v_c1 bigint; v_n int; v_out text := ''; v_cnt jsonb; v_ids uuid[]; v_rec bigint; q record; v_rule jsonb; dip uuid[]; own uuid; uni uuid; v_t text; v_why text;
  adr text := 'address=/International-Admissions-Matrix\.pdf$'; intl text := 'international=International Admissions Matrix'; yr text := security.d74_reporting_year_v1()::text; ed text := 'edition:' || security.d74_reporting_year_v1() || '=International Admissions Matrix - V27112026';
  row1 text := 'row=((?:(?:Mar|July|Nov)[*‡]*[,\s]*)+)(?:min\s)?[0-9]+[*+]*\s{code}'; row2 text := 'row=((?:(?:Mar|July|Nov)[*‡]*[,\s]*)+){code}';
  madr text := 'address=/country-specific-academic-requirements\?v=[0-9a-f]+$'; mint text := 'international=CQUniversity International\s+Admissions team';
  mrow text := '=Nepal Higher Secondary Education\s+Board Examination/National\s+Examinations Board\s+Satisfactory completion with an overall grade\s+point ([0-9.]+) \(on a 4-point scale\)';
  -- the table prints no edition of its own; these dated words only stand in for one here. Which words may do so for this university is S1-Acceptance's to say when a rule is set
  med text := 'edition:' || security.d74_reporting_year_v1() || '=based on the 2025 College Entrance Examination';
  note text := 'note=The information below provides a general guide\M(?:[^.]|\.(?!\s))*\.\s+Please note that entry requirements may vary\M[^.]*\.';
  qual text := 'Nepal - Higher Secondary Education Board Examination/National Examinations Board';
begin
  select c.id into nur from catalogue.courses c where c.provider_id = a and c.course_code = '010599C'; select c.id into pit from catalogue.courses c where c.provider_id = a and c.course_code = '107952G';
  dip := array(select c.id from catalogue.courses c where c.provider_id = b and c.course_code in ('0100158', '075040E', '084541J') order by c.course_code);
  select c.id into own from catalogue.courses c where c.provider_id = b and c.course_code = '063667B';
  select c.id into uni from catalogue.courses c join ref.study_levels l on l.id = c.study_level_id where c.provider_id = b and c.lifecycle_status = 'active' and l.name = 'Bachelor' order by c.id limit 1;
  if nur is null or pit is null or cardinality(dip) <> 3 or own is null or uni is null then raise exception 's2362 setup: a course is missing'; end if;
  -- (A)
  select count(*) into v_c0 from catalogue.course_intakes;
  r := security.admit_now_guide_rows_v1(array[nur, pit], 'start', 's2362 rolled-back proof', false);
  if r -> 'counts' <> '{"RULE_NOT_SET": 2}'::jsonb then raise exception 's2362 (A): off, starts %', r -> 'counts'; end if;
  r := security.admit_now_guide_rows_v1(dip, 'mark', 's2362 rolled-back proof', false);
  if r -> 'counts' <> '{"RULE_NOT_SET": 3}'::jsonb then raise exception 's2362 (A): off, marks %', r -> 'counts'; end if;
  for q in select * from (values ('intakes', 'guide_row_starts', jsonb_build_array(adr, intl, ed, 'row=(Mar|July)'), 'names {code} or {title}'), ('intakes', 'guide_row_starts', jsonb_build_array(adr, intl, ed, 'row=Mar {code}'), 'one capture group'),
                                ('intakes', 'guide_row_starts', jsonb_build_array(adr, ed, row1, row2), 'one international line'), ('intakes', 'guide_row_starts', jsonb_build_array(adr, intl, ed, 'row=((Mar) {code}'), 'not valid'),
                                ('aer', 'guide_row_marks', jsonb_build_array(madr, mint, med, note, 'row:NP|gpa|Diploma=x ([0-9])'), 'country|scale|level|qualification'), ('aer', 'guide_row_marks', jsonb_build_array(madr, mint, med, note, 'row:NP|marks|Diploma|Q=x ([0-9])'), 'the scale is'),
                                ('intakes', 'guide_row_starts', jsonb_build_array(adr, intl, row1, row2), 'one edition line is needed'), ('intakes', 'guide_row_starts', jsonb_build_array(adr, intl, 'edition=V27112026', row1), 'the part is'),
                                ('intakes', 'guide_row_starts', jsonb_build_array(adr, intl, ed, ed || ' ', row1), 'one edition line'), ('aer', 'guide_row_marks', jsonb_build_array(madr, mint, note, 'row:NP|gpa|Diploma|' || qual || mrow), 'at least 5'),
                                ('aer', 'guide_row_marks', jsonb_build_array(madr, mint, note, 'row:NP|gpa|Diploma|' || qual || mrow, 'row:NP|gpa|Bachelor|' || qual || mrow), 'one edition line is needed'),
                                ('aer', 'guide_row_marks', jsonb_build_array(madr, mint, med, 'row:NP|gpa|Diploma|' || qual || mrow, 'row:NP|gpa|Bachelor|' || qual || mrow), 'one note line is needed')) z(fld, ky, val, says) loop
    v_why := null;
    begin perform security.reader_rule_set_v1('provider', a, q.fld, q.ky, q.val, 's2362 rolled-back proof'); exception when others then v_why := sqlerrm; end;
    if strpos(coalesce(v_why, ''), q.says) = 0 then raise exception 's2362 (A): a bad rule: expected "%", got "%"', q.says, coalesce(v_why, 'it was taken'); end if;
  end loop;
  -- (B)
  perform security.reader_rule_set_v1('provider', a, 'intakes', 'guide_row_starts', jsonb_build_array(adr, intl, ed, row1, row2), 's2362 rolled-back proof');
  select string_agg(coalesce(z.start_date::text, z.intake_label) || ':' || z.reason, ' ' order by z.start_month) into v_t from security.guide_row_start_proofs_v1(array[nur]) z;
  if v_t is distinct from '2027-03-01:ROW_VERIFIED July:START_HAS_A_NOTE' then raise exception 's2362 (B): the first course gives %', v_t; end if;
  select string_agg(coalesce(z.start_date::text, z.intake_label) || ':' || z.reason, ' ' order by z.start_month) into v_t from security.guide_row_start_proofs_v1(array[pit]) z;
  if v_t is distinct from '2027-03-01:ROW_VERIFIED 2027-07-12:ROW_VERIFIED' then raise exception 's2362 (B): the second course gives %', v_t; end if;
  v_ids := array(select c.id from catalogue.courses c where c.provider_id = a and c.lifecycle_status = 'active');
  select jsonb_object_agg(z.reason, z.n) into v_cnt from (select y.reason, count(*) n from security.guide_row_start_proofs_v1(v_ids) y group by 1) z;
  select count(*) into v_n from security.guide_row_start_proofs_v1(v_ids) y join pipeline.reader_job_results t on t.job_id = y.reading and t.route = 'page_text_v1' and t.evidence_sha256 = y.detail ->> 'sha'
   where y.reason = 'ROW_VERIFIED' and (y.start_date is null or substr(t.output ->> 'text', y.start_at, length(y.quote)) is distinct from y.quote or strpos(y.quote, (select c.course_code from catalogue.courses c where c.id = y.course_id)) = 0);
  if v_n <> 0 then raise exception 's2362 (B): % verified rows do not stand on the copy', v_n; end if;
  if (select count(distinct y.course_id) from security.guide_row_start_proofs_v1(v_ids) y) <> cardinality(v_ids) then raise exception 's2362 (B): a course has no outcome'; end if;
  v_out := v_out || ' starts ' || v_cnt::text;
  -- (C)
  r := security.admit_now_guide_rows_v1(array[nur, pit], 'start', 's2362 rolled-back proof');
  select count(*) into v_c1 from catalogue.course_intakes;
  if v_c1 <> v_c0 or (r ->> 'admitted')::int <> 0 or (r #>> '{counts,ROW_VERIFIED}')::int <> 3 then raise exception 's2362 (C): the preview gives % and % rows', r -> 'counts', v_c1 - v_c0; end if;
  r := security.admit_now_guide_rows_v1(array[nur, pit], 'start', 's2362 rolled-back proof', false);
  select count(*) into v_c1 from catalogue.course_intakes;
  if v_c1 <> v_c0 + 3 or r -> 'counts' <> '{"ADMITTED": 3, "START_HAS_A_NOTE": 1}'::jsonb then raise exception 's2362 (C): the writer gives %, % rows added: %', r -> 'counts', v_c1 - v_c0, left(r::text, 900); end if;
  if exists (select 1 from jsonb_array_elements(r -> 'rows') z where z ->> 'outcome' = 'ADMITTED' and security.intake_readback_v1((z ->> 'row_id')::uuid) ->> 'class' is distinct from 'showing') then raise exception 's2362 (C): a start does not show'; end if;
  if (select count(*) from pipeline.admin_control_events e where e.action = 'guide_row_start_insert' and e.id in (select (z ->> 'receipt_id')::bigint from jsonb_array_elements(r -> 'rows') z where z ? 'receipt_id')) <> 3 then raise exception 's2362 (C): not one receipt a row'; end if;
  v_rec := (select (z ->> 'receipt_id')::bigint from jsonb_array_elements(r -> 'rows') z where z ->> 'course_id' = pit::text and z ->> 'month' = '7');
  r := security.admit_now_guide_rows_v1(array[nur, pit], 'start', 's2362 rolled-back proof', false);
  if r -> 'counts' <> '{"ALREADY": 3, "START_HAS_A_NOTE": 1}'::jsonb then raise exception 's2362 (C): a second run gives %', r -> 'counts'; end if;
  r := security.guide_row_start_put_back_v1(v_rec, 's2362 rolled-back proof');
  if (r ->> 'put_back')::boolean is distinct from true then raise exception 's2362 (C): the put back gives %', r; end if;
  if (security.guide_row_start_put_back_v1(v_rec, 's2362 rolled-back proof') ->> 'why') is distinct from 'NOT_ACTIVE' then raise exception 's2362 (C): put back twice'; end if;
  r := security.admit_now_guide_rows_v1(array[pit], 'start', 's2362 rolled-back proof', false);
  if r -> 'counts' <> '{"ALREADY": 1, "WITHDRAWN_BEFORE": 1}'::jsonb then raise exception 's2362 (C): after the put back %', r -> 'counts'; end if;
  -- a start that stands without its date gets the date, on the same row; the way back takes only the date away again
  select c.id into fil from catalogue.courses c where c.provider_id = a and c.course_code = '117249C';
  select jsonb_object_agg(i.id, to_jsonb(i)) into v_old from catalogue.course_intakes i where i.course_id = fil and i.status = 'active';
  if (select count(*) from jsonb_each(v_old) z where z.value ->> 'start_date' is null) <> 3 then raise exception 's2362 setup: three starts without a date are needed, %', left(v_old::text, 500); end if;
  r := security.admit_now_guide_rows_v1(array[fil], 'start', 's2362 rolled-back proof', false);
  if r -> 'counts' <> '{"ADMITTED": 3}'::jsonb or (select count(*) from catalogue.course_intakes i where i.course_id = fil and i.status = 'active' and i.start_date in ('2027-03-01', '2027-07-12', '2027-11-15') and v_old ? i.id::text) <> 3
     or (select count(*) from catalogue.course_intakes i where i.course_id = fil and i.status = 'active') <> 3 then raise exception 's2362 (C): the fill gives %: %', r -> 'counts', left(r::text, 900); end if;
  for q in select (z ->> 'receipt_id')::bigint rc from jsonb_array_elements(r -> 'rows') z loop
    if (security.guide_row_start_put_back_v1(q.rc, 's2362 rolled-back proof') ->> 'put_back')::boolean is distinct from true then raise exception 's2362 (C): a fill is not put back'; end if;
  end loop;
  if (select jsonb_object_agg(i.id, to_jsonb(i)) from catalogue.course_intakes i where i.course_id = fil and i.status = 'active') is distinct from v_old then raise exception 's2362 (C): the rows are not as they were'; end if;
  -- (D)
  for q in select * from (values
      (a, pit, jsonb_build_array(adr, intl, ed, 'row=(Mar|July)[,\s]*{code}'), 'START_LIST_NOT_WHOLE'),
      (a, pit, jsonb_build_array(adr, intl, ed, 'row=(Mar)[,\s]*July\s*{code}'), 'START_LIST_NOT_WHOLE'),
      (a, nur, jsonb_build_array(adr, intl, ed, 'row=012006F.*(Mar,\s+July)[*]\s[0-9]+\s{code}'), 'ROW_HOLDS_ANOTHER_CODE'),
      (a, pit, jsonb_build_array(adr, intl, ed, 'row=(Information\s+Technology\s+PM Mar, July )(?={code})'), 'START_WORDS_NOT_READ'),
      (a, pit, jsonb_build_array(adr, 'international=For students from abroad only', ed, row1, row2), 'INTERNATIONAL_NOT_PRINTED'),
      -- the year: a rule of another reporting year, and words of another edition than the copy shows
      (a, pit, jsonb_build_array(adr, intl, 'edition:' || (yr::int - 1) || '=International Admissions Matrix - V27112026', row1, row2), 'GUIDE_EDITION_ANOTHER_YEAR'),
      (a, pit, jsonb_build_array(adr, intl, 'edition:' || (yr::int + 1) || '=International Admissions Matrix - V27112026', row1, row2), 'GUIDE_EDITION_ANOTHER_YEAR'),
      (a, pit, jsonb_build_array(adr, intl, 'edition:' || yr || '=International Admissions Matrix - V27112025', row1, row2), 'EDITION_NOT_PRINTED'),
      (a, pit, jsonb_build_array('address=/no-such-guide\.pdf$', intl, ed, row1), 'GUIDE_NOT_STORED'),
      (f, (select c.id from catalogue.courses c where c.provider_id = f and c.lifecycle_status = 'active' order by c.id limit 1), jsonb_build_array('address=/international-course-guide-2027\.pdf$', 'international=International', 'edition:' || yr || '=' || yr, 'row={title}\s+(Mar|Jul)'), 'GUIDE_COPY_IS_A_RENDERING')) z(pid, cid, val, says) loop
    perform security.reader_rule_set_v1('provider', q.pid, 'intakes', 'guide_row_starts', q.val, 's2362 rolled-back proof');
    select string_agg(distinct z.reason, ' ') into v_t from security.guide_row_start_proofs_v1(array[q.cid]) z;
    if v_t is distinct from q.says then raise exception 's2362 (D): % expected, % given', q.says, v_t; end if;
  end loop;
  -- (E)
  perform security.reader_rule_set_v1('provider', b, 'aer', 'guide_row_marks', jsonb_build_array(madr, mint, med, note, 'row:NP|gpa|Diploma|' || qual || mrow), 's2362 rolled-back proof');
  select string_agg(coalesce(z.mark, '-') || ':' || z.reason, ' ' order by z.reason) into v_t from security.guide_row_mark_proofs_v1(dip || own || uni) z;
  if v_t is distinct from '-:NO_ROW_FOR_THIS_LEVEL 2.4:ROW_VERIFIED 2.4:ROW_VERIFIED 2.4:ROW_VERIFIED 2.4:ROW_VERIFIED' then raise exception 's2362 (E): the marks give %', v_t; end if;
  select count(*) into v_c0 from catalogue.provider_entry_matrix;
  r := security.admit_now_guide_rows_v1(dip || own || uni, 'mark', 's2362 rolled-back proof');
  select count(*) into v_c1 from catalogue.provider_entry_matrix;
  if v_c1 <> v_c0 or (r ->> 'admitted')::int <> 0 then raise exception 's2362 (E): the preview wrote'; end if;
  r := security.admit_now_guide_rows_v1(dip || own || uni, 'mark', 's2362 rolled-back proof', false);
  select count(*) into v_c1 from catalogue.provider_entry_matrix;
  if v_c1 <> v_c0 + 4 or r -> 'counts' <> '{"ADMITTED": 4, "NO_ROW_FOR_THIS_LEVEL": 1}'::jsonb then raise exception 's2362 (E): the writer gives % (% rows): %', r -> 'counts', v_c1 - v_c0, left(r::text, 900); end if;
  -- the university's own sentence stands with every mark, on the row and on both feeds
  if (select count(*) from catalogue.provider_entry_matrix p where p.course_id = any (dip || own) and p.status = 'active' and p.provenance ->> 'contract' = 's2362'
        and p.conditions ->> 'note' ~ '^The information below provides a general guide .* some courses may have higher academic requirements\.$') <> 4 then
    raise exception 's2362 (E): the note is %', (select string_agg(coalesce(p.conditions ->> 'note', '-'), ' | ') from catalogue.provider_entry_matrix p where p.course_id = any (dip || own) and p.provenance ->> 'contract' = 's2362'); end if;
  if strpos(public.website_v3_course((select c.stable_key from catalogue.courses c where c.id = own), 'NP')::text, 'some courses may have higher academic requirements') = 0
     or strpos(public.zoho_v3_course((select c.stable_key from catalogue.courses c where c.id = own), 'NP')::text, 'some courses may have higher academic requirements') = 0 then raise exception 's2362 (E): a feed does not show the note'; end if;
  if security.entry_resolve_v3(dip[1], 'NP') #>> '{rows,0,min_grade}' is distinct from '2.4' then raise exception 's2362 (E): the answer is %', left(security.entry_resolve_v3(dip[1], 'NP')::text, 600); end if;
  if security.entry_resolve_v3(own, 'NP') #>> '{rows,0,min_grade}' is distinct from '2.4' or strpos(security.entry_resolve_v3(own, 'NP')::text, 'subject_prerequisite') = 0 then raise exception 's2362 (E): the course with its own condition answers %', left(security.entry_resolve_v3(own, 'NP')::text, 900); end if;
  r := security.admit_now_guide_rows_v1(dip, 'mark', 's2362 rolled-back proof', false);
  if r -> 'counts' <> '{"ALREADY": 3}'::jsonb then raise exception 's2362 (E): a second run gives %', r -> 'counts'; end if;
  for q in select * from (values (uni, 'row:NP|gpa|Bachelor|' || qual || mrow, 'LEVEL_NOT_PROVED'), (own, 'row:NP|gpa|Diploma|Nepal - Proficiency Certificate' || mrow, 'QUALIFICATION_NOT_IN_ROW'),
                                (own, 'row:IN|gpa|Diploma|' || qual || mrow, 'COUNTRY_NOT_IN_ROW'), (own, 'row:NP|gpa|Diploma|' || qual || '=Nepal no such row ([0-9.]+)', 'NOT_IN_GUIDE'),
                                (own, 'row:NP|gpa|Diploma|' || qual || '=(Nepal)ese', 'MARK_NOT_A_NUMBER')) z(cid, ln, says) loop
    perform security.reader_rule_set_v1('provider', b, 'aer', 'guide_row_marks', jsonb_build_array(madr, mint, med, note, q.ln), 's2362 rolled-back proof');
    select string_agg(z.reason, ' ') into v_t from security.guide_row_mark_proofs_v1(array[q.cid]) z;
    if v_t is distinct from q.says then raise exception 's2362 (E): % expected, % given', q.says, v_t; end if;
  end loop;
  -- the edition and the note of the marks: another reporting year, words that are not on the copy, a note that is not printed once
  for q in select * from (values (jsonb_build_array(madr, mint, replace(med, 'edition:' || yr, 'edition:' || (yr::int + 1)), note), 'GUIDE_EDITION_ANOTHER_YEAR'), (jsonb_build_array(madr, mint, 'edition:' || yr || '=Edition of a later year', note), 'EDITION_NOT_PRINTED'),
                                (jsonb_build_array(madr, mint, med, 'note=These marks are the minimum of every course'), 'NOTE_NOT_PRINTED_ONCE'), (jsonb_build_array(madr, mint, med, 'note=\mrequirements\M'), 'NOTE_NOT_PRINTED_ONCE'),
                                (jsonb_build_array(madr, mint, med, 'note=a general guide'), 'NOTE_NOT_A_SENTENCE')) z(val, says) loop
    perform security.reader_rule_set_v1('provider', b, 'aer', 'guide_row_marks', q.val || jsonb_build_array('row:NP|gpa|Diploma|' || qual || mrow), 's2362 rolled-back proof');
    select string_agg(z.reason, ' ') into v_t from security.guide_row_mark_proofs_v1(array[own]) z;
    if v_t is distinct from q.says then raise exception 's2362 (E): % expected, % given', q.says, v_t; end if;
  end loop;
  -- (F)
  if has_function_privilege('anon', 'security.guide_row_start_proofs_v1(uuid[])', 'execute') or has_function_privilege('authenticated', 'security.guide_row_start_put_back_v1(bigint,text)', 'execute') then raise exception 's2362 (F): a function is open'; end if;
  for q in select * from (values (array[nur], 'start', 'short'), (null::uuid[], 'start', 's2362 rolled-back proof'), (array[nur], 'other', 's2362 rolled-back proof')) z(c, p, w) loop
    v_why := null;
    begin perform security.admit_now_guide_rows_v1(q.c, q.p, q.w); exception when others then v_why := sqlerrm; end;
    if strpos(coalesce(v_why, ''), 'INVALID_INPUT') <> 1 then raise exception 's2362 (F): a bad call was taken'; end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2362:%; three starts added, three filled and four marks written and read on both feeds, four put back, 20 refusals; the marks carry the document''s own note', v_out;
end $t$;
