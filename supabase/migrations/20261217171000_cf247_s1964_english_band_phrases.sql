-- CF-247 s1964: Engine-EnglishBandPhrases (Platform Admin by name, 15 Dec 2026, Programme Control #2733: "Approve both for implementation and PR only";
-- COORD-S1 22:41 allocation: ondemand.ts readIelts, d74-proof.ts ieltsNamedBlock, SQL twin security.ielts_named_block_v2, this migration).
-- The fault (S2-English band-phrases, #2723): a minimum stated for some bands was applied to all four ("no band below 6.5 in writing" became 6.5
-- everywhere; "no band below 6.5. Writing must be at least 7.0." lost the 7.0). Now a value followed by "in <band>" belongs to the bands named;
-- a band named with no score read for it holds the block; a band scored on the same line after the block holds it; mixed bands are never written
-- as one lowest band. The every-band forms can be named by configuration: new reader rule key english.every_band_patterns ({n} is the score).
-- It holds no value here: a value is configuration, set by its owner after release (Rule 0). No catalogue value in this migration.
-- Engine text by S2-English (band-phrases/candidate-twin.sql), applied unchanged; S1-Build adds the proof snapshot line and the proof's
-- mixed-band refusal (the two items S2-English listed as not covered), the rule key and the build-identity declaration.
-- QA3/QA12 (S3-Release-QA 16 Dec 06:19): the one line straight after the block, up to the next test, continues it; a band scored there holds an
-- every-band value (fail closed), so a next-line "Writing 7.0" is never understated as the every-band minimum.
-- A line with no words is skipped first; PTE, TOEFL iBT and OET (security.english_test_named_block_v1) follow the same rule (S2-English 06:47).
-- QA 07:19 / COORD 08:21: fail closed: the next line naming any band holds the every-band value; a band score later in the same window, up to the
-- next test, holds it too.
-- Replaces: security.ielts_block_rules_v1, security.ielts_named_block_v2, security.d74_proof_snapshot_v1 and security.d74_english_proofs_v2 (guarded text edits)
-- Retires: nothing

do $guard$
begin
  if md5(pg_get_functiondef('security.ielts_block_rules_v1()'::regprocedure)) <> '2cf6d5d10769f25ffe5d4a88cf6bc887' then raise exception 's1964: security.ielts_block_rules_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.ielts_named_block_v2(text,jsonb)'::regprocedure)) <> '4fd078b360f5ac06769c43aca4d63df3' then raise exception 's1964: security.ielts_named_block_v2 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure)) <> '78898045c5d486031502c8ece7748f72' then raise exception 's1964: security.d74_proof_snapshot_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.d74_english_proofs_v2(uuid,uuid,integer)'::regprocedure)) <> 'ecc24b969e5624a35db68ccb46c98c9c' then raise exception 's1964: security.d74_english_proofs_v2 is not the reviewed body'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's1964: build drift is not empty before this release'; end if;
end $guard$;

-- the rule key (no value: configuration)
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('english', 'every_band_patterns', 'IELTS minimum for every band, other wordings',
        'Regular expressions (case ignored) for further ways a page states one IELTS minimum for every band ({n} is the score), beside the built-in forms. A score followed by "in <band>" is never read as every band. No row: the built-in forms only.',
        'pattern_list', null, 0, 'patterns', 'security.ielts_named_block_v2 (s1964)', true, 47, 'CF-247 s1964 Engine-EnglishBandPhrases')
on conflict (field, rule_key) do nothing;

create function pg_temp.edit(p_sig text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_sig::regprocedure); n int;
begin
  n := (length(d) - length(replace(d, p_old, ''))) / length(p_old);
  if n <> 1 then raise exception '% : anchor found % times: %', p_sig, n, left(p_old, 90); end if;
  execute replace(d, p_old, p_new);
end $f$;
-- rules: the every-band forms, read once with the other block rules (security.d74_proof_snapshot_v1 needs the same line)
select pg_temp.edit('security.ielts_block_rules_v1()', $a$    'conn', $a$, $b$    'every', case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'every_band_patterns', null)) = 'array' then security.reader_rule_v1(null, 'english', 'every_band_patterns', null) else '[]'::jsonb end,
    'conn', $b$);
