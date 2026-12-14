CREATE OR REPLACE FUNCTION security.ielts_named_block_v2(p_text text, p_rules jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
-- s1752 (ENG-20261207-110, COORD-20261207-324): the complete named IELTS score block of a page, read deterministically from its own words.
-- Answers the first complete block {overall, listening, reading, writing, speaking, lowest, quote, complete: true}; when a block names its scores only
-- in part (a truncated or partly labelled band set), {complete: false, reason: IELTS_BLOCK_INCOMPLETE, quote}; null when the page has no IELTS score.
-- A component takes a value only from words naming it, or from a rule the block states for every component; no default is ever copied.
declare
  b constant text := '([4-9](?:[.][05])?)(?!\.?[0-9])';
  comp constant text := '(listening|reading|writing|speaking)';
  at int := 0; rest text := coalesce(p_text, ''); pos int; win text; cut int; m text[]; v jsonb; uniform numeric; overall numeric;
  vals jsonb; c text; partial jsonb; lowest numeric; k text; lines text[]; i int;
  groups text[]; conn text; cnc constant text := '(?:listening|reading|writing|speaking)';  -- PR-B B3: band-group wording from reader rules
  skip_rx text; end_rx text;  -- PR-B B7: skip words and block-end test names from reader rules
  lead_rx text; owner_rx text; pre text; lm text[]; lead_txt text;  -- CF-247 universal English reader: a score printed before the name
begin
  -- CF-247 PR L: the four rule values come from p_rules (security.ielts_block_rules_v1, read once by the caller)
  select array_agg(x order by o) into groups from jsonb_array_elements_text(case when jsonb_typeof(p_rules->'groups') = 'array' then p_rules->'groups' else '[]'::jsonb end) with ordinality t(x, o);
  conn := p_rules->>'conn';
  skip_rx := p_rules->>'skip_rx';
  end_rx := p_rules->>'end_rx';
  lead_rx := p_rules->>'lead'; owner_rx := p_rules->>'owner_rx';
  loop
    pos := strpos(substr(rest, at + 1), 'IELTS');
    exit when pos = 0;
    at := at + pos;
    win := substr(rest, at, 400);  -- fixed: the words that follow the label (one block)
    if skip_rx is not null and win ~* ('^IELTS[- ]?' || skip_rx) then continue; end if;
    -- the block ends at the next test, the end of the line or list item, or the end of its sentence
    -- one line; a score table printed one named score per line ("IELTS Overall 6.5", "IELTS Reading 6", ...) keeps its following score lines
    lines := string_to_array(win, chr(10));
    win := lines[1];
    if lines[1] ~* ('^IELTS\s+(?:Academic\s+)?(?:Overall|Listening|Reading|Writing|Speaking)(?:\s+(?:band|score))?\s*:?\s*' || b || '\s*$') then
      i := 2;
      while i <= coalesce(array_length(lines, 1), 0) - 1
            and lines[i] ~* ('^\s*(?:IELTS\s+)?(?:Academic\s+)?(?:Overall|Listening|Reading|Writing|Speaking)(?:\s+(?:band|score))?\s*:?\s*' || b || '\s*$') loop
        win := win || chr(10) || lines[i]; i := i + 1;
      end loop;
    end if;
    m := case when end_rx is null then null else regexp_match(substr(win, 6), end_rx) end;
    if m is not null then win := left(win, 5 + strpos(substr(win, 6), m[1]) - 1); end if;
    if strpos(win, ';') > 0 then win := left(win, strpos(win, ';') - 1); end if;
    m := regexp_match(win, '^(.*?[.])\s+[A-Z]');
    if m is not null then win := m[1]; end if;
    win := btrim(win);
    overall := null; uniform := null; vals := '{}'::jsonb;
    m := regexp_match(win, 'overall(?:\s+band)?(?:\s+(?:minimum|min[.]?))?(?:\s+(?:band\s+)?score)?(?:\s+(?:of|is))?\s*:?\s*' || b, 'i');
    if m is null then m := regexp_match(win, b || '\s*(?:[(]\s*)?overall', 'i'); end if;
    if m is null then m := regexp_match(win, '^IELTS(?:\s*[(]?(?:Academic)[)]?)?\s*:?\s*(?:of\s*)?' || b || '\s*(?:[(,;]|$|\s+with|\s+and|\s+overall)', 'i'); end if;
    -- CF-247 universal English reader (APPROVED BY NAME, Platform Admin 10 Dec 2026 23:08 AEDT): no overall after the name, so the score printed
    -- just before it on its line, in a form english.score_lead_patterns names, unless what precedes that score owns it (english.score_lead_owner_patterns)
    lead_txt := null;
    if m is null and lead_rx is not null and owner_rx is not null then
      pre := substr(rest, greatest(1, at - 120), at - greatest(1, at - 120));  -- fixed: the words before the label (one line)
      pre := regexp_replace(pre, '^.*\n', '');
      lm := regexp_match(pre, replace(lead_rx, '{n}', '(?<![0-9.])' || b) || '$', 'i');
      if lm is not null and not coalesce(left(pre, length(pre) - length(lm[1])) ~* (owner_rx || '$'), false) then
        lead_txt := lm[1];
        m := array[(select x from unnest(lm[2:]) x where x is not null limit 1)];
      end if;
    end if;
    continue when m is null;
    overall := m[1]::numeric;
    -- a rule stated for every component
    m := regexp_match(win, '(?:no\s+(?:individual\s+)?(?:band|sub-?score|component|section|skill|sub-?test)(?:\s+score)?s?\s+(?:less|lower|below)(?:\s+than)?|with\s+no\s+band(?:\s+score)?\s+below|\m(?:each|all)\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?:\s+(?:score|at|of|minimum|at\s+least))*\s*:?)\s*' || b, 'i');
    if m is null then
      m := regexp_match(win, b || '\s+in\s+(?:each|all|every)(?:\s+(?:four|4))?\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?!\s+of)', 'i');
    end if;
    if m is not null then uniform := m[1]::numeric; end if;
    -- a value named for listed components ("7.0 in each of the three components of listening, reading and speaking")
    for m in select regexp_matches(win, replace(g, '{n}', b) || '(' || cnc || '(?:' || conn || cnc || ')+)', 'gi') from unnest(groups) g where conn is not null loop
      for c in select lower(x[1]) from regexp_matches(m[2], comp, 'gi') x loop vals := vals || jsonb_build_object(c, m[1]::numeric); end loop;
    end loop;
    -- "6.5 in the writing component", "Writing 6.0", "listening: 6.5", "reading of 6"
    for m in select regexp_matches(win, b || '\s+in\s+the\s+' || comp || '\s+(?:component|band|section|sub-?test|skill)', 'gi') loop
      vals := vals || jsonb_build_object(lower(m[2]), m[1]::numeric);
    end loop;
    for m in select regexp_matches(win, '\m' || comp || '\s*(?:band|score|section)?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || b, 'gi') loop
      if not vals ? lower(m[1]) then vals := vals || jsonb_build_object(lower(m[1]), m[2]::numeric); end if;
    end loop;
    if uniform is not null then
      foreach k in array array['listening', 'reading', 'writing', 'speaking'] loop
        if not vals ? k then vals := vals || jsonb_build_object(k, uniform); end if;
      end loop;
    end if;
    if (select count(*) from jsonb_object_keys(vals)) = 4 then
      select min(value::numeric) into lowest from jsonb_each_text(vals);
      if overall between 4 and 9 and lowest between 4 and overall then
        return jsonb_build_object('complete', true, 'overall', overall, 'lowest', lowest, 'quote', coalesce(lead_txt, '') || win) || vals;
      end if;
    elsif partial is null and (win ~* '\m(listening|reading|writing|speaking|band|component|section|sub-?test|skill)s?\M') then
      partial := jsonb_build_object('complete', false, 'reason', 'IELTS_BLOCK_INCOMPLETE', 'overall', overall, 'quote', coalesce(lead_txt, '') || win, 'named', vals);
    end if;
  end loop;
  return partial;
end $function$
