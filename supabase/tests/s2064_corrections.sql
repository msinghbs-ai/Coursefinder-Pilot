-- CF-247 s2064 corrections: (1) every s2062 well-typed selector answer is unchanged; (2) malformed known keys and an exclusion without a title are unprovable
-- (null), never true; (3) Charles Sturt v12 still qualifies 3/3/3. Synthetic selectors only. Ends by raising CF-DBTEST-PASSED so the transaction rolls back.
do $t$
declare r jsonb;
begin
  -- (1) s2062 answers
  if security.english_selector_proof_v1('{"study_levels":["doctorate"]}', 'doctorate', 'X') is not true then raise exception '(1) levels'; end if;
  if security.english_selector_proof_v1('{"study_levels":["doctorate"]}', null, 'X') is not null then raise exception '(1) unknown level must stay unknown'; end if;
  if security.english_selector_proof_v1('{"exact_titles":["A","B"]}', 'bachelor', 'B') is not true then raise exception '(1) titles'; end if;
  if security.english_selector_proof_v1('{"exact_titles":"A ; B"}', 'bachelor', 'C') is not false then raise exception '(1) title text'; end if;
  if security.english_selector_proof_v1('{"study_levels":["doctorate"],"exact_titles":["Master of X"]}', 'masters_coursework', 'Master of X') is not true then raise exception '(1) levels or titles'; end if;
  if security.english_selector_proof_v1('{"study_levels":["doctorate"],"exact_titles":["Master of X"]}', 'masters_coursework', 'Master of Y') is not false then raise exception '(1) neither'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":["Bachelor of Z"]}', 'bachelor', 'Bachelor of Z') is not false then raise exception '(1) excluded'; end if;
  if security.english_selector_proof_v1('{"study_levels":["doctorate"],"plus":"Master of X"}', 'doctorate', 'A') is not null then raise exception '(1) unknown key must not be read'; end if;
  -- (2) fail closed
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":{"t":"Bachelor of Z"}}', 'bachelor', 'Bachelor of Y') is not null then raise exception '(2) exclude_titles object'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":5}', 'bachelor', 'Bachelor of Y') is not null then raise exception '(2) exclude_titles number'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":["A",3]}', 'bachelor', 'Bachelor of Y') is not null then raise exception '(2) exclude_titles mixed list'; end if;
  if security.english_selector_proof_v1('{"study_levels":"bachelor"}', 'bachelor', 'X') is not null then raise exception '(2) study_levels text'; end if;
  if security.english_selector_proof_v1('{"study_levels":[{"l":"bachelor"}]}', 'bachelor', 'X') is not null then raise exception '(2) study_levels object element'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exact_titles":{"t":"X"}}', 'bachelor', 'X') is not null then raise exception '(2) exact_titles object in the combined form'; end if;
  if security.english_selector_proof_v1('{"exact_titles":[1,2]}', 'bachelor', 'X') is not null then raise exception '(2) exact_titles numbers'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":["Bachelor of Z"]}', 'bachelor', null) is not null then raise exception '(2) exclusion without a title'; end if;
  if security.english_selector_proof_v1('{"study_levels":["bachelor"],"exclude_titles":"Bachelor of Z"}', 'bachelor', 'Bachelor of Y') is not true then raise exception '(2) a well-typed text exclusion no longer proves'; end if;
  -- (3)
  r := security.engine_module_qualify_v1('f34fae5e-b5b9-4c82-a6ca-44bf0803020e', 12, 'e375f92b-e507-4c63-a648-477ed64b2d2b', 'english', 's2064 test');
  if (r->>'cases')::int <> 3 or (r->>'agreed')::int <> 3 or r->'passed' <> 'true'::jsonb then raise exception '(3) Charles Sturt changed: %', r - 'details'; end if;
  raise exception 'CF-DBTEST-PASSED s2064 corrections';
end $t$;