-- Window fence (S3-Release-QA 10:19 B2 to B5, 11:19 D1 to D10; COORD-S1 10:41), shared by the IELTS reader and the PTE, TOEFL iBT and OET reader; twin of
-- laterBandHolds in supabase/functions/coverage-sweep/d74-proof.ts. After a block's own minimum, the rest of its window is read up to the first clean
-- boundary of another test: a test name not inside an open bracket on its line that prints a score in the same sentence. A test only mentioned is no
-- boundary. A band named before that boundary holds an every-band value; so does the block's own test named again after it with a band. Structure
-- only: no word list.
create or replace function security.english_later_band_holds_v1(p_after text, p_end_rx text, p_self text, p_flags text default '')
returns boolean language plpgsql immutable set search_path = '' as $fn$
declare comp constant text := '(listening|reading|writing|speaking)';
        -- digit fence (S3-Release-QA 11:19 D1 to D10): the test's own score straight after its name, in the same sentence: capitalised qualifiers
        -- ("Academic", "iBT"), an optional "overall ... score", then a two- or three-digit score or a band; twin of SCORE_AFTER_NAME in d74-proof.ts
        -- score shape (S3-Release-QA 13:19 S1 to S4, S10): the score ends its clause or leads into the test's own terms; a unit, count, range or negation is no score
        score_after_name constant text := '^(\s+([A-Z][A-Za-z]*|i[A-Z]+))*(\s+overall(\s+band)?(\s+(minimum|min[.]?))?(\s+(band\s+)?score)?(\s+(of|is))?)?\s*:?\s*([0-9]{2,3}|[0-9][.][05])(?![0-9.])(?=\s*($|[.,;:()/]|\[|\]|(with|and|or|overall|minimum|min|in|across|no|plus|each|per|[Ll]istening|[Rr]eading|[Ww]riting|[Ss]peaking)([^A-Za-z]|$)))';
        n int := 0; idx int; g int; nm text; boundary int; pre text; sent text; e int; post text; k int;
begin
  p_after := coalesce(p_after, ''); boundary := length(p_after) + 1;
  if p_end_rx is not null then
    loop
      n := n + 1;
      idx := regexp_instr(p_after, p_end_rx, 1, n, 0, p_flags);
      exit when idx = 0;
      nm := regexp_substr(p_after, p_end_rx, 1, n, p_flags);
      g := regexp_instr(p_after, p_end_rx, 1, n, 0, p_flags, 1);  -- the test name itself (group 1), when the rule has one
      if g > 0 then idx := g; nm := regexp_substr(p_after, p_end_rx, 1, n, p_flags, 1); end if;
      -- inside a round or square bracket opened anywhere earlier in the window, a test name is only mentioned
      pre := substr(p_after, 1, idx - 1);
      sent := substr(p_after, idx + length(nm));
      e := regexp_instr(sent, '\n|[.](\s|$)');
      if e > 0 then sent := left(sent, e - 1); end if;
      if length(pre) - length(replace(pre, '(', '')) <= length(pre) - length(replace(pre, ')', ''))
         and length(pre) - length(replace(pre, '[', '')) <= length(pre) - length(replace(pre, ']', ''))
         and sent ~ score_after_name then
        boundary := idx; exit; end if;
    end loop;
  end if;
  if substr(p_after, 1, boundary - 1) ~* ('\m' || comp || '\M') then return true; end if;
  if boundary > length(p_after) then return false; end if;
  post := substr(p_after, boundary);
  k := regexp_instr(post, '\m' || p_self || '\M');
  return k > 0 and substr(post, k) ~* ('\m' || comp || '\M');
end $fn$;
revoke all on function security.english_later_band_holds_v1(text, text, text, text) from public, anon, authenticated;
comment on function security.english_later_band_holds_v1(text, text, text, text) is 'CF-247 s1964 window fence: true when a band is named after an English test block''s own minimum before the next clean test boundary, or when the block''s own test is named again with a band after it (S3-Release-QA 10:19 B2 to B5; COORD-S1 10:41). Structure only.';

-- IELTS
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$  skip_rx text; end_rx text;  --$a$, $b$  every text[]; tail text; named text[]; unread text[];  -- Engine-EnglishBandPhrases
  cont text; next_line int; tail_ended boolean;  -- QA3/QA12: the line straight after the block
  cont_ended boolean; after_win text;  -- QA 07:19: the rest of the window after that line, up to the next test
  wrest text;  -- window fence: the rest of the text after the block's own minimum (B7)
  not_subset constant text := '(?!\s+(?:in|for)\s+(?:the\s+)?(?:listening|reading|writing|speaking))';  -- a value followed by "in <band>" belongs to the bands named there
  skip_rx text; end_rx text;  --$b$);
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$  conn := p_rules->>'conn';$a$, $b$  conn := p_rules->>'conn';
  select array_agg(x order by o) into every from jsonb_array_elements_text(case when jsonb_typeof(p_rules->'every') = 'array' then p_rules->'every' else '[]'::jsonb end) with ordinality t(x, o);$b$);
