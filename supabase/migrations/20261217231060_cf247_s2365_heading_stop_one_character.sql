-- CF-247 s2365 HeadingStop-OneCharacter (COORD-S1 release 648 §2, answering 647 §5; S2-BUILD-FINISH-V743 §4b item 6). Case: Sydney 039859E, closes 6 January.
--   * Gap: a university's entry section can end at a heading of one character (a line that is a single numeral or mark). The grammar of
--     aer.heading_sections refuses any stop shorter than two characters (security.aer_heading_section_problem_v1, "section.stop is a list of 1 to 20
--     headings"), so the governed save of such a rule fails with 22023 and the course stays unwritten.
--   * Fix: a stop heading may be one character, and then it is whole line only:
--       - the grammar (this migration, and the same check in coverage-sweep/aer-table-map.ts) accepts a stop of 1 to 120 characters; every other
--         phrase keeps its bound of 2 (start, start_prefix, kinds, connectors, markers, edition) and skip phrases keep 4;
--       - the readers: security.entry_clause_locate_v1 and the container's entry_clause op already close only on a whole line (unchanged);
--         coverage-sweep's heading-section reader closes on a line that is, or begins with, a stop: a stop of one character now closes only the line that
--         is that character alone (stopCloses, deployed with the function on merge); the container's accordion op does the same from its next image.
--   * No rule row is written here: the stop of any university is its own rule row, saved by its lane through security.reader_rule_set_v1.
-- G3 untouched. Nothing dropped or deleted. No setting (the bound is the grammar's own, marked fixed).
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2365-heading-stop-one-character-contract.spec.mjs; rolled-back database test supabase/tests/s2365_heading_stop_one_character.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2365 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2365 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.aer_heading_section_problem_v1(jsonb)'::regprocedure, '5d5d88b477080fdd7e45d7e4931f48c1',
  array[$olda$  execute ok_list into v using p->'section'->'stop', 1, 2;$olda$],
  array[$newa$  -- CF-247 s2365 HeadingStop-OneCharacter: a stop heading may be one character (whole line only in every reader); the other phrases keep 2
  execute ok_list into v using p->'section'->'stop', 1, 1;  -- fixed: the grammar's own bound$newa$]);

-- read-back
do $rb$
begin
  if security.aer_heading_section_problem_v1(jsonb_build_object('shape', 'heading_section', 'section', jsonb_build_object(
       'start', jsonb_build_array('Ab'), 'stop', jsonb_build_array('Cd', 'E'), 'kinds', jsonb_build_array(jsonb_build_object('kind', 'general_note', 'contains', jsonb_build_array('Fg')))))) is not null then
    raise exception 's2365 read-back: a one-character stop is still refused'; end if;
  if security.aer_heading_section_problem_v1(jsonb_build_object('shape', 'heading_section', 'section', jsonb_build_object(
       'start', jsonb_build_array('A'), 'stop', jsonb_build_array('Cd'), 'kinds', jsonb_build_array(jsonb_build_object('kind', 'general_note', 'contains', jsonb_build_array('Fg')))))) is null then
    raise exception 's2365 read-back: a one-character start is no longer refused'; end if;
  if security.aer_heading_section_problem_v1(jsonb_build_object('shape', 'heading_section', 'section', jsonb_build_object(
       'start', jsonb_build_array('Ab'), 'stop', jsonb_build_array(' '), 'kinds', jsonb_build_array(jsonb_build_object('kind', 'general_note', 'contains', jsonb_build_array('Fg')))))) is null then
    raise exception 's2365 read-back: a blank stop is accepted'; end if;
end $rb$;
