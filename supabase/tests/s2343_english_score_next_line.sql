-- Guards: CF-247 s2343 English-ScoreOnNextLine (COORD-S1 release 582 section 7). Run after its own migration (and s2336), then rolled back.
--   (A) invented blocks, the same list the container's twin answers in tests/uat/cf-247-s2343-english-score-next-line-contract.spec.mjs: each form, and every doubt held;
--   (B) stored pages that print the form, picked at run time: every complete block equals a second reading of the same lines written here, and its quote is printed on the page;
--   (C) no one but the owner may call the new function.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; v_got text; c record; x record; r jsonb; o jsonb; v_n int := 0; v_c int := 0; v_h int := 0; v_u jsonb := '{}'; b text; k text; v_seen int;
  v_base constant jsonb := '{"groups": [], "every": [], "conn": "(?:\\s*,\\s*and\\s+|\\s*,\\s*|\\s+and\\s+)", "end_rx": "\\m(AAA|BBB)\\M"}';
  v_cases constant jsonb := $cases$[
    {"n": "each name on its line, its score on the next", "t": "x\nIELTS Academic (International English Language Testing System)\nWriting\n6\nSpeaking\n6.5\nReading\n6\nListening\n7\nOverall band score\n6.5\nCheck your level\n", "want": "6.5/7/6/6/6.5", "q": "IELTS Academic (International English Language Testing System)\nWriting\n6\nSpeaking\n6.5\nReading\n6\nListening\n7\nOverall band score\n6.5"},
    {"n": "the overall on one line, the skills below", "t": "IELTS: International English Language Testing System (Academic)\nOverall score requirement : 7.0\nReading\n6.5\nWriting\n6.5\nSpeaking\n6.5\nListening\n6.5\nAAA: Another Test\nOverall score requirement : 130\n", "want": "7/6.5/6.5/6.5/6.5"},
    {"n": "the overall alone under the name, then one line for the skills", "t": "IELTS\n6.5\nwith writing 6.0; speaking 6.0; reading 6.5; listening 6.0\nAAA\n58\n", "want": "6.5/6/6.5/6/6"},
    {"n": "the overall alone under the name, then a list with and", "t": "IELTS\n6.5\nwriting 6.0, speaking 6.0, reading 6.5 and listening 6.0\n", "want": "6.5/6/6.5/6/6"},
    {"n": "lower case, empty lines and spaces between", "t": "IELTS\noverall\n 7.0 \n\nSpeaking\n6.5\nWriting\n6.5\n\nListening\n6.5\nReading\n6.5\nBBB\noverall\n65\n", "want": "7/6.5/6.5/6.5/6.5"},
    {"n": "only an overall score: no block", "t": "IELTS\noverall\n6.0\nBBB\noverall\n50\n", "want": null},
    {"n": "two skills missing: held", "t": "IELTS\noverall\n6.0\nSpeaking\n6.0\nWriting\n6.0\nBBB\noverall\n50\n", "want": "held:6"},
    {"n": "held, and no later statement is taken instead", "t": "IELTS\noverall\n6.0\nSpeaking\n6.0\nWriting\n6.0\nBBB\n50\nIELTS overall 5.5, reading 5.0, writing 5.0, speaking 5.0, listening 5.0", "want": "held:6"},
    {"n": "no overall score: held", "t": "IELTS\nReading\n6.0\nWriting\n6.0\nSpeaking\n6.0\nListening\n6.0\nMore\n", "want": "held:null"},
    {"n": "a skill named twice: held", "t": "IELTS\nOverall\n6.5\nReading\n6.0\nWriting\n6.0\nSpeaking\n6.0\nListening\n6.0\nReading\n6.5\n", "want": "held:6.5"},
    {"n": "two overall scores: held", "t": "IELTS\nOverall\n6.5\nReading\n6.0\nWriting\n6.0\nSpeaking\n6.0\nListening\n6.0\nOverall\n7.0\n", "want": "held:6.5"},
    {"n": "a second list behind other words, the same test: held", "t": "IELTS\nOverall\n6.5\nReading\n6.0\nWriting\n6.0\nSpeaking\n6.0\nListening\n6.0\nFor teaching\nOverall\n7.5\n", "want": "held:6.5"},
    {"n": "a second list that belongs to the next test", "t": "IELTS\nOverall\n6.5\nReading\n6.0\nWriting\n6.0\nSpeaking\n6.0\nListening\n6.0\nAAA\nOverall\n58\nReading\n50\n", "want": "6.5/6/6/6/6"},
    {"n": "a skill with words in the place of its score: held", "t": "IELTS\nOverall\n6.5\nReading\nN/A\nWriting\n6.0\nSpeaking\n6.0\nListening\n6.0\n", "want": "held:6.5"},
    {"n": "names with no score at all: no block", "t": "IELTS\nListening\nReading\nWriting\nSpeaking\n", "want": null},
    {"n": "a skill above the overall score: held", "t": "IELTS\nOverall\n6.0\nReading\n6.5\nWriting\n7.0\nSpeaking\n6.5\nListening\n6.5\n", "want": "held:6"},
    {"n": "a number that is no band: held", "t": "IELTS\nOverall\n6.5\nReading\n60\nWriting\n6.0\nSpeaking\n6.0\nListening\n6.0\n", "want": "held:6.5"},
    {"n": "a name line with a score is not this form", "t": "IELTS overall 6.5, no band less than 6.0\nMore\n", "want": "6.5/6/6/6/6"},
    {"n": "two scales of one test under their own words: no block", "test": "PTE", "t": "PTE Academic\nScale one\nOverall\n58\nReading\n50\nWriting\n50\nSpeaking\n50\nListening\n50\n", "want": null},
    {"n": "another test, the same form", "test": "PTE", "t": "PTE Academic\nOverall\n58\nReading\n50\nWriting\n51\nSpeaking\n52\nListening\n53\n", "want": "58/53/50/51/52"},
    {"n": "another test, two skills missing: held", "test": "PTE", "t": "PTE Academic\nOverall\n58\nReading\n50\nWriting\n51\n", "want": "held:58"}
  ]$cases$;
