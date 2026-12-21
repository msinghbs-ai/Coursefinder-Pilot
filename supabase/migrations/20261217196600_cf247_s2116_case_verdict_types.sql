-- CF-247 s2116 AdmitNow-Field-AcademicEntry and AdmitNow-Field-English: the case verdict refuses a wrong type before any default (COORD-S1 release
-- 97 §3(b), owner set by release 99 §4; S3-Build QA 21 Dec 08:15 on #2448 lines 287-315).
--   * Defect: security.mapping_case_verdict_v1 turned malformed reader output into "empty":
--       - entry: rows or qualification_rows that are not arrays became zero rows, and an answer with no result at all was read as an empty
--         table, so a must-be-empty case could pass on output that never said "empty";
--       - english: a must-be-empty case passed whenever there was no English proof row and ielts was not an object, so an IELTS array, or an
--         answer with no ielts key at all, counted as "none read".
--   * Fix: the types are checked first, and only the reader's own empty forms stand for an empty read:
--       - entry: a result that is not an object, rows that are not an array, or qualification_rows present but not an array refuse with
--         "the entry read answer is malformed (...)"; with no result, only the container's documented no-match answer (proven false, with its
--         reader named) is an empty read; anything else refuses with "absent is not empty";
--       - english: a must-be-empty case needs the fields reader's explicit empty answer, ielts present and JSON null, and no English proof row; an
--         ielts that is neither null nor an object refuses as malformed, and an answer with no ielts key refuses ("absent is not empty").
--     Positives keep every existing check in the same order. Fees and intakes are unchanged.
-- No case, qualification or switch is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code.
-- Replaces: the defaulting of malformed english and entry reader output to an empty read in the case verdict
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2116-case-verdict-types-contract.spec.mjs; rolled-back database test supabase/tests/s2116_case_verdict_types.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2116 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2116 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure, '4d6a4523221449983505a0b8433f5bef',
  array[
$oe$      if c.must_be_empty then
        ok := pr is null and jsonb_typeof(o -> 'ielts') is distinct from 'object';
        why := case when not ok then 'an English requirement was read where none is expected' end;$oe$,
$oa$      if o -> 'ok' is distinct from 'true'::jsonb then why := 'the entry read did not finish';$oa$],
  array[
$ne$      if c.must_be_empty then
        -- s2116 (release 97 §3(b)): only the fields reader's explicit empty answer (ielts present and JSON null, no English proof row) is empty;
        -- a wrong type is refused before any default, and an answer with no ielts key is never proof that none was read
        if o is null or not (o ? 'ielts') then why := 'the English read gave no ielts answer (absent is not empty)';
        elsif jsonb_typeof(o -> 'ielts') not in ('null', 'object') then
          why := 'the English read answer is malformed (ielts is ' || jsonb_typeof(o -> 'ielts') || ')';
        else
          ok := pr is null and jsonb_typeof(o -> 'ielts') = 'null';
          why := case when not ok then 'an English requirement was read where none is expected' end;
        end if;$ne$,
$na$      if o -> 'ok' is distinct from 'true'::jsonb then why := 'the entry read did not finish';
      -- s2116 (release 97 §3(b)): wrong types are refused before any default; with no result, only the container's documented no-match answer
      -- (proven false, its reader named) is an empty read, so an absent result is never proof of emptiness
      elsif o ? 'result' and jsonb_typeof(o -> 'result') is distinct from 'object' then
        why := 'the entry read answer is malformed (result is ' || jsonb_typeof(o -> 'result') || ')';
      elsif o ? 'result' and jsonb_typeof(o #> '{result,rows}') is distinct from 'array' then
        why := 'the entry read answer is malformed (rows is ' || coalesce(jsonb_typeof(o #> '{result,rows}'), 'missing') || ')';
      elsif o ? 'result' and (o -> 'result') ? 'qualification_rows' and jsonb_typeof(o #> '{result,qualification_rows}') is distinct from 'array' then
        why := 'the entry read answer is malformed (qualification_rows is ' || jsonb_typeof(o #> '{result,qualification_rows}') || ')';
      elsif not (o ? 'result') and (o -> 'proven' is distinct from 'false'::jsonb or jsonb_typeof(o -> 'reader') is distinct from 'string') then
        why := 'the entry read gave no result and no documented no-match answer (absent is not empty)';$na$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure);
begin
  if strpos(d, 'the entry read answer is malformed (rows is ') = 0 or strpos(d, 'no documented no-match answer (absent is not empty)') = 0
     or strpos(d, 'the English read gave no ielts answer (absent is not empty)') = 0 or strpos(d, 'the English read answer is malformed (ielts is ') = 0 then
    raise exception 's2116 read-back: the case verdict does not check the reader output types'; end if;
  if has_function_privilege('authenticated', 'security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)', 'execute') then
    raise exception 's2116 read-back: the case verdict is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2116 read-back: build drift is not empty'; end if;
end $rb$;
