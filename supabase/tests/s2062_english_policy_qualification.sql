-- CF-247 s2062: rolled back. (1) selector truth table, the three earlier forms unchanged; (2) on UNE v27's real policy page (case 891, job bfc22740)
-- the reason is named: HDR is unprovable because of a key the engine does not read; with the same rule written in the supported form the HDR rule
-- becomes provable for the case; (3) Charles Sturt v12 still qualifies 3/3/3; (4) English cases observed as nothing carry a reason ('why').
do $t$
declare c pipeline.module_comparison_cases; m jsonb; m2 jsonb; out jsonb; w1 text; w2 text; r jsonb; k int; rid text;
begin
  -- (1)
  if security.english_selector_proof_v1('{"study_levels":["doctorate"]}', 'doctorate', 'X') is not true then raise exception '(1) levels'; end if;
  if security.english_selector_proof_v1('{"study_levels":["doctorate"]}', null, 'X') is not null then raise exception '(1) unknown level must stay unknown'; end if;
  if security.english_selector_proof_v1('{"exact_titles":["A","B"]}', 'bachelor', 'B') is not true then raise exception '(1) titles'; end if;
  if security.english_selector_proof_v1('{"exact_titles":"A ; B"}', 'bachelor', 'C') is not false then raise exception '(1) title text'; end if;
  if security.english_selector_proof_v1('{"study_levels":["doctorate"],"exact_titles":["Master of X"]}', 'masters_coursework', 'Master of X') is not true then raise exception '(1) levels or titles'; end if;
  if security.english_selector_proof_v1('{"study_levels":["doctorate"],"exact_titles":["Master of X"]}', 'masters_coursework', 'Master of Y') is not false then raise exception '(1) neither'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":["Bachelor of Z"]}', 'bachelor', 'Bachelor of Z') is not false then raise exception '(1) excluded'; end if;
  if security.english_selector_proof_v1('{"study_levels":["doctorate"],"plus":"Master of X"}', 'doctorate', 'A') is not null then raise exception '(1) unknown key must not be read'; end if;
  -- (2)
  select x.* into c from pipeline.module_comparison_cases x where x.id = 891;
  select v.mapping into m from pipeline.uni_adapter_mapping_versions v where v.provider_id = 'fa0e0d13-838a-42ff-b6a3-9cea84bd80b2' and v.version = 27;
  select raw.output into out from pipeline.reader_job_item_results raw where raw.job_id = 'bfc22740-9ce3-4bad-973e-f26d58041e72' and raw.evidence_id = c.evidence_id and raw.status = 'ok' limit 1;
  w1 := security.english_observation_explain_v1(c, m, 'page_text_v1', out);
  if w1 not like 'rule_unprovable:%' then raise exception '(2) reason not named: %', w1; end if;
  -- test-only configuration: HDR in the supported form (levels or the listed title); then each rule the reason names is set aside in turn,
  -- showing the reason moves on (the owner's correction loop), never silently passing
  m2 := jsonb_set(m, '{english,rules}', (select jsonb_agg(case when x#>>'{match,plus}' is not null
          then jsonb_set(x, '{match}', jsonb_build_object('study_levels', x#>'{match,study_levels}', 'exact_titles', jsonb_build_array(x#>>'{match,plus}'))) else x end order by o)
          from jsonb_array_elements(m#>'{english,rules}') with ordinality t(x, o)));
  if security.english_observation_explain_v1(c, m2, 'page_text_v1', out) like 'rule_unprovable:UNE-HDR%' then raise exception '(2) HDR still unprovable in the supported form'; end if;
  for k in 1..8 loop
    w2 := security.english_observation_explain_v1(c, m2, 'page_text_v1', out);
    exit when w2 not like 'rule_unprovable:%';
    rid := split_part(split_part(w2, ':', 2), ' ', 1);
    m2 := jsonb_set(m2, '{english,rules}', coalesce((select jsonb_agg(x order by o) from jsonb_array_elements(m2#>'{english,rules}') with ordinality t(x, o) where x->>'rule_id' is distinct from rid), '[]'::jsonb));
  end loop;
  if w2 like 'rule_unprovable:%' then raise exception '(2) reasons did not move on: %', w2; end if;
  -- (3)
  r := security.engine_module_qualify_v1('f34fae5e-b5b9-4c82-a6ca-44bf0803020e', 12, 'e375f92b-e507-4c63-a648-477ed64b2d2b', 'english', 's2062 test');
  if (r->>'cases')::int <> 3 or (r->>'agreed')::int <> 3 or r->'passed' <> 'true'::jsonb then raise exception '(3) Charles Sturt changed: %', r - 'details'; end if;
  -- (4)
  if position('english_observation_explain_v1' in pg_get_functiondef('security.engine_module_qualify_v1(uuid,integer,uuid,text,text)'::regprocedure)) = 0 then raise exception '(4) qualify not edited'; end if;
  r := security.engine_module_qualify_v1('fa0e0d13-838a-42ff-b6a3-9cea84bd80b2', 27, 'bfc22740-9ce3-4bad-973e-f26d58041e72', 'english', 's2062 test');
  raise exception 'PROBE 891: %; with why %; total %', (select jsonb_agg(d) from jsonb_array_elements(r->'details') d where d->>'case_id'='891'), (select count(*) from jsonb_array_elements(r->'details') d where d ? 'why'), jsonb_array_length(r->'details');
  if (select count(*) from jsonb_array_elements(r->'details') d where d ? 'why') = 0 then raise exception '(4) no why at all; keys of r: %; cases %, details %', (select jsonb_agg(k) from jsonb_object_keys(r) k), r->>'cases', jsonb_array_length(r->'details'); end if;
  if exists (select from jsonb_array_elements(r->'details') d where d->'observed' = 'null'::jsonb and d->>'why' is null and d#>>'{comparison,verdict}' <> 'out_of_route') then
    raise exception '(4) an English case observed nothing without a reason: %', (select d from jsonb_array_elements(r->'details') d where d->'observed' = 'null'::jsonb and d->>'why' is null and d#>>'{comparison,verdict}' <> 'out_of_route' limit 1); end if;
  raise exception 'CF-DBTEST-PASSED s2062 UNE reason before: %; with supported form: %', w1, w2;
end $t$;