begin
  -- (A)
  for c in select y.c->>'n' n, y.c->>'t' t, y.c->>'want' want, y.c->>'q' q, y.c->>'test' test from jsonb_array_elements(v_cases) y(c) loop
    r := case when c.test is null then security.ielts_named_block_v2(c.t, v_base) else security.english_test_named_block_v2(c.t, c.test, null) end;
    v_got := case when r is null then null when (r->>'complete')::boolean then concat_ws('/', (r->>'overall')::float, (r->>'listening')::float, (r->>'reading')::float, (r->>'writing')::float, (r->>'speaking')::float)
                  else 'held:' || coalesce(((r->>'overall')::float)::text, 'null') end;
    if (c.want is null and coalesce((r->>'complete')::boolean, false)) or (c.want is not null and v_got is distinct from c.want) then raise exception '(A) %: % and not % (%)', c.n, v_got, c.want, r; end if;
    if c.q is not null and r->>'quote' is distinct from c.q then raise exception '(A) %: quote %', c.n, r->>'quote'; end if;
    if r is not null and not security.gdam_printed_v1(c.t, r->>'quote') then raise exception '(A) %: the quote is not printed', c.n; end if;
    v_n := v_n + 1;
  end loop;
  v_say := v_say || format('(A) %s blocks', v_n);

  -- (B)
  v_seen := 0;
  for x in select g.course_id, c2.provider_id pid, z.txt from pipeline.coverage_course_pages g join catalogue.courses c2 on c2.id = g.course_id and c2.lifecycle_status = 'active'
             cross join lateral (select t.output->>'text' txt from pipeline.reader_job_results t where t.evidence_id = g.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1) z
            where g.status = 'bound' and z.txt ~ 'IELTS[^\n0-9]*\n(?:[^\n]*\n){0,3}[ ]*(?:Reading|Writing|Speaking|Listening)[ ]*\n[ ]*[4-9]' limit 700 loop  -- fixed: for the time limit
    exit when clock_timestamp() > v_t0 + interval '75 seconds';
    v_seen := v_seen + 1;
    r := security.ielts_named_block_v2(x.txt, security.ielts_block_rules_v2(x.pid));
    if r is not null and not security.gdam_printed_v1(x.txt, r->>'quote') then raise exception '(B) a quote is not on its page: %', r; end if;
    if coalesce((r->>'complete')::boolean, false) then
      -- a second reading: the lines from the name to the next line that is neither a name nor a score, each name with the number behind it
      b := substr(x.txt, strpos(x.txt, r->>'quote'), 400);
      select jsonb_object_agg(lower(m.y[1]), m.y[2]::numeric) into o from regexp_matches(r->>'quote', '(Overall|Listening|Reading|Writing|Speaking)[^0-9\n]*\s+([0-9](?:[.][05])?)(?![0-9.])', 'gi') m(y);
      if r->>'quote' ~ '\n' and (o->>'overall' is distinct from null and ((o->>'overall')::numeric <> (r->>'overall')::numeric or (o->>'listening')::numeric is distinct from (r->>'listening')::numeric
         or (o->>'reading')::numeric is distinct from (r->>'reading')::numeric or (o->>'writing')::numeric is distinct from (r->>'writing')::numeric or (o->>'speaking')::numeric is distinct from (r->>'speaking')::numeric)) then
        raise exception '(B) read % and printed %', r, o; end if;
      v_c := v_c + 1; v_u := v_u || jsonb_build_object(x.pid::text, coalesce((v_u->>x.pid::text)::int, 0) + 1);
    else v_h := v_h + 1; end if;
  end loop;
  if v_c < 200 then raise exception '(B) only % of % pages read', v_c, v_seen; end if;
  v_say := v_say || format('(B) %s stored pages print the form, %s complete at %s universities, %s held', v_seen, v_c, (select count(*) from jsonb_object_keys(v_u)), v_h);

  -- (C)
  k := 'security.english_stacked_scores_v1(text,text,text,text,boolean,jsonb)';
  if has_function_privilege('anon', k, 'execute') or has_function_privilege('authenticated', k, 'execute') or has_function_privilege('service_role', k, 'execute') then raise exception '(C) % may be called by others', k; end if;
  raise exception 'CF-DBTEST-PASSED s2343 in % s: %', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1), array_to_string(v_say, '; ');
end $t$;