-- QA3/QA12 (S3-Release-QA 06:19): the first line the block did not take
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$    win := lines[1];$a$, $b$    win := lines[1];
    next_line := 2;$b$);
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$        win := win || chr(10) || lines[i]; i := i + 1;
      end loop;$a$, $b$        win := win || chr(10) || lines[i]; i := i + 1;
      end loop;
      next_line := i;$b$);
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$    win := btrim(win);$a$, $b$    wrest := substr(rest, at + length(win));  -- window fence to the end of the text (B7): a band past the window, before the next clean boundary, holds
    tail := substr(split_part(substr(rest, at, 400), chr(10), 1), length(win) + 1);
    m := case when end_rx is null then null else regexp_match(tail, end_rx) end;
    tail_ended := m is not null;
    if m is not null then tail := left(tail, strpos(tail, m[1]) - 1); end if;
    -- the one line straight after the block, up to the next test, continues it: a band scored there holds an every-band value (fail closed);
    -- only that line, and not when the block's own line already reached another test
    while next_line <= coalesce(array_length(lines, 1), 0) and lines[next_line] !~ '\S' loop next_line := next_line + 1; end loop;  -- a line with no words is not a line of the page
    cont := case when not tail_ended and next_line <= coalesce(array_length(lines, 1), 0) then lines[next_line] else '' end;
    m := case when end_rx is null then null else regexp_match(cont, end_rx) end;
    cont_ended := m is not null;
    if m is not null then cont := left(cont, strpos(cont, m[1]) - 1); end if;
    -- QA 07:19 (E1 to E10, N10): the rest of this window after that line, up to the next test, is a fence: a band scored there holds too
    after_win := case when not tail_ended and not cont_ended and next_line < coalesce(array_length(lines, 1), 0)
                      then array_to_string(lines[next_line + 1:array_length(lines, 1)], chr(10)) else '' end;
    m := case when end_rx is null then null else regexp_match(after_win, end_rx) end;
    if m is not null then after_win := left(after_win, strpos(after_win, m[1]) - 1); end if;
    win := btrim(win);$b$);
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$(?:\s+(?:score|at|of|minimum|at\s+least))*\s*:?)\s*' || b, 'i');$a$, $b$(?:\s+(?:score|at|of|minimum|at\s+least))*\s*:?)\s*' || b || not_subset, 'i');$b$);
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$    if m is not null then uniform := m[1]::numeric; end if;$a$, $b$    if m is null and every is not null then
      foreach k in array every loop m := regexp_match(win, replace(k, '{n}', b || not_subset), 'i'); exit when m is not null; end loop;
    end if;
    if m is not null then uniform := m[1]::numeric; end if;$b$);
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$    for m in select regexp_matches(win, '\m' || comp || '\s*(?:band|score|section)?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || b, 'gi') loop$a$, $b$    for m in select regexp_matches(win, b || '\s+(?:in|for)\s+(?:the\s+)?' || comp, 'gi') loop
      if not vals ? lower(m[2]) then vals := vals || jsonb_build_object(lower(m[2]), m[1]::numeric); end if;
    end loop;
    for m in select regexp_matches(win, '(?<![0-9]\s)\m(' || cnc || '(?:' || conn || cnc || ')+)\s*(?:bands?|scores?|sections?)?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || b || not_subset, 'gi') where conn is not null loop
      for c in select lower(x[1]) from regexp_matches(m[1], comp, 'gi') x loop
        if not vals ? c then vals := vals || jsonb_build_object(c, m[array_length(m, 1)]::numeric); end if;
      end loop;
    end loop;
    for m in select regexp_matches(win, '\m' || comp || '\s*(?:band|score|section)?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || b || not_subset, 'gi') loop$b$);
select pg_temp.edit('security.ielts_named_block_v2(text,jsonb)', $a$    if uniform is not null then$a$, $b$    -- an every-band value fills a band only when the block gives no other band its own words
    select array_agg(distinct lower(x[1])) into named from regexp_matches(win, '\m' || comp || '\M', 'gi') x;
    select array_agg(x) into unread from unnest(named) x where not vals ? x;
    if unread is not null and not (array_length(named, 1) = 4 and vals = '{}'::jsonb) then uniform := null; end if;
    -- fail closed (COORD 08:21): the line straight after the block naming any band holds the every-band value, whatever the wording of its score
    -- SR-7: a band named anywhere later in the same test, on the block's own line or below, before the next test, holds it too
    if tail ~* ('\m' || comp || '[^0-9]{0,30}' || b || '|' || b || '\s+(?:in|for)\s+(?:the\s+)?' || comp)
       or tail ~* ('\m' || comp || '\M')
       or after_win ~* ('\m' || comp || '\M')
       or cont ~* ('\m' || comp || '\M')
       or security.english_later_band_holds_v1(wrest, end_rx, 'IELTS', '')
       or after_win ~* ('\m' || comp || '\M[^\n]*' || b || '|' || b || '[^\n]*\m' || comp || '\M') then uniform := null; end if;
    if uniform is not null then$b$);
-- PTE, TOEFL iBT, OET
select pg_temp.edit('security.english_test_named_block_v1(text,text)', $a$  pre text; lm text[]; lead_txt text;$a$, $b$  pre text; lm text[]; lead_txt text;
  every text[]; named text[]; unread text[]; cont text;  -- Engine-EnglishBandPhrases; cont: the rest of the block's line and the line straight after it
  tailp text; nextp text; afterp text;  -- QA 07:19: the block's line, the next line with words, the rest of the window
  wrest text;  -- window fence
  not_subset constant text := '(?!\s+(?:in|for)\s+(?:the\s+)?(?:listening|reading|writing|speaking))';$b$);
select pg_temp.edit('security.english_test_named_block_v1(text,text)', $a$    win := btrim(win);$a$, $b$    -- the IELTS rule (QA3/QA12) for PTE, TOEFL iBT and OET: what follows the block on its line, and the line straight after, up to the next test
    cont := substr(substr(t, pos, 500), length(win) + 1);
    wrest := substr(t, pos + length(win));  -- window fence to the end of the text (B7)
    tailp := split_part(cont, chr(10), 1);
    cont := regexp_replace(cont, '^[^\n]*(\n\s*)?', '');  -- from the next line with words
    nextp := split_part(cont, chr(10), 1);
    afterp := case when strpos(cont, chr(10)) > 0 then substr(cont, strpos(cont, chr(10)) + 1) else '' end;
    cut := regexp_instr(tailp, nxt, 1, 1, 0, 'i');
    if cut > 0 then tailp := left(tailp, cut - 1); nextp := ''; afterp := ''; end if;
    cut := regexp_instr(nextp, nxt, 1, 1, 0, 'i');
    if cut > 0 then nextp := left(nextp, cut - 1); afterp := ''; end if;
    cut := regexp_instr(afterp, nxt, 1, 1, 0, 'i');
    if cut > 0 then afterp := left(afterp, cut - 1); end if;
    win := btrim(win);$b$);
select pg_temp.edit('security.english_test_named_block_v1(text,text)', $a$  if lab is null then return null; end if;$a$, $b$  if lab is null then return null; end if;
  select array_agg(x order by o) into every from jsonb_array_elements_text(security.ielts_block_rules_v1()->'every') with ordinality t(x, o);$b$);
select pg_temp.edit('security.english_test_named_block_v1(text,text)', $a$    for m in select regexp_matches(win, '\m' || comp || '(?:\s+(?:band|score|section|component))?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || n, 'gi') loop$a$, $b$    for m in select regexp_matches(win, '(?<![0-9]\s)\m(' || cnc || '(?:' || conn || cnc || ')+)\s*(?:bands?|scores?|sections?)?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || n || not_subset, 'gi') where conn is not null loop
      for c in select lower(x[1]) from regexp_matches(m[1], comp, 'gi') x loop
        if not vals ? c then vals := vals || jsonb_build_object(c, m[array_length(m, 1)]::numeric); end if;
      end loop;
    end loop;
    for m in select regexp_matches(win, '\m' || comp || '(?:\s+(?:band|score|section|component))?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || n || not_subset, 'gi') loop$b$);
select pg_temp.edit('security.english_test_named_block_v1(text,text)', $a$(?:\s+(?:score|of|at|minimum|at\s+least))*\s*:?)\s*' || n, 'i');$a$, $b$(?:\s+(?:score|of|at|minimum|at\s+least))*\s*:?)\s*' || n || not_subset, 'i');$b$);
select pg_temp.edit('security.english_test_named_block_v1(text,text)', $a$    if m is not null then uniform := m[1]::numeric; end if;$a$, $b$    if m is null and every is not null then
      foreach k in array every loop m := regexp_match(win, replace(k, '{n}', n || not_subset), 'i'); exit when m is not null; end loop;
    end if;
    if m is not null then uniform := m[1]::numeric; end if;
    select array_agg(distinct lower(x[1])) into named from regexp_matches(win, '\m' || comp || '\M', 'gi') x;
    select array_agg(x) into unread from unnest(named) x where not vals ? x;
    if unread is not null and not (array_length(named, 1) = 4 and vals = '{}'::jsonb) then uniform := null; end if;
    -- fail closed, as for IELTS: the next line naming any band holds; a band scored on the block's line or later in the window holds
    if tailp ~* ('\m' || comp || '[^0-9]{0,30}' || n || '|' || n || '\s+(?:in|for)\s+(?:the\s+)?' || comp)
       or tailp ~* ('\m' || comp || '\M')
       or afterp ~* ('\m' || comp || '\M')
       or nextp ~* ('\m' || comp || '\M')
       or security.english_later_band_holds_v1(wrest, nxt, p_test, 'i')
       or afterp ~* ('\m' || comp || '\M[^\n]*' || n || '|' || n || '[^\n]*\m' || comp || '\M') then uniform := null; end if;$b$);


-- the proof snapshot carries the same every-band forms as security.ielts_block_rules_v1 (S2-English: not covered by the twin)
select pg_temp.edit('security.d74_proof_snapshot_v1(uuid,integer,jsonb)',
$a$      'conn', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation'),$a$,
$b$      'every', case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'every_band_patterns', null)) = 'array' then security.reader_rule_v1(null, 'english', 'every_band_patterns', null) else '[]'::jsonb end,
      'conn', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation'),$b$);

-- the English proof never takes a reading whose bands differ as one lowest band (the twin of englishChecks in d74-proof.ts)
select pg_temp.edit('security.d74_english_proofs_v2(uuid,uuid,integer)',
$a$            and p.output#>>'{ielts,lowest_band}' ~ '^[0-9]([.][05])?$' then 'reader'$a$,
$b$            and p.output#>>'{ielts,lowest_band}' ~ '^[0-9]([.][05])?$'
            and not exists (select 1 from jsonb_each_text(case when jsonb_typeof(p.output#>'{ielts,bands}') = 'object' then p.output#>'{ielts,bands}' else '{}'::jsonb end) bx(k, v)
                             where bx.v !~ '^[0-9]+([.][0-9]+)?$' or bx.v::numeric <> (p.output#>>'{ielts,lowest_band}')::numeric) then 'reader'  -- s1964: mixed bands are never one lowest band$b$);

-- build identity: declare this release's own security.d74_* bodies (key kept); refuse any other drift
do $declare$
declare v_unexpected text;
begin
  select string_agg(fn, ', ' order by fn) into v_unexpected from security.d74_build_drift_v1()
   where fn not in ('d74_proof_snapshot_v1(p_provider uuid, p_year integer, p_year_context jsonb)', 'd74_english_proofs_v2(p_provider uuid, p_job uuid, p_year integer)');
  if v_unexpected is not null then raise exception 's1964: build drift holds bodies this release did not change: %', v_unexpected; end if;
  perform security.d74_build_declare_v1('s1964 Engine-EnglishBandPhrases release: declares its own security.d74_* bodies; key kept', false);
  if exists (select from security.d74_build_drift_v1()) then raise exception 's1964 read-back: build drift is not empty after the declaration'; end if;
end $declare$;

-- read-back
do $rb$
declare r jsonb := security.ielts_named_block_v2('IELTS Academic overall 6.5 with no band below 6.0 in writing', security.ielts_block_rules_v1());
begin
  if not exists (select from pipeline.reader_rule_keys where field = 'english' and rule_key = 'every_band_patterns') then raise exception 's1964 read-back: the rule key is missing'; end if;
  if security.ielts_block_rules_v1() ? 'every' is not true then raise exception 's1964 read-back: the block rules carry no every-band forms'; end if;
  if coalesce(r->>'complete', 'false') = 'true' then raise exception 's1964 read-back: a writing-only minimum still fills every band (%)', r; end if;
end $rb$;
