-- CF-247 s2117 AdmitNow-Field-AcademicEntry and AdmitNow-Field-English: the case verdict refuses a wrong type before any default
-- (COORD-S1 release 97 §3(b), release 99 §4; S3-Build QA 08:15 on #2448, verdict lines 287-315).
--   * Defect: security.mapping_case_verdict_v1 (s2110) defaulted malformed reader output to "nothing read". With a scoped ok job item,
--     {"ok":true,"result":{"rows":{"min_grade":"75"}}} became zero entry rows, so an entry must-be-empty case matched; an output with no result
--     at all matched as empty; an IELTS read that is an array (or any type but an object) with no English proof row matched an English
--     must-be-empty case; and a d74_proof whose rows are not an array raised an error inside the qualifier instead of a refusal.
--     No live qualification is affected: no english or entry case is saved yet (pipeline.mapping_qualify_field_cases is empty, read 21 Dec 2026),
--     and every stored entry_tables_v1 result is one of the reader's three forms below.
--   * Fix: after "no ok result", and before any default, the verdict refuses
--       - any module: a d74_proof that is present and not null but is not an object with a rows array;
--       - english: an output with no ielts answer, or one that is neither an object (a read) nor JSON null (the reader's empty answer); an English
--         must-be-empty case then needs ielts JSON null and no English proof row;
--       - entry (a finished read): proven that is not a JSON boolean; a result that is not an object, whose rows is not an array, or whose
--         qualification_rows, when present, is not an array; a proven read with no rows; and an output with no result unless it is the reader's
--         documented no-match answer (proven false with a non-empty reason).
--     The reader's forms that stay valid (cloudflare/reader-burst/container/server.ts, route entry_tables_v1): a read
--     {proven: rows > 0, result: {rows: [...], qualification_rows?: [...]}}, its valid empty form {proven: false, result: {rows: []}}, and the
--     no-match answer {proven: false, reason, no result}. Every other check and its order are unchanged.
-- No case, mapping, qualification or switch is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code.
-- Replaces: the defaulting of malformed english and entry reader output to an empty read in the case verdict
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2117-case-verdict-types-contract.spec.mjs; rolled-back database test supabase/tests/s2117_case_verdict_types.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2117 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2117 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure, '4d6a4523221449983505a0b8433f5bef',
  array[
$o1$-- every read row complete, printed in its own signed quote and naming at most one exact active course title; no row the case lists as absent.$o1$,
$o2$    pr := (select e from jsonb_array_elements(coalesce(o -> 'd74_proof' -> 'rows', '[]'::jsonb)) e where e ->> 'field' = m limit 1);$o2$,
$o3$    if o is null then why := 'no ok result for this evidence in the job';$o3$,
$o4$        ok := pr is null and jsonb_typeof(o -> 'ielts') is distinct from 'object';$o4$],
  array[
$n1$-- every read row complete, printed in its own signed quote and naming at most one exact active course title; no row the case lists as absent.
-- CF-247 s2117 (release 97 §3(b)): a wrong type in the reader's output is refused before any default; only the reader's explicit empty forms
-- (ielts JSON null; an entry result with an empty rows array and proven false; the entry no-match answer, proven false with a reason) are empty.$n1$,
$n2$    pr := (select e from jsonb_array_elements(case when jsonb_typeof(o -> 'd74_proof' -> 'rows') = 'array' then o -> 'd74_proof' -> 'rows' else '[]'::jsonb end) e
            where e ->> 'field' = m limit 1);  -- s2117: a wrong type is refused below, never read as no proof row$n2$,
$n3$    if o is null then why := 'no ok result for this evidence in the job';
    -- s2117 (release 97 §3(b), QA 08:15): wrong types are refused before any default
    elsif o ? 'd74_proof' and jsonb_typeof(o -> 'd74_proof') <> 'null'
          and (jsonb_typeof(o -> 'd74_proof') <> 'object' or jsonb_typeof(o -> 'd74_proof' -> 'rows') is distinct from 'array') then
      why := 'malformed reader output: d74_proof is not an object with a rows array';
    elsif m = 'english' and (not o ? 'ielts' or jsonb_typeof(o -> 'ielts') not in ('object', 'null')) then
      why := 'malformed reader output: the IELTS answer is ' || coalesce(jsonb_typeof(o -> 'ielts'), 'missing') || ', not a read or the reader''s empty null';
    elsif m = 'entry' and o -> 'ok' = 'true'::jsonb and jsonb_typeof(o -> 'proven') is distinct from 'boolean' then
      why := 'malformed entry read: proven is not a JSON boolean';
    elsif m = 'entry' and o -> 'ok' = 'true'::jsonb and o ? 'result' and jsonb_typeof(o -> 'result') is distinct from 'object' then
      why := 'malformed entry read: result is not an object';
    elsif m = 'entry' and o -> 'ok' = 'true'::jsonb and o ? 'result' and jsonb_typeof(o #> '{result,rows}') is distinct from 'array' then
      why := 'malformed entry read: result.rows is not an array';
    elsif m = 'entry' and o -> 'ok' = 'true'::jsonb and o ? 'result' and o -> 'result' ? 'qualification_rows'
          and jsonb_typeof(o #> '{result,qualification_rows}') is distinct from 'array' then
      why := 'malformed entry read: result.qualification_rows is not an array';
    elsif m = 'entry' and o -> 'ok' = 'true'::jsonb and o ? 'result' and o -> 'proven' = 'true'::jsonb
          and jsonb_array_length(case when jsonb_typeof(o #> '{result,rows}') = 'array' then o #> '{result,rows}' end) = 0 then
      why := 'malformed entry read: proven with no rows';
    elsif m = 'entry' and o -> 'ok' = 'true'::jsonb and not o ? 'result'
          and (o -> 'proven' is distinct from 'false'::jsonb or nullif(btrim(o ->> 'reason'), '') is null) then
      why := 'malformed entry read: no result, and not the reader''s no-match answer (proven false with a reason)';$n3$,
$n4$        ok := pr is null and jsonb_typeof(o -> 'ielts') = 'null';  -- s2117: the reader's explicit empty answer only$n4$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure);
begin
  if strpos(d, 'malformed entry read: result.rows is not an array') = 0 or strpos(d, 'malformed reader output: the IELTS answer is ') = 0
     or strpos(d, 'malformed entry read: no result, and not the reader''''s no-match answer') = 0 then
    raise exception 's2117 read-back: the verdict does not refuse wrong types'; end if;
  if has_function_privilege('authenticated', 'security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)', 'execute') then
    raise exception 's2117 read-back: the case verdict is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2117 read-back: build drift is not empty'; end if;
end $rb$;
