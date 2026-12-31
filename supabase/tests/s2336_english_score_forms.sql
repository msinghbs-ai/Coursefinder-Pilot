-- Guards: CF-247 s2336, six printed forms of an English score (COORD-S1 releases 558, 559 and 566). Run after its own migration, then rolled back.
--   (A) invented sentences, the same list the container's twin answers in tests/uat/cf-247-s2336-english-score-forms-contract.spec.mjs: each form, and what must not be read;
--   (B) a rules object carries a new part only where its key is set: no university has one today, and one key set for a university picked at run time moves its English fingerprints only;
--   (C) the keys take only values that fit them;
--   (D) on stored pages picked at run time the block is read in time, and every quote is printed on its own page;
--   (E) no one but the owner may call the new functions.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; v_prov uuid; v_year int := security.d74_reporting_year_v1(); v_n int := 0; v_c int := 0; v_new int := 0; v_got text; c record; x record; r jsonb; s jsonb; s2 jsonb; k text;
  v_base constant jsonb := '{"groups": [], "every": [], "conn": "(?:\\s*,\\s*and\\s+|\\s*,\\s*|\\s+and\\s+)", "end_rx": "\\m(AAA|BBB)\\M"}';
  v_cases constant jsonb := $cases$[
    {"n": "table row", "t": "Intro\nTest Overall Score Reading Writing Listening Speaking\nIELTS Academic 7.0 6.5 7.0 6.0 6.5\nMore", "want": "7/6/6.5/7/6.5", "q": "Test Overall Score Reading Writing Listening Speaking\nIELTS Academic 7.0 6.5 7.0 6.0 6.5"},
    {"n": "table row, another header order", "t": "x\nTest Overall Listening Reading Writing Speaking\n\nIELTS Academic 7.0 6.5 7.0 6.0 6.0\n", "want": "7/6.5/7/6/6"},
    {"n": "a header without one skill", "t": "x\nTest Overall Reading Writing Listening\nIELTS Academic 7.0 6.5 7.0 6.0 6.0\n", "want": null},
    {"n": "a header naming a skill twice", "t": "x\nTest Overall Reading Reading Writing Listening Speaking\nIELTS Academic 7.0 6.5 7.0 6.0 6.0\n", "want": null},
    {"n": "a header with a number", "t": "x\nTest 2 Overall Reading Writing Listening Speaking\nIELTS Academic 7.0 6.5 7.0 6.0 6.0\n", "want": null},
    {"n": "four scores under five names", "t": "x\nTest Overall Reading Writing Listening Speaking\nIELTS Academic 7.0 6.5 7.0 6.0\n", "want": null},
    {"n": "every skill above the overall score", "t": "x\nTest Overall Reading Writing Listening Speaking\nIELTS Academic 6.0 6.5 7.0 6.5 6.5\n", "want": null},
    {"n": "list behind semicolons", "t": "IELTS overall 6.5; reading 6; writing 6.5; speaking 6; listening 6. For others see below", "want": "6.5/6/6/6.5/6", "q": "IELTS overall 6.5; reading 6; writing 6.5; speaking 6; listening 6."},
    {"n": "another clause behind the semicolon", "t": "IELTS overall 6.5, no band less than 6.0; see the list of tests", "want": "6.5/6/6/6/6", "q": "IELTS overall 6.5, no band less than 6.0"},
    {"n": "a skill without a score behind the semicolon", "t": "IELTS overall 6.5; reading and writing are tested", "want": null},
    {"n": "a list behind a semicolon fills no skill from an every-band value", "t": "IELTS overall 7.0 with no band below 6.5; writing 7.0", "want": "held:7"},
    {"n": "speaking countries", "t": "IELTS overall 6.5 with no band less than 6.0\nStudents from English-speaking countries need no test.", "want": "6.5/6/6/6/6"},
    {"n": "speaking countries, another hyphen", "t": "IELTS overall 6.5 with no band less than 6.0 for non English\u2011Speaking applicants", "want": "6.5/6/6/6/6", "q": "IELTS overall 6.5 with no band less than 6.0 for non English\u2011Speaking applicants"},
    {"n": "the band itself still holds", "t": "IELTS overall 6.5 with no band less than 6.0\nSpeaking must be higher.", "want": "held:6.5"},
    {"n": "score on the line above", "t": "Tests\n6.5\nOverall score for IELTS (Academic), with minimum band scores: Listening 6.5, Reading 6.5, Writing 6.0 and Speaking 6.0", "r": {"above": "(overall\\s+score\\s+for)"}, "want": "6.5/6.5/6.5/6/6", "q": "6.5\nOverall score for IELTS (Academic), with minimum band scores: Listening 6.5, Reading 6.5, Writing 6.0 and Speaking 6.0"},
    {"n": "score on the line above, no rule", "t": "Tests\n6.5\nOverall score for IELTS (Academic), with minimum band scores: Listening 6.5, Reading 6.5, Writing 6.0 and Speaking 6.0", "want": null},
    {"n": "the line above says more than a score", "t": "Tests\nAAA 6.5\nOverall score for IELTS (Academic), with minimum band scores: Listening 6.5, Reading 6.5, Writing 6.0 and Speaking 6.0", "r": {"above": "(overall\\s+score\\s+for)"}, "want": null},
    {"n": "words before the score", "t": "IELTS (Academic) score of 7.0 with no band less than 6.5", "r": {"after": "((?:\\s*\\(Academic\\))?\\s+score\\s+of\\s+{n})"}, "want": "7/6.5/6.5/6.5/6.5"},
    {"n": "words before the score, no rule", "t": "IELTS (Academic) score of 7.0 with no band less than 6.5", "want": null},
    {"n": "the form starts at the name", "t": "IELTS tests differ: a score of 7.0 with no band less than 6.5", "r": {"after": "((?:\\s*\\(Academic\\))?\\s+score\\s+of\\s+{n})"}, "want": null},
    {"n": "skills before their score", "t": "IELTS overall 7.5 (Writing and Reading no band less than 7.0, Listening and Speaking no band less than 7.5)", "r": {"list_score": "(no\\s+band\\s+less\\s+than)"}, "want": "7.5/7.5/7/7/7.5"},
    {"n": "one skill before its score is not every band", "t": "IELTS overall 7.5 (Writing no band less than 7.0)", "r": {"list_score": "(no\\s+band\\s+less\\s+than)"}, "want": "held:7.5"},
    {"n": "another word for a band", "t": "IELTS 7.0 with written 7.0 and no band less than 6.5", "r": {"alias": {"written": "writing"}}, "want": "7/6.5/6.5/7/6.5", "q": "IELTS 7.0 with written 7.0 and no band less than 6.5"},
    {"n": "a word that names no band holds", "t": "IELTS 7.0 with written 7.0 and no band less than 6.5", "want": "held:7"},
    {"n": "the same word without a score", "t": "IELTS 7.0 with no band less than 6.5\nSend a written application.", "r": {"alias": {"written": "writing"}}, "want": "7/6.5/6.5/6.5/6.5"},
    {"n": "the word with a score on the next line", "t": "IELTS 7.0 with no band less than 6.5\nA written component of 7.0 is needed.", "r": {"alias": {"written": "writing"}}, "want": "held:7"},
    {"n": "two statements in one block, the later one is not taken", "t": "IELTS 5.5 (no band less than 5.0), pathway: IELTS 5.0 (no band less than 5.0)", "want": "held:5.5"}
  ]$cases$;
