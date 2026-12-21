-- CF-247 s2113 Engine-ReaderGateMaintenance: a case switch-on uses the saved case results one to one, each with its saved designation
-- (COORD-S1 release 97 §4; PC 07:16 on s2106 lines 332-346).
--   * Defect: security.mapping_case_switch_v1 compared counts only (matched = cases = bound ids) and that every saved result is matched. A result
--     set that misses one bound evidence id and repeats another, swaps one for an evidence id that is not bound, or carries a must-be-empty
--     designation that differs from the saved case could still switch a version on. No live switch-on is affected: COORD-S1 read at 08:24 that
--     CSU v19, UNSW v26, RMIT v22 and Adelaide v21 each hold 8 saved matched results for 8 bound ids with equal designations, and Melbourne v59
--     the same (V743-FEE-SWITCH-ON-EVIDENCE-0723); the rolled-back test re-checks every live cases qualification that passes today.
--   * Fix: after the existing CASE_NOT_MATCHED check, the switch-on refuses
--       - CASE_RESULTS_NOT_ONE_TO_ONE: no bound evidence, a repeated bound id, a result count that is not the bound count, or a set of result
--         evidence ids that is not exactly the bound ids (missing, duplicate or swapped);
--       - CASE_DESIGNATION_DIFFERS: a result whose must_be_empty is not a JSON boolean, or not the must_be_empty of the saved case for that
--         evidence (security.mapping_qualify_cases_all_v1: fees, intakes, english and entry alike).
--     Every other check, its order and the QA-9 re-check are unchanged.
-- No mapping, qualification or switch is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code.
-- Replaces: the count-only comparison of saved case results in the case switch-on
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2113-switch-on-results-one-to-one-contract.spec.mjs; rolled-back database test supabase/tests/s2113_switch_on_results_one_to_one.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2113 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2113 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mapping_case_switch_v1(uuid,text,integer,text,timestamptz)'::regprocedure, '7b1c4d9b063bce889f16bcb2853ba130',
  array[
$oa$      or exists (select 1 from jsonb_array_elements(mr -> 'results') x where x -> 'matched' is distinct from 'true'::jsonb) then 'CASE_NOT_MATCHED'$oa$],
  array[
$na$      or exists (select 1 from jsonb_array_elements(mr -> 'results') x where x -> 'matched' is distinct from 'true'::jsonb) then 'CASE_NOT_MATCHED'
    -- CF-247 s2113 (release 97 §4): the saved results are the bound cases one to one (none missing, repeated or swapped) ...
    when cardinality(v_bound) = 0 or cardinality(v_bound) <> (select count(distinct e) from unnest(v_bound) e)
      or jsonb_array_length(mr -> 'results') <> cardinality(v_bound)
      or array(select x ->> 'evidence_id' from jsonb_array_elements(mr -> 'results') x order by 1) is distinct from v_bound
      then 'CASE_RESULTS_NOT_ONE_TO_ONE'
    -- ... and each carries the saved case's must-be-empty designation, as a JSON boolean
    when exists (select 1 from jsonb_array_elements(mr -> 'results') x
                  where not exists (select 1 from pipeline.mapping_qualify_cases_all_v1 c
                                     where c.provider_id = p_provider and c.version = v_src and c.module = p_module and c.evidence_id::text = x ->> 'evidence_id'
                                       and c.must_be_empty = (case when jsonb_typeof(x -> 'must_be_empty') = 'boolean' then (x ->> 'must_be_empty')::boolean end)))
      then 'CASE_DESIGNATION_DIFFERS'$na$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.mapping_case_switch_v1(uuid,text,integer,text,timestamptz)'::regprocedure);
begin
  if strpos(d, '''CASE_RESULTS_NOT_ONE_TO_ONE''') = 0 or strpos(d, '''CASE_DESIGNATION_DIFFERS''') = 0 then
    raise exception 's2113 read-back: the switch-on does not compare the saved results one to one'; end if;
  if has_function_privilege('authenticated', 'security.mapping_case_switch_v1(uuid,text,integer,text,timestamptz)', 'execute') then
    raise exception 's2113 read-back: the switch-on check is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2113 read-back: build drift is not empty'; end if;
end $rb$;
