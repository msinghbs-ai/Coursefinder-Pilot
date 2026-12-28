-- CF-247 s2226 AdmitNow-Field-AcademicEntry widened (COORD-S1 release 380 §2), rolled back.
-- No university, course, address, code, heading or phrase is written here. The locator is proved on synthetic text built in this file; the live
-- part takes courses by query: active courses with no live entry row at universities that hold an aer.heading_sections value, whose proofs say
-- ROW_VERIFIED, at most two at each university and from at most four universities. Every change is rolled back.
--   (A) the locator on synthetic text: the whole block under the start heading up to the next page heading, OR lines inside it kept and the span
--       re-slicing; a start prefix line kept as the first line; closed by a stop heading; skip lines before the clause set aside and the clause
--       ending before the next; an in-page menu repeating the start heading passed over; a footnote mark in a line kept (release 381 §3);
--   (B) refused by name: two different clauses, a domestic marker (release 381 §2), audience per_course with no international marker; a menu
--       (every line a link text), a fee line (a currency pattern), an English line only (a skip line), a credit or
--       recognition rule (no prior_qualification phrase), a block never closed, a start printed twice under boundaries=unique, a block over
--       max_lines, audience=domestic, no start in the value, a pattern that does not compile;
--   (C) inputs: a short reason, no courses, more courses than admit_now.entry_courses_per_call;
--   (D) live: the writer admits the proven courses through course_entry_clause_submit_v1: one active prior_qualification row each whose
--       description is the page text's own span (start and length), one receipt (area entry), both feeds read back (matched, lag or
--       not_in_feed; never other text); an outcome the submit route sends to Layer 4 opens one item and writes no row;
--   (E) again: ENTRY_ALREADY_LIVE, nothing written;
--   (F) a course at a university with no aer.heading_sections value: NO_ENTRY_SECTION_RULE (when one is found in the sample);
--   (G) nothing deleted in the table; the writer closed to anon and authenticated;
--   (B3) release 393 §3 and 394 §2: a footnote mark explained outside the clause or nowhere (held FOOTNOTE_MARK_UNRESOLVED), explained inside
--       (passes), no aer.clause_footnote_mark_patterns value (held FOOTNOTE_RULE_NOT_SET), a pattern that does not compile; a run of lines
--       printed twice back to back (held CLAUSE_REPEATED), and a line printed again under another pathway or two connector lines (pass);
--   (D0b) live: no footnote value proves no clause; then an invented pattern that matches nothing is set, rolled back, for the writer path;
--   (H) a copy whose identity is not exactly the course (another course's code printed on it: release 381 §2) is never proven.
-- Ends by raising CF-DBTEST-PASSED with the rows written per university. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  m jsonb := '{"section":{"start":["head s"],"start_prefix":["pre p"],"kinds":[{"kind":"prior_qualification","contains":["qual q"]}],"connectors":{"or":["or"]}},"skip_text_contains":["skip k"]}';
  ms jsonb := '{"section":{"start":["head s"],"start_prefix":["pre p"],"stop":["head x"],"kinds":[{"kind":"prior_qualification","contains":["qual q"]}],"connectors":{"or":["or"]}},"skip_text_contains":["skip k"]}';
  cur jsonb := '["ZZZ=ZZ[$]"]';
  fn jsonb := '["[*]", "\\^[0-9]"]';  -- invented shape marks: a star, and a caret before a digit
  h jsonb := '[{"text":"Head S","level":2},{"text":"Head N","level":2}]';
  t text; r jsonb; v_res jsonb; v_err text; v_n0 bigint; v_n1 bigint; v_ids uuid[]; v_other uuid[]; x jsonb; v_row record; v_tx text; v_report text := '';
  v_admitted int := 0; v_l4 int := 0;
begin
  -- (A) found
  t := E'Intro line\nHead S\nOR\nA line with qual q one\nOR\nAnother route two\nHead N\nAfter';
  r := security.entry_clause_locate_v1(t, h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' or r->>'clause' <> E'A line with qual q one\nOR\nAnother route two' or r->>'closed_by' <> 'heading' then raise exception 's2226e (A1): %', r; end if;
  if substr(t, (r->>'start')::int, (r->>'length')::int) <> r->>'clause' then raise exception 's2226e (A1): the span does not re-slice: %', r; end if;
  r := security.entry_clause_locate_v1(E'x\nPre P route qual q\nmore\nHead X\ny', h, '[]', ms, cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' or r->>'clause' <> E'Pre P route qual q\nmore' or r->>'closed_by' <> 'stop' then raise exception 's2226e (A2): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nskip k note first\nqual q here\nskip k line\nOR\nskip k note\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' or r->>'clause' <> 'qual q here' or r->>'closed_by' <> 'heading' then raise exception 's2226e (A3): %', r; end if;
  -- (A4) an in-page menu repeats the start heading: its block is empty, the real block is read
  r := security.entry_clause_locate_v1(E'Head S\nHead N\ntext\nHead S\nqual q real\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' or r->>'clause' <> 'qual q real' or (r->>'starts')::int <> 2 then raise exception 's2226e (A4): %', r; end if;
  -- (A5) a footnote mark printed in a line stays with the clause
  r := security.entry_clause_locate_v1(E'Head S\nqual q route 5\nOR\nother route 6\nHead N', h, '[]', m, cur, fn);
  if r->>'clause' <> E'qual q route 5\nOR\nother route 6' then raise exception 's2226e (A5): %', r; end if;
  -- (B) refused by name
  r := security.entry_clause_locate_v1(E'Head S\nMenu one\nMenu two qual q\nHead N', h, '[{"text":"Menu one"},{"text":"Menu two qual q"}]', m, cur, fn);
  if r->>'reason' <> 'MENU_NOT_CLAUSE' then raise exception 's2226e (B menu): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q costs ZZ$ 100\nHead N', h, '[]', m, '["ZZZ=ZZ[$]"]', fn);
  if r->>'reason' <> 'FEE_LINE_NOT_ENTRY' then raise exception 's2226e (B fee): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nskip k test score\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'NO_ENTRY_CLAUSE' then raise exception 's2226e (B english only): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nPrior study may count towards the course\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'NO_ENTRY_CLAUSE' then raise exception 's2226e (B credit rule): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q\nno close', h, '[]', m, cur, fn);
  if r->>'reason' <> 'BLOCK_NOT_CLOSED' then raise exception 's2226e (B not closed): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q\nHead N\nHead S\nqual q\nHead N', h, '[]', m || '{"boundaries":"unique"}', cur, fn);
  if r->>'reason' <> 'START_NOT_UNIQUE' then raise exception 's2226e (B unique): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q\nb\nc\nHead N', h, '[]', jsonb_set(m, '{section,max_lines}', '2'), cur, fn);
  if r->>'reason' <> 'BLOCK_OVER_MAX_LINES' then raise exception 's2226e (B max lines): %', r; end if;
  r := security.entry_clause_locate_v1(t, h, '[]', m || '{"audience":"domestic"}', cur, fn);
  if r->>'reason' <> 'AUDIENCE_DOMESTIC' then raise exception 's2226e (B domestic): %', r; end if;
  r := security.entry_clause_locate_v1(t, h, '[]', '{"section":{"kinds":[{"kind":"prior_qualification","contains":["qual q"]}]}}', cur, fn);
  if r->>'reason' <> 'NO_ENTRY_SECTION_RULE' then raise exception 's2226e (B no rule): %', r; end if;
  r := security.entry_clause_locate_v1(t, h, '[]', m, '["ZZZ=(["]', fn);
  if r->>'reason' <> 'RULE_PATTERN_INVALID' then raise exception 's2226e (B pattern): %', r; end if;
  if security.entry_clause_locate_v1(E'Head S\nnone here\nHead N', h, '[]', m, cur, fn)->>'reason' <> 'NO_ENTRY_CLAUSE' then raise exception 's2226e (B no kind)'; end if;
  -- release 399 §1 (B): with nothing found, the first held reason in page order is reported (no ranking of reason codes)
  r := security.entry_clause_locate_v1(E'Head S\nnone here\nHead N\nHead S\nqual q costs ZZ$ 100\nHead N', h, '[]', m, '["ZZZ=ZZ[$]"]', fn);
  if r->>'reason' <> 'NO_ENTRY_CLAUSE' or (r->>'starts')::int <> 2 then raise exception 's2226e (B page order): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q costs ZZ$ 100\nHead N\nHead S\nnone here\nHead N', h, '[]', m, '["ZZZ=ZZ[$]"]', fn);
  if r->>'reason' <> 'FEE_LINE_NOT_ENTRY' or (r->>'starts')::int <> 2 then raise exception 's2226e (B page order, fee first): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q one\nHead N\nHead S\nqual q two\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSES_DIFFER' then raise exception 's2226e (B two clauses): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q route\nmark d only\nHead N', h, '[]', m || '{"domestic_marker":["mark d"]}', cur, fn);
  if r->>'reason' <> 'AUDIENCE_DOMESTIC' then raise exception 's2226e (B domestic marker): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q route\nHead N', h, '[]', m || '{"audience":"per_course","international_marker":["mark i"]}', cur, fn);
  if r->>'reason' <> 'INTERNATIONAL_NOT_MARKED' then raise exception 's2226e (B not marked): %', r; end if;
  r := security.entry_clause_locate_v1(E'mark i view\nHead S\nqual q route\nHead N', h, '[]', m || '{"audience":"per_course","international_marker":["mark i"],"marker_lines":1}', cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' then raise exception 's2226e (B marked before): %', r; end if;

  -- (B2) releases 384 §4 and 385 §5: refusals inside the block (shapes only; no university, heading or phrase)
  -- 384 §4 (a): a condition printed under a separate heading after the entry block, where the value names stop headings
  r := security.entry_clause_locate_v1(E'Head S\nqual q route\nHead C\ncondition line\nHead X', h || '[{"text":"Head C","level":3}]', '[]', ms, cur, fn);
  if r->>'reason' <> 'HEADING_INSIDE_BLOCK' then raise exception 's2226e (B2 384a condition under a later heading): %', r; end if;
  -- 384 §4 (b): sub-blocks under their own headings, each with its own condition. After a first line: held HEADING_INSIDE_BLOCK. Straight after
  -- the start heading: the sub-heading closes an empty block (as an in-page menu does, release 381 §3), so no clause is found either way
  r := security.entry_clause_locate_v1(E'Head S\nqual q route\nSub one\nqual q gpa a\nSub two\nqual q gpa b\nHead X', h || '[{"text":"Sub one","level":3},{"text":"Sub two","level":3}]', '[]', ms, cur, fn);
  if r->>'reason' <> 'HEADING_INSIDE_BLOCK' then raise exception 's2226e (B2 384b sub-blocks after a line): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nSub one\nqual q gpa a\nSub two\nqual q gpa b\nHead X', h || '[{"text":"Sub one","level":3},{"text":"Sub two","level":3}]', '[]', ms, cur, fn);
  if r->>'reason' <> 'NO_ENTRY_CLAUSE' or r ? 'clause' then raise exception 's2226e (B2 384b sub-blocks straight after the start): %', r; end if;
  -- 384 §4 (c): a separate non-academic heading that is part of the requirement, at the start heading's own level
  r := security.entry_clause_locate_v1(E'Head S\nqual q route\nHead A\nnon academic item\nHead X', h || '[{"text":"Head A","level":2}]', '[]', ms, cur, fn);
  if r->>'reason' <> 'HEADING_INSIDE_BLOCK' then raise exception 's2226e (B2 384c second heading): %', r; end if;
  -- with stop headings, a block closed by its stop is still found, and a menu that repeats the start before any line is still passed over
  r := security.entry_clause_locate_v1(E'Head S\nHead N\nHead S\nqual q real\nHead X', h, '[]', ms, cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' or r->>'clause' <> 'qual q real' or r->>'closed_by' <> 'stop' then raise exception 's2226e (B2 stop found): %', r; end if;
  -- 385 §5 (a): a skip line inside the block followed by a wanted line
  r := security.entry_clause_locate_v1(E'Head S\nqual q route a\nskip k line\nqual q route b\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'SKIP_LINE_INSIDE_BLOCK' then raise exception 's2226e (B2 385a skip inside): %', r; end if;
  -- 385 §5 (b): the clause printed twice, under two starts and twice in the text under one
  r := security.entry_clause_locate_v1(E'Head S\nqual q same\nHead N\nHead S\nqual q same\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_REPEATED' then raise exception 's2226e (B2 385b two starts): %', r; end if;
  r := security.entry_clause_locate_v1(E'qual q same\nHead S\nqual q same\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_REPEATED' then raise exception 's2226e (B2 385b twice in text): %', r; end if;
  -- 385 §5 (d): no currency rule for the university: a gap, never a pass
  r := security.entry_clause_locate_v1(t, h, '[]', m, '[]', fn);
  if r->>'reason' <> 'CURRENCY_RULE_NOT_SET' then raise exception 's2226e (B2 385d no currency rule): %', r; end if;
  r := security.entry_clause_locate_v1(t, h, '[]', m, null, fn);
  if r->>'reason' <> 'CURRENCY_RULE_NOT_SET' then raise exception 's2226e (B2 385d null currency rule): %', r; end if;

  -- (B3) release 393 §3 and 394 §2 (shapes only): the footnote mark key (A') and a run printed twice back to back
  -- a mark whose explanation line is outside the clause: held
  r := security.entry_clause_locate_v1(E'Head S\nqual q route*\nHead N\n* note outside', h, '[]', m, cur, fn);
  if r->>'reason' <> 'FOOTNOTE_MARK_UNRESOLVED' or r->>'mark' <> '*' then raise exception 's2226e (B3 footnote outside): %', r; end if;
  -- a mark with no explanation line anywhere: held
  r := security.entry_clause_locate_v1(E'Head S\nqual q route ^2\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'FOOTNOTE_MARK_UNRESOLVED' or r->>'mark' <> '^2' then raise exception 's2226e (B3 footnote nowhere): %', r; end if;
  -- a mark whose explanation line is inside the clause: passes, the explanation kept with it
  r := security.entry_clause_locate_v1(E'Head S\nqual q route*\n* note inside\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' or r->>'clause' <> E'qual q route*\n* note inside' then raise exception 's2226e (B3 footnote inside): %', r; end if;
  -- a second mark in the same clause, only one explained: held
  r := security.entry_clause_locate_v1(E'Head S\nqual q route* and ^3\n* note inside\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'FOOTNOTE_MARK_UNRESOLVED' or r->>'mark' <> '^3' then raise exception 's2226e (B3 two marks, one explained): %', r; end if;
  -- no value for the university: held, whatever the page (null or empty)
  r := security.entry_clause_locate_v1(t, h, '[]', m, cur, '[]');
  if r->>'reason' <> 'FOOTNOTE_RULE_NOT_SET' then raise exception 's2226e (B3 no footnote value): %', r; end if;
  r := security.entry_clause_locate_v1(t, h, '[]', m, cur, null);
  if r->>'reason' <> 'FOOTNOTE_RULE_NOT_SET' then raise exception 's2226e (B3 null footnote value): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q route*\nHead N', h, '[]', m, cur, '["(["]');
  if r->>'reason' <> 'RULE_PATTERN_INVALID' then raise exception 's2226e (B3 footnote pattern): %', r; end if;
  -- a run of lines printed twice back to back inside one clause: held
  r := security.entry_clause_locate_v1(E'Head S\nqual q route a\nOR\nroute b gpa\nqual q route a\nOR\nroute b gpa\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_REPEATED' or (r->>'back_to_back')::boolean is not true then raise exception 's2226e (B3 run twice back to back): %', r; end if;
  r := security.entry_clause_locate_v1(E'Head S\nqual q route a\nqual q route a\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_REPEATED' then raise exception 's2226e (B3 one line twice back to back): %', r; end if;
  -- one line printed again under a different pathway is not a repeat
  r := security.entry_clause_locate_v1(E'Head S\npath one qual q\ngpa line\nOR\npath two qual q\ngpa line\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' or r->>'clause' <> E'path one qual q\ngpa line\nOR\npath two qual q\ngpa line' then
    raise exception 's2226e (B3 line again under another pathway): %', r; end if;
  -- two OR connector lines next to each other are not a repeat
  r := security.entry_clause_locate_v1(E'Head S\nqual q one\nOR\nOR\nroute two\nHead N', h, '[]', m, cur, fn);
  if r->>'reason' <> 'CLAUSE_FOUND' then raise exception 's2226e (B3 connector lines): %', r; end if;

  -- (C) inputs
  begin perform security.admit_now_entry_clause_v1(array[gen_random_uuid()], 'short'); v_err := null; exception when sqlstate '22023' then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2226e (C): a short reason was not refused'; end if;
  begin perform security.admit_now_entry_clause_v1('{}', 'rolled-back test s2226e'); v_err := null; exception when sqlstate '22023' then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2226e (C): no courses was not refused'; end if;
  update pipeline.platform_toolset_settings set value = '1'::jsonb where toolset_key = 'pipeline' and key = 'admit_now.entry_courses_per_call';
  begin perform security.admit_now_entry_clause_v1(array[gen_random_uuid(), gen_random_uuid()], 'rolled-back test s2226e'); v_err := null;
  exception when sqlstate '22023' then v_err := sqlerrm; end;
  if v_err is null or v_err not like '%admit_now.entry_courses_per_call%' then raise exception 's2226e (C): the per-call limit was not applied (%)', v_err; end if;
  update pipeline.platform_toolset_settings set value = '50'::jsonb where toolset_key = 'pipeline' and key = 'admit_now.entry_courses_per_call';

  -- (D0) release 385 §5 (d) live: a configured university with no fees.currency_patterns value proves no clause. Then, for the rest of this
  -- rolled-back test only, each configured university without one takes a copy of a value already set live (read here, none written in
  -- this file), so the writer path below is still exercised
  select count(*) filter (where p.reason = 'ROW_VERIFIED'), count(*) filter (where p.reason = 'CURRENCY_RULE_NOT_SET') into v_n0, v_n1
    from security.admit_now_entry_clause_proofs_v1((
      select array_agg(c.id) from (
        select c.id, row_number() over (partition by c.provider_id order by c.id) k from catalogue.courses c
         where c.lifecycle_status = 'active'
           and exists (select 1 from pipeline.reader_rules rr where rr.scope = 'provider' and rr.provider_id = c.provider_id and rr.field = 'aer'
                         and rr.rule_key = 'heading_sections' and rr.state = 'active' and rr.retired_at is null)
           and security.reader_rule_v1(c.provider_id, 'fees', 'currency_patterns', null) is null
           and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active')
           and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound')) c
       where c.k <= 5)) p;  -- fixed: a sample of each university
  if v_n0 <> 0 then raise exception 's2226e (D0): % clauses proven with no currency rule', v_n0; end if;
  if v_n1 = 0 then raise exception 's2226e (D0): no course held CURRENCY_RULE_NOT_SET in the sample'; end if;
  select rr.value into x from pipeline.reader_rules rr where rr.field = 'fees' and rr.rule_key = 'currency_patterns' and rr.state = 'active' and rr.retired_at is null
   order by rr.created_at, rr.id limit 1;
  if x is null then raise exception 's2226e (D0) setup: no live currency value to copy'; end if;
  perform security.reader_rule_set_v1('provider', u.provider_id, 'fees', 'currency_patterns', x, 'rolled-back test s2226e (D0): copy for the writer path')
     from (select distinct rr.provider_id from pipeline.reader_rules rr where rr.scope = 'provider' and rr.field = 'aer' and rr.rule_key = 'heading_sections'
            and rr.state = 'active' and rr.retired_at is null and security.reader_rule_v1(rr.provider_id, 'fees', 'currency_patterns', null) is null) u;
  -- (D0b) release 393 §3 (A') live: with a currency value but no aer.clause_footnote_mark_patterns value, a configured university proves no
  -- clause. Then, for the rest of this rolled-back test only, each configured university without one takes an invented pattern that matches
  -- nothing ((?!), no catalogue value), so the writer path below is still exercised
  select count(*) filter (where p.reason = 'ROW_VERIFIED'), count(*) filter (where p.reason = 'FOOTNOTE_RULE_NOT_SET') into v_n0, v_n1
    from security.admit_now_entry_clause_proofs_v1((
      select array_agg(c.id) from (
        select c.id, row_number() over (partition by c.provider_id order by c.id) k from catalogue.courses c
         where c.lifecycle_status = 'active'
           and exists (select 1 from pipeline.reader_rules rr where rr.scope = 'provider' and rr.provider_id = c.provider_id and rr.field = 'aer'
                         and rr.rule_key = 'heading_sections' and rr.state = 'active' and rr.retired_at is null)
           and security.reader_rule_v1(c.provider_id, 'aer', 'clause_footnote_mark_patterns', null) is null
           and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active')
           and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound')) c
       where c.k <= 5)) p;  -- fixed: a sample of each university
  if v_n0 <> 0 then raise exception 's2226e (D0b): % clauses proven with no footnote mark rule', v_n0; end if;
  if v_n1 = 0 then raise exception 's2226e (D0b): no course held FOOTNOTE_RULE_NOT_SET in the sample'; end if;
  perform security.reader_rule_set_v1('provider', u.provider_id, 'aer', 'clause_footnote_mark_patterns', '["(?!)"]'::jsonb, 'rolled-back test s2226e (D0b): a pattern that matches nothing')
     from (select distinct rr.provider_id from pipeline.reader_rules rr where rr.scope = 'provider' and rr.field = 'aer' and rr.rule_key = 'heading_sections'
            and rr.state = 'active' and rr.retired_at is null and security.reader_rule_v1(rr.provider_id, 'aer', 'clause_footnote_mark_patterns', null) is null) u;

  -- (D) live: proven courses at configured universities, at most two each, from at most four universities
  with cand as (
    select c.id, c.provider_id, row_number() over (partition by c.provider_id order by c.id) k
      from catalogue.courses c
     where c.lifecycle_status = 'active'
       and exists (select 1 from pipeline.reader_rules rr where rr.scope = 'provider' and rr.provider_id = c.provider_id and rr.field = 'aer'
                     and rr.rule_key = 'heading_sections' and rr.state = 'active' and rr.retired_at is null)
       and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active')
       and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound')),
  sample as (select id from cand where k <= 10),  -- fixed: a sample of each university to choose from
  proven as (select p.course_id, p.provider_id, row_number() over (partition by p.provider_id order by p.course_id) k
               from security.admit_now_entry_clause_proofs_v1((select array_agg(id) from sample)) p where p.reason = 'ROW_VERIFIED'),
  unis as (select provider_id from proven group by provider_id order by count(*) desc, provider_id limit 4)  -- fixed: four universities in the proof
  select array_agg(course_id order by provider_id, course_id) into v_ids from proven where k <= 2 and provider_id in (select provider_id from unis);
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 's2226e (D): no proven course found at a configured university'; end if;
  select count(*) into v_n0 from catalogue.course_entry_requirements;
  v_res := security.admit_now_entry_clause_v1(v_ids, 'rolled-back test s2226e (release 380 §2)');
  for x in select * from jsonb_array_elements(v_res->'rows') loop
    if x->>'outcome' = 'ADMITTED' then
      v_admitted := v_admitted + 1;
      select q.* into v_row from catalogue.course_entry_requirements q where q.id = (x->>'row_id')::uuid;
      if v_row.status <> 'active' or v_row.kind <> 'prior_qualification' or v_row.audience <> 'international' or v_row.country_id is not null
         or v_row.evidence_id <> (x->>'evidence_id')::uuid then raise exception 's2226e (D): row %', to_jsonb(v_row); end if;
      select o.output->>'text' into v_tx from pipeline.reader_job_results o where o.job_id = (v_row.provenance->>'reading')::uuid and o.evidence_id = v_row.evidence_id and o.route = 'page_text_v1';
      if substr(v_tx, (v_row.provenance->>'start')::int, (v_row.provenance->>'length')::int) is distinct from v_row.description then
        raise exception 's2226e (D): the row is not the page text''s own span (course %)', x->>'course_id'; end if;
      if not exists (select 1 from pipeline.admin_control_events e where e.area = 'entry' and e.action = 'course_entry_clause_submit' and e.target = x->>'row_id') then
        raise exception 's2226e (D): no receipt for row %', x->>'row_id'; end if;
      if x->>'consumer_v2' not in ('matched', 'lag', 'not_in_feed') or x->>'consumer_v3' not in ('matched', 'lag', 'not_in_feed') then
        raise exception 's2226e (D): feeds %', x; end if;
    elsif x->>'outcome' like 'LAYER4_%' then
      v_l4 := v_l4 + 1;
      if not exists (select 1 from pipeline.layer4_review_items i where i.entity_id = (x->>'course_id')::uuid and i.field_code = 'course_entry_clause' and i.status = 'pending') then
        raise exception 's2226e (D): % with no pending item', x; end if;
      if exists (select 1 from catalogue.course_entry_requirements q where q.course_id = (x->>'course_id')::uuid and q.status = 'active') then
        raise exception 's2226e (D): % wrote a row', x; end if;
    else raise exception 's2226e (D): a proven course ended %', x;
    end if;
  end loop;
  if v_admitted = 0 then raise exception 's2226e (D): nothing admitted (%)', v_res->'counts'; end if;
  select count(*) into v_n1 from catalogue.course_entry_requirements;
  if v_n1 <> v_n0 + v_admitted then raise exception 's2226e (D/G): % rows before, % after, % admitted', v_n0, v_n1, v_admitted; end if;
  select string_agg(u || ' ' || n, ', ' order by u) into v_report
    from (select left(coalesce(p.short_name, p.canonical_name), 40) u, count(*) n
            from jsonb_array_elements(v_res->'rows') y join catalogue.providers p on p.id = (y->>'provider_id')::uuid
           where y->>'outcome' = 'ADMITTED' group by 1) s;

  -- (E) again
  v_res := security.admit_now_entry_clause_v1(v_ids, 'rolled-back test s2226e again');
  if coalesce((v_res->'counts'->>'ADMITTED')::int, 0) <> 0 or coalesce((v_res->'counts'->>'ENTRY_ALREADY_LIVE')::int, 0) <> v_admitted then
    raise exception 's2226e (E): %', v_res->'counts'; end if;

  -- (F) a course at a university with no aer.heading_sections value
  select array_agg(c.id) into v_other from (
    select c.id from catalogue.courses c
     where c.lifecycle_status = 'active'
       and not exists (select 1 from pipeline.reader_rules rr where rr.provider_id = c.provider_id and rr.field = 'aer' and rr.rule_key = 'heading_sections' and rr.state = 'active' and rr.retired_at is null)
       and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active')
       and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound')
     order by c.id limit 20) c;  -- fixed: a sample to choose from
  if v_other is not null and exists (select 1 from security.admit_now_entry_clause_proofs_v1(v_other) p where p.reason not in
       ('NO_ENTRY_SECTION_RULE', 'IDENTITY_NOT_THIS_COURSE', 'PAGE_TEXT_NOT_READ', 'NO_BOUND_PAGE', 'RETAINED_HASH_MISMATCH', 'LINK_NOT_OWN_HOST', 'MANUAL_LOCK', 'LAYER4_PENDING')) then
    raise exception 's2226e (F): a course with no rule value was located'; end if;

  -- (H) a copy whose identity is not exactly this course (another course's code printed on it, or none): held
  select array_agg(c.id) into v_other from (
    select c.id from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
     where c.lifecycle_status = 'active'
       and exists (select 1 from pipeline.reader_rules rr where rr.scope = 'provider' and rr.provider_id = c.provider_id and rr.field = 'aer' and rr.rule_key = 'heading_sections' and rr.state = 'active' and rr.retired_at is null)
       and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active')
       and not exists (select 1 from security.course_identity_v2(c.provider_id, g.evidence_id) i where i.course_id = c.id)
     order by c.id limit 3) c;  -- fixed: a few to prove the hold
  if v_other is not null and exists (select 1 from security.admit_now_entry_clause_proofs_v1(v_other) p where p.reason = 'ROW_VERIFIED') then
    raise exception 's2226e (H): a copy that does not name the course was proven'; end if;

  -- (G) closed to anon and authenticated
  if has_function_privilege('anon', 'security.admit_now_entry_clause_v1(uuid[],text)', 'execute')
     or has_function_privilege('authenticated', 'security.admit_now_entry_clause_v1(uuid[],text)', 'execute')
     or has_function_privilege('authenticated', 'security.admit_now_entry_clause_proofs_v1(uuid[])', 'execute') then
    raise exception 's2226e (G): open'; end if;
  raise exception 'CF-DBTEST-PASSED s2226e entry clause writer: A to H with B3 and D0b; % proven named, % admitted, % to Layer 4; admitted by university: %', cardinality(v_ids), v_admitted, v_l4, v_report;
end $t$;