begin
  -- (A)
  for c in select e.value->>'n' n, e.value->>'t' t, coalesce(e.value->'r', '{}'::jsonb) r, e.value->>'want' want, e.value->>'q' q from jsonb_array_elements(v_cases) e loop
    r := security.ielts_named_block_v2(c.t, v_base || c.r);
    v_got := case when r is null then null when r->>'complete' = 'true' then concat_ws('/', trim_scale((r->>'overall')::numeric), trim_scale((r->>'listening')::numeric), trim_scale((r->>'reading')::numeric), trim_scale((r->>'writing')::numeric), trim_scale((r->>'speaking')::numeric))
                  else 'held:' || trim_scale((r->>'overall')::numeric) end;
    -- a block with an overall and no band words is no reading at all: null; one that names bands in part is held
    if v_got is distinct from c.want and not (c.want is null and coalesce(r->>'complete', 'false') = 'false') then raise exception '(A) %: % and not %', c.n, r, c.want; end if;
    if c.q is not null and r->>'quote' is distinct from c.q then raise exception '(A) %: the quote is "%"', c.n, r->>'quote'; end if;
    if r is not null and not security.gdam_printed_v1(c.t, r->>'quote') then raise exception '(A) %: the quote is not on the page', c.n; end if;
    v_n := v_n + 1;
  end loop;
  v_say := v_say || format('(A) %s cases', v_n);

  -- (B)
  select count(*) into v_n from (select p.id from catalogue.providers p where p.lifecycle_status = 'active' order by md5(p.id::text) limit 60) p where security.english_block_forms_v1(p.id) <> '{}'::jsonb;  -- fixed: a sample
  if v_n <> 0 then raise exception '(B) % universities carry a new part', v_n; end if;
  select r0.provider_id into v_prov from pipeline.reader_rules r0 where r0.field = 'english' and r0.rule_key = 'tests' and r0.scope = 'provider' and r0.state = 'active'
     and exists (select from jsonb_array_elements_text(r0.value) t where upper(t) <> 'IELTS') order by r0.id limit 1;
  if v_prov is null then raise exception 's2336 setup: no university names another test'; end if;
  s := security.d74_proof_snapshot_v1(v_prov, v_year);
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason) values
    ('provider', v_prov, 'english', 'score_above_name_patterns', '["overall\\s+score\\s+for"]', 'active', 'rolled-back test s2336'),
    ('provider', v_prov, 'english', 'score_after_name_patterns', '["\\s+score\\s+of\\s+{n}"]', 'active', 'rolled-back test s2336'),
    ('provider', v_prov, 'english', 'band_list_score_patterns', '["no\\s+band\\s+less\\s+than"]', 'active', 'rolled-back test s2336'),
    ('provider', v_prov, 'english', 'band_alias_words', '["written=writing"]', 'active', 'rolled-back test s2336');
  r := security.english_block_forms_v1(v_prov);
  if r is distinct from '{"above": "(overall\\s+score\\s+for)", "after": "(\\s+score\\s+of\\s+{n})", "list_score": "(no\\s+band\\s+less\\s+than)", "alias": {"written": "writing"}}'::jsonb then raise exception '(B) the parts are %', r; end if;
  s2 := security.d74_proof_snapshot_v1(v_prov, v_year);
  if security.d74_proof_snapshot_v2(v_prov, v_year, s2->'year_context', null) is distinct from s2 then raise exception '(B) the two snapshots differ'; end if;
  if not s2->'ielts_block' @> r or s2->'ielts_block' is distinct from security.ielts_block_rules_v2(v_prov) then raise exception '(B) the snapshot''s rules are not the reader''s: %', s2->'ielts_block'; end if;
  for k in select f.key from jsonb_each_text(s->'field_shas') f loop
    if (s2->'field_shas'->>k is distinct from s->'field_shas'->>k) <> (k = 'english') then raise exception '(B) the fingerprint of % %', k, case when k = 'english' then 'did not move' else 'moved' end; end if;
  end loop;
  v_say := v_say || format('(B) %s fingerprints, only the English one moves', (select count(*) from jsonb_object_keys(s->'field_shas')));

  -- (C)
  perform security.reader_rule_check_v1('english', 'band_alias_words', '["written=writing", "writ(?:e|ten)=writing"]', v_prov);
  for x in select * from (values ('band_alias_words', '["written=essay"]'::jsonb), ('band_alias_words', '["written"]'::jsonb), ('band_alias_words', '["(written=writing"]'::jsonb), ('score_after_name_patterns', '["score of"]'::jsonb), ('score_above_name_patterns', '["(overall"]'::jsonb)) v(key, value) loop
    begin
      perform security.reader_rule_check_v1('english', x.key, x.value, v_prov); v_got := 'taken';
    exception when sqlstate '22023' then v_got := 'refused'; end;
    if v_got <> 'refused' then raise exception '(C) % takes %', x.key, x.value; end if;
  end loop;

  -- (D)
  v_n := 0;
  for x in select t.output->>'text' txt from pipeline.reader_job_results t where t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 250 loop  -- fixed: the newest copies, for the time limit
    continue when strpos(x.txt, 'IELTS') = 0;
    exit when clock_timestamp() > v_t0 + interval '70 seconds';
    r := security.ielts_named_block_v2(x.txt, security.ielts_block_rules_v2(null)); v_n := v_n + 1;
    if r->>'complete' = 'true' then
      v_c := v_c + 1;
      if r->>'quote' ~ '\n' or strpos(r->>'quote', ';') > 0 then v_new := v_new + 1; end if;
    end if;
    if r is not null and not security.gdam_printed_v1(x.txt, r->>'quote') then raise exception '(D) a quote is not on its page: %', r; end if;
    if r->>'quote' ~ ('[' || chr(57344) || chr(57345) || ']') then raise exception '(D) a letter was not put back'; end if;
  end loop;
  if v_n < 10 then raise exception 's2336 setup: only % stored pages name the test', v_n; end if;
  v_say := v_say || format('(D) %s pages read, %s complete, %s of them a table or a list', v_n, v_c, v_new);

  -- (E)
  foreach k in array array['security.english_speakers_masked_v1(text)', 'security.english_speakers_shown_v1(text)', 'security.english_band_aliases_v1(text,jsonb)', 'security.english_block_forms_v1(uuid,jsonb)'] loop
    if has_function_privilege('anon', k, 'execute') or has_function_privilege('authenticated', k, 'execute') or has_function_privilege('service_role', k, 'execute') then raise exception '(E) % may be called by others', k; end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2336 in % s: %', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1), array_to_string(v_say, '; ');
end $t$;
