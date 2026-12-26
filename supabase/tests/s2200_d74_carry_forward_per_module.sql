-- CF-247 s2200 D74-CarryForwardPerModule (COORD-S1 release 253 §1), rolled back. Pure checks of the per-module comparison and decision, on invented
-- reader outputs in the live output shape (no university, course, address or live value is written here):
--   (1) only the English proof and value changed (with rules_sha and the English field fingerprint): fees and intakes carry;
--   (2) one fee amount changed: fees held, intakes carry;
--   (3) the page identity changed: every module held; (3b) rules_sha changed where the outputs carry no field fingerprints: every module held;
--   (4) an unknown key changed: every module held, and the key is named;
--   (5) an item unread on the confirmed build: every module held;
--   (6) only modules the qualification passed may carry; (7) a typed candidate of another field changed: fees carry; (8) a module with no output in
--   the sample is held; (9) the same output with another request id is equal.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  base jsonb := '{"ok": true, "request_id": "r-1", "cricos": "000000A", "cricos_codes": ["000000A"], "text_prep": "t1", "prepared_page_sha256": "p1",
                  "international_view": true, "year_presence": {"fee_years": [2027], "fees_absent": false, "intake_years": [2027], "intakes_absent": false, "target_year": 2027},
                  "fee": {"amount": "100", "currency": "AUD"}, "fee_status": "read", "fee_period": "year", "fee_refused": null,
                  "intakes": [{"date": "2027-02-01", "year": 2027}], "intake_status": "read", "intake_month_only_seen": false,
                  "ielts": {"overall": 6.5}, "closing_date": null, "official_link": null, "delivery": [],
                  "null_reasons": {"closing_date": "absent", "official_link": "absent"},
                  "typed_candidates": [{"v": "typed-candidate-v1", "field": "fees", "holds": []}, {"v": "typed-candidate-v1", "field": "english", "holds": []}],
                  "d74_proof": {"version": "d74-proof-v2", "year": 2027, "rules_sha": "r1",
                                "field_shas": {"fees": "f1", "intakes": "i1", "english": "e1", "deadline": "d1", "duration": "u1", "delivery": "v1"},
                                "identity": {"basis": "cricos_code", "code": "000000A", "course_ids": []},
                                "rows": [{"field": "fees", "amount": "100"}, {"field": "english", "overall": 6.5}, {"field": "intakes", "rows": []}]}}';
  eng jsonb; fee jsonb; ident jsonb; nosha_a jsonb; nosha_b jsonb; unk jsonb; tc jsonb; d jsonb; dec jsonb;
  two text[] := array['fees', 'intakes'];
