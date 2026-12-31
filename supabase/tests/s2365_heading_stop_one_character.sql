-- Guards: CF-247 s2365 HeadingStop-OneCharacter (COORD-S1 release 648 §2; S2-BUILD-FINISH-V743 §4b item 6). Run after its own migration, then rolled back.
-- No university, heading or phrase of any university is written here: the lines are made-up placeholders.
--   (A) the grammar accepts a stop of one character, through the same check the governed save uses (security.reader_rule_check_v1);
--   (B) every other phrase keeps its bound: a one-character start, kind phrase or connector is refused, and a blank stop is refused;
--   (C) the database reader closes only on a whole line (entry_clause_locate_v1 compares the whole line with the stop list), unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '60s';  -- fixed: below the Management API's answer limit
do $t$
declare v_ok jsonb := '["start=Aa bb", "stop=Cc dd", "stop=9", "kind:prior_qualification=Ee ff"]'::jsonb; v_err text;
begin
  -- (A)
  if security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1(v_ok)) is not null then
    raise exception 's2365 (A): refused: %', security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1(v_ok)); end if;
  begin
    perform security.reader_rule_check_v1('aer', 'heading_sections', v_ok, null);
  exception when others then v_err := sqlerrm; end;
  if v_err is not null and v_err ilike '%stop%' then raise exception 's2365 (A): the governed check refuses the stop: %', v_err; end if;
  -- (B)
  if security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1('["start=A", "stop=Cc dd", "kind:prior_qualification=Ee ff"]'::jsonb)) is null then
    raise exception 's2365 (B): a one-character start is accepted'; end if;
  if security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1('["start=Aa bb", "stop=Cc dd", "kind:prior_qualification=E"]'::jsonb)) is null then
    raise exception 's2365 (B): a one-character kind phrase is accepted'; end if;
  if security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1('["start=Aa bb", "stop=Cc dd", "or=x", "kind:prior_qualification=Ee ff"]'::jsonb)) is null then
    raise exception 's2365 (B): a one-character connector is accepted'; end if;
  if security.aer_heading_section_problem_v1(jsonb_build_object('shape', 'heading_section', 'section', jsonb_build_object('start', '["Aa bb"]'::jsonb, 'stop', '["  "]'::jsonb,
       'kinds', '[{"kind": "prior_qualification", "contains": ["Ee ff"]}]'::jsonb))) is null then
    raise exception 's2365 (B): a blank stop is accepted'; end if;
  -- (C)
  if strpos(pg_get_functiondef('security.entry_clause_locate_v1(text,jsonb,jsonb,jsonb,jsonb,jsonb)'::regprocedure), 'lk = any (v_stop)') = 0 then
    raise exception 's2365 (C): the database reader no longer closes on a whole line'; end if;
  raise exception 'CF-DBTEST-PASSED s2365';
end $t$;
