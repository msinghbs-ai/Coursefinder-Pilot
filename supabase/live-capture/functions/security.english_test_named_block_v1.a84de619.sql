CREATE OR REPLACE FUNCTION security.english_test_named_block_v1(p_text text, p_test text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
-- s1844 (S1ENG-20261208-057 E1 part two): the first complete named PTE, TOEFL iBT or OET score block of a page, read deterministically from its
-- own words, beside security.ielts_named_block_v1. Answers {test, overall, listening, reading, writing, speaking, quote, complete: true};
-- {complete: false, overall, named, quote} when the block names its bands only in part; null when the page has no score for the test.
-- A band takes a value only from words naming it, or from a rule the block states for every band; no default is ever copied. OET has no
-- overall score, so its four bands alone make it complete.
declare
  lab text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'block_label_patterns_' || lower(p_test), null), 'alternation');  -- PR-B B7
  nxt constant text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'test_block_end_names', null), 'words');  -- PR-B B7
  n constant text := '([0-9]{1,3}(?:[.][05])?)(?!\.?[0-9])';
  comp constant text := '(listening|reading|writing|speaking)';
  t text := coalesce(p_text, ''); start int := 1; pos int; len int; win text; m text[]; vals jsonb; overall numeric; uniform numeric;
  c text; k text; partial jsonb; cut int;
  groups text[]; conn text; cnc constant text := '(?:listening|reading|writing|speaking)';  -- PR-B B3: band-group wording from reader rules
  skip_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'test_label_skip_patterns', null), 'alternation');  -- PR-B B7
  -- CF-247 universal English reader: a score printed before the name
  lead_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_patterns', null), 'alternation');
  owner_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_owner_patterns', null), 'alternation');
  pre text; lm text[]; lead_txt text;
begin
  if lab is null then return null; end if;
  select array_agg(x order by o) into groups from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'test_band_group_patterns', null)) = 'array'
    then security.reader_rule_v1(null, 'english', 'test_band_group_patterns', null) else '[]'::jsonb end) with ordinality t(x, o);
  conn := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation');
  loop
    pos := regexp_instr(t, lab, start, 1, 0, 'i');
    exit when pos = 0;
    len := regexp_instr(t, lab, start, 1, 1, 'i') - pos;
    start := pos + len;
    win := substr(t, pos, 500);  -- fixed: the words that follow the label (one block)
    if skip_rx is not null and substr(win, len + 1) ~* ('^\s+' || skip_rx || '\M') then continue; end if;
    -- the block ends at the next test, the end of its line, or a semicolon
    cut := regexp_instr(substr(win, len + 1), nxt, 1, 1, 0, 'i');
    if cut > 0 then win := left(win, len + cut - 1); end if;
    if strpos(win, chr(10)) > 0 then win := left(win, strpos(win, chr(10)) - 1); end if;
    if strpos(win, ';') > 0 then win := left(win, strpos(win, ';') - 1); end if;
    win := btrim(win);
    overall := null; uniform := null; vals := '{}'::jsonb;
    m := regexp_match(win, '(?:overall|total)(?:\s+(?:band|score))?(?:\s+score)?(?:\s+(?:of|is))?\s*:?\s*' || n, 'i');
    if m is null then m := regexp_match(win, n || '\s*(?:[(]\s*)?(?:overall|total)', 'i'); end if;
    if m is null then
      m := regexp_match(substr(win, len + 1), '^\s*(?:[(]?Academic[)]?)?\s*[:-]?\s*(?:(?:a\s+)?minimum(?:\s+score)?(?:\s+of)?\s*)?' || n || '(?!\s+(?:for|in)\s)', 'i');
    end if;
    -- CF-247 universal English reader (APPROVED BY NAME, Platform Admin 10 Dec 2026 23:08 AEDT): no overall after the name, so the score printed
    -- just before it on its line, in a form english.score_lead_patterns names, unless what precedes that score owns it (english.score_lead_owner_patterns)
    lead_txt := null;
    if m is null and lead_rx is not null and owner_rx is not null then
      pre := substr(t, greatest(1, pos - 120), pos - greatest(1, pos - 120));  -- fixed: the words before the label (one line)
      pre := regexp_replace(pre, '^.*\n', '');
      lm := regexp_match(pre, replace(lead_rx, '{n}', '(?<![0-9.])' || n) || '$', 'i');
      if lm is not null and not coalesce(left(pre, length(pre) - length(lm[1])) ~* (owner_rx || '$'), false) then
        lead_txt := lm[1];
        m := array[(select x from unnest(lm[2:]) x where x is not null limit 1)];
      end if;
    end if;
    if m is not null then overall := m[1]::numeric; end if;
    -- a value named for listed bands ("350 in the listening and writing components")
    for m in select regexp_matches(win, replace(g, '{n}', n) || '(' || cnc || '(?:' || conn || cnc || ')+)', 'gi') from unnest(groups) g where conn is not null loop
      for c in select lower(x[1]) from regexp_matches(m[2], comp, 'gi') x loop vals := vals || jsonb_build_object(c, m[1]::numeric); end loop;
    end loop;
    -- "58 for listening", "6.5 in the writing", "Listening 22", "reading: 59"
    for m in select regexp_matches(win, n || '\s+(?:for|in)\s+(?:the\s+)?' || comp, 'gi') loop
      if not vals ? lower(m[2]) then vals := vals || jsonb_build_object(lower(m[2]), m[1]::numeric); end if;
    end loop;
    for m in select regexp_matches(win, '\m' || comp || '(?:\s+(?:band|score|section|component))?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || n, 'gi') loop
      if not vals ? lower(m[1]) then vals := vals || jsonb_build_object(lower(m[1]), m[2]::numeric); end if;
    end loop;
    -- a rule stated for every band
    m := regexp_match(win, '(?:no\s+(?:individual\s+)?(?:band|section|component|skill|sub-?score|score|communicative\s+skill)s?(?:\s+score)?\s+(?:less|lower|below)(?:\s+than)?|\m(?:each|all|every)\s+(?:of\s+the\s+)?(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\s+skills?)(?:\s+(?:score|of|at|minimum|at\s+least))*\s*:?)\s*' || n, 'i');
    if m is null then
      m := regexp_match(win, n || '\s+in\s+(?:each|all|every)(?:\s+(?:four|4))?\s+(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\s+skills?)(?!\s+of)', 'i');
    end if;
    if m is not null then uniform := m[1]::numeric; end if;
    if uniform is not null then
      foreach k in array array['listening', 'reading', 'writing', 'speaking'] loop
        if not vals ? k then vals := vals || jsonb_build_object(k, uniform); end if;
      end loop;
    end if;
    if (select count(*) from jsonb_object_keys(vals)) = 4 and (overall is not null or upper(p_test) = 'OET') then
      return jsonb_build_object('test', upper(p_test), 'complete', true, 'overall', overall, 'quote', coalesce(lead_txt, '') || win) || vals;
    elsif partial is null and (overall is not null or vals <> '{}'::jsonb) then
      partial := jsonb_build_object('test', upper(p_test), 'complete', false, 'overall', overall, 'quote', coalesce(lead_txt, '') || win, 'named', vals);
    end if;
  end loop;
  return partial;
end $function$