begin
  -- (9) request id is not compared
  d := security.reader_output_module_diff_v1(base, jsonb_set(base, '{request_id}', '"r-2"'));
  if d->'modules' <> '{}'::jsonb or d->>'page' is not null or d->>'unclassed' is not null then raise exception 's2200 (9): request id compared: %', d; end if;

  -- (1) English only
  eng := jsonb_set(jsonb_set(jsonb_set(jsonb_set(base, '{ielts,overall}', '7'), '{d74_proof,rows,1,overall}', '7'), '{d74_proof,field_shas,english}', '"e2"'), '{d74_proof,rules_sha}', '"r2"');
  d := security.reader_output_module_diff_v1(base, eng);
  if d->'modules'->>'english' is null or d->'modules' ? 'fees' or d->'modules' ? 'intakes' or d->>'page' is not null or d->>'unclassed' is not null then
    raise exception 's2200 (1): English change not held to English: %', d; end if;
  dec := security.carry_forward_module_decision_v1(two, 2, 2, jsonb_build_array(security.reader_output_module_diff_v1(base, base), d));
  if dec->'carry' <> '["fees", "intakes"]'::jsonb or dec->'held' <> '[]'::jsonb then raise exception 's2200 (1): fees and intakes should carry: %', dec; end if;
  if (dec->'receipt'->'fees'->>'identical')::int <> 2 or (dec->'receipt'->'fees'->>'items')::int <> 2 then raise exception 's2200 (1): receipt: %', dec; end if;

  -- (2) one fee amount
  fee := jsonb_set(jsonb_set(base, '{fee,amount}', '"101"'), '{d74_proof,rows,0,amount}', '"101"');
  dec := security.carry_forward_module_decision_v1(two, 2, 2, jsonb_build_array(security.reader_output_module_diff_v1(base, base), security.reader_output_module_diff_v1(base, fee)));
  if dec->'carry' <> '["intakes"]'::jsonb or dec->'held' <> '["fees"]'::jsonb then raise exception 's2200 (2): fees held, intakes carry expected: %', dec; end if;
  if (dec->'receipt'->'fees'->>'identical')::int <> 1 or dec->'receipt'->'fees'->>'first_differing' <> 'd74_proof.rows[fees]' then raise exception 's2200 (2): receipt: %', dec; end if;
  if not (dec->>'held_for_difference')::boolean then raise exception 's2200 (2): a difference should start the s1830 re-qualification: %', dec; end if;

  -- (3) identity
  ident := jsonb_set(base, '{d74_proof,identity,code}', '"000000B"');
  dec := security.carry_forward_module_decision_v1(two, 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, ident)));
  if dec->'carry' <> '[]'::jsonb or dec->>'page_first' <> 'd74_proof.identity' then raise exception 's2200 (3): identity change should hold all: %', dec; end if;
  dec := security.carry_forward_module_decision_v1(two, 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, jsonb_set(base, '{cricos_codes}', '["000000A", "000000C"]'))));
  if dec->'carry' <> '[]'::jsonb then raise exception 's2200 (3): cricos_codes change should hold all: %', dec; end if;
  -- (3b) rules_sha without field fingerprints
  nosha_a := base #- '{d74_proof,field_shas}'; nosha_b := jsonb_set(nosha_a, '{d74_proof,rules_sha}', '"r9"');
  dec := security.carry_forward_module_decision_v1(two, 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(nosha_a, nosha_b)));
  if dec->'carry' <> '[]'::jsonb or dec->>'page_first' <> 'd74_proof.rules_sha' then raise exception 's2200 (3b): rules_sha without fingerprints should hold all: %', dec; end if;

  -- (4) unknown key
  unk := base || '{"s2200_new_key": 1}';
  dec := security.carry_forward_module_decision_v1(two, 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, unk)));
  if dec->'carry' <> '[]'::jsonb or dec->>'unclassed_first' <> 's2200_new_key' then raise exception 's2200 (4): unknown key should hold all and be named: %', dec; end if;
  dec := security.carry_forward_module_decision_v1(two, 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, jsonb_set(base, '{d74_proof,rows}', (base->'d74_proof'->'rows') || '[{"field": "s2200_new_field"}]'))));
  if dec->'carry' <> '[]'::jsonb or dec->>'unclassed_first' <> 'd74_proof.rows[s2200_new_field]' then raise exception 's2200 (4): unknown proof field should hold all: %', dec; end if;

  -- (5) unread item
  dec := security.carry_forward_module_decision_v1(two, 2, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, base)));
  if dec->'carry' <> '[]'::jsonb or dec->'receipt'->'fees'->>'why' <> 'items not yet read on the confirmed build' then raise exception 's2200 (5): unread item should hold all: %', dec; end if;
  if (dec->>'held_for_difference')::boolean then raise exception 's2200 (5): an unread item is not a difference: %', dec; end if;

  -- (6) only passed modules
  dec := security.carry_forward_module_decision_v1(array['fees'], 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, eng)));
  if dec->'carry' <> '["fees"]'::jsonb or dec->'receipt' ? 'intakes' then raise exception 's2200 (6): only fees named: %', dec; end if;
  dec := security.carry_forward_module_decision_v1(array[]::text[], 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, base)));
  if dec->'carry' <> '[]'::jsonb then raise exception 's2200 (6): no module named, nothing carries: %', dec; end if;

  -- (7) typed candidate of another field
  tc := jsonb_set(base, '{typed_candidates,1,holds}', '["audience_unproved"]');
  dec := security.carry_forward_module_decision_v1(two, 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, tc)));
  if dec->'carry' <> '["fees", "intakes"]'::jsonb then raise exception 's2200 (7): an English typed candidate should not hold fees: %', dec; end if;

  -- (8) no output of the module in the sample
  dec := security.carry_forward_module_decision_v1(array['entry'], 1, 1, jsonb_build_array(security.reader_output_module_diff_v1(base, base)));
  if dec->'carry' <> '[]'::jsonb or dec->'receipt'->'entry'->>'why' <> 'no output of this module in the sample' then raise exception 's2200 (8): %', dec; end if;

  raise exception 'CF-DBTEST-PASSED s2200: nine cases';
end $t$;
