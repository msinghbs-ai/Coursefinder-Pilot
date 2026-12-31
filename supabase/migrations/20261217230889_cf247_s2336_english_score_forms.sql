-- CF-247 s2336: six printed forms of an English score (names: English-ScoreForms, English-ScoreLineAbove, English-SpeakingWord, COORD-S1 release 558; English-ComponentAliasWords,
-- Platform Admin, release 559; English-ListBehindSemicolon, COORD-S1 release 566).
--   Always read, structure only, no list:
--   * a table row of five scores under a line that names the overall score and each of the four skills once;
--   * a skill list that goes on behind semicolons ("overall 6.5; reading 6; writing 6; speaking 6; listening 6");
--   * "speaking" inside "English-speaking" names no band, for IELTS and the other tests alike;
--   * fail closed: a block that prints a score belonging to neither the overall, the every-band value nor a named skill holds the page's IELTS reading.
--   Read only where a rule names the words. The keys are new and hold no value here:
--   * english.score_above_name_patterns: the score alone on the line above, and these words before the test's name;
--   * english.score_after_name_patterns: the words from the test's name to its overall score;
--   * english.band_list_score_patterns: the words between a list of skills and the score that follows it;
--   * english.band_alias_words: another word for a band beside a score.
-- The container's twin is supabase/functions/coverage-sweep/d74-proof.ts, statement for statement; the database reads by itself until a reader build with it is confirmed.
-- A rules object carries a new part only where its key is set, so no snapshot and no fingerprint changes by this file.
-- Definitions are changed in place, by exact statement; the migration stops if one is not the definition read on 31 Dec 2026 (live head 20261217230839).
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: seven functions in place, named in the pre-flight below
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2336-english-score-forms-contract.spec.mjs; rolled-back database test supabase/tests/s2336_english_score_forms.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values
      ('security.ielts_block_rules_v2(uuid)', '8fae0b9534bae744233484acd0156123'),
      ('security.ielts_named_block_v2(text,jsonb)', '9e5361e3cce1cecb77acb0fbcfd6ce08'),
      ('security.english_later_band_holds_v1(text,text,text,text)', '678e9d308d64ecb31e35a68d0022606f'),
      ('security.english_test_named_block_v2(text,text,uuid)', '75dbbd487c06662b620e774c1b2e37f6'),
      ('security.d74_proof_snapshot_v1(uuid,integer,jsonb)', '0dbe39529cc30ad73c3bc141f4afc39f'),
      ('security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)', '65f8303d99dee8ef9984eb4f7f620729'),
      ('security.reader_rule_check_v1(text,text,jsonb,uuid)', 'ae0a59fa98d99fc39e6b0536d6ca4d1d')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2336 pre-flight: % is not the definition this change edits', f.sig; end if;
  end loop;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
select 'english', k.rule_key, k.label, k.help, k.value_kind, null::jsonb, 0, k.unit, 'security.ielts_named_block_v2, d74-proof.ts', true, k.sort, 'CF-247 s2336 (COORD-S1 releases 558, 559 and 566)'
from (values
  ('score_above_name_patterns', 'Words before the test''s name when its score stands alone on the line above',
   'Regular expressions (case ignored) for the words that begin the line of the test''s name, up to the name, when the line above holds a score and nothing else ("6.5", then "Overall score for IELTS (Academic)"). Read for IELTS only, when the words after the name state no overall. Use (?: ) groups only. No row: such a score is not read.',
   'regex_list', 'patterns', 624),
  ('score_after_name_patterns', 'Words from the test''s name to its overall score',
   'Regular expressions (case ignored) for the words from the test''s name to its overall score ({n}), beside the built-in forms ("IELTS (Academic) score of 6.5"); the form begins straight after the name. Read for IELTS only. Use (?: ) groups only. No row: the built-in forms only.',
   'pattern_list', 'patterns', 625),
  ('band_list_score_patterns', 'Words between a list of skills and its score',
   'Regular expressions (case ignored) for the words between one or more skills and the score that belongs to them ("Writing and Reading no band less than 7.0"). In a block read this way no score counts as every band''s. Read for IELTS only. Use (?: ) groups only. No row: the built-in forms only.',
   'regex_list', 'patterns', 626),
  ('band_alias_words', 'Other words for the four skills',
   'Pairs written "word=skill": another word the page prints for listening, reading, writing or speaking, as a regular expression (case ignored; "written=writing"). It counts only beside a band score. Read for IELTS and the other tests. No row: only the four skill names are read.',
   'text_list', 'words', 627)) k(rule_key, label, help, value_kind, unit, sort)
on conflict (field, rule_key) do nothing;

create or replace function security.english_speakers_masked_v1(p_text text)
 returns text language sql immutable set search_path to ''
as $function$
  -- CF-247 s2336 English-SpeakingWord: "speaking" inside "English-speaking" (any hyphen) names no band. Its first letter is put aside for the reading, one character for one, so every
  -- position stays; security.english_speakers_shown_v1 puts it back in the quote. Twin: maskSpeakers in d74-proof.ts
  select case when p_text ~* 'english[-\u2010-\u2013]speaking' then
    regexp_replace(regexp_replace(p_text, '((?:[Ee]nglish|ENGLISH)[-\u2010-\u2013])s(peaking)', '\1' || chr(57344) || '\2', 'g'),
                   '((?:[Ee]nglish|ENGLISH)[-\u2010-\u2013])S(peaking|PEAKING)', '\1' || chr(57345) || '\2', 'g') else p_text end
$function$;

create or replace function security.english_speakers_shown_v1(p_text text)
 returns text language sql immutable set search_path to ''
as $function$
  -- CF-247 s2336: the page's own letters back in a quote (security.english_speakers_masked_v1). Twin: showSpeakers in d74-proof.ts
  select translate(p_text, chr(57344) || chr(57345), 'sS')
$function$;

create or replace function security.english_band_aliases_v1(p_text text, p_alias jsonb)
 returns text language plpgsql immutable set search_path to ''
as $function$
-- CF-247 s2336 English-ComponentAliasWords: another word for a band (english.band_alias_words, word to band) beside a band score reads as the band. Only beside a score: the same word
-- anywhere else on the page stays what it is. Twin: bandAliases in d74-proof.ts
declare w record;
begin
  for w in select e.key word, e.value band from jsonb_each_text(case when jsonb_typeof(p_alias) = 'object' then p_alias else '{}'::jsonb end) e order by e.key collate "C" loop
    p_text := regexp_replace(p_text, '\m(?:' || w.word || ')\M(?=\s*(?:bands?|scores?|sections?|components?|sub-?tests?|skills?)?\s*(?:[:=-]|of|at\s+least|minimum)?\s*[0-9]{1,3}(?:[.][05])?(?!\.?[0-9]))', w.band, 'gi');
    p_text := regexp_replace(p_text, '([0-9]\s+(?:in|for)\s+(?:the\s+)?)(?:' || w.word || ')\M', '\1' || w.band, 'gi');
  end loop;
  return p_text;
end $function$;

create or replace function security.english_block_forms_v1(p_provider uuid, p_mapping jsonb default null)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2336: {above, after, list_score, alias}, each only where its rule is set (english.score_above_name_patterns, score_after_name_patterns, band_list_score_patterns,
  -- band_alias_words as {word: skill}); p_mapping: a mapping in place of the active one (security.reader_rule_in_mapping_v1; null: the active one)
  select coalesce(jsonb_object_agg(x.part, x.v) filter (where x.v is not null), '{}'::jsonb) from (
    select k.part, case when k.kind = 'pairs' then (select jsonb_object_agg(q.p[1], q.p[2]) from (select regexp_match(w.w, '^(.+)=(listening|reading|writing|speaking)$') p
             from jsonb_array_elements_text(case when jsonb_typeof(r.v) = 'array' then r.v else '[]'::jsonb end) w(w)) q where q.p is not null) else to_jsonb(security.reader_rule_regex_v1(r.v, 'alternation')) end v
      from (values ('above', 'score_above_name_patterns', 'list'), ('after', 'score_after_name_patterns', 'list'), ('list_score', 'band_list_score_patterns', 'list'), ('alias', 'band_alias_words', 'pairs')) k(part, rule_key, kind)
     cross join lateral (select security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', k.rule_key, null) v offset 0) r) x
$function$;
do $grants$
declare f text;
begin
  for f in select v.sig from (values ('security.english_speakers_masked_v1(text)'), ('security.english_speakers_shown_v1(text)'), ('security.english_band_aliases_v1(text,jsonb)'), ('security.english_block_forms_v1(uuid,jsonb)')) v(sig) loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $grants$;

do $edit$
declare e record; d text;
begin
  for e in select * from (values
    -- the rules of the block
    ('security.ielts_block_rules_v2(uuid)', $x$'score_lead_owner_patterns', null), 'alternation'))$x$, $x$'score_lead_owner_patterns', null), 'alternation'))
    || security.english_block_forms_v1(p_provider)  -- CF-247 s2336: each only where its rule is set$x$),
    ('security.d74_proof_snapshot_v1(uuid,integer,jsonb)', $x$'score_lead_owner_patterns', null), 'alternation')));$x$, $x$'score_lead_owner_patterns', null), 'alternation'))
      || security.english_block_forms_v1(p_provider));  -- CF-247 s2336$x$),
    ('security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)', $x$'score_lead_owner_patterns', null), 'alternation')));$x$, $x$'score_lead_owner_patterns', null), 'alternation'))
      || security.english_block_forms_v1(p_provider, p_mapping));  -- CF-247 s2336$x$),
    -- a value of the new pairs key is refused unless each entry names a skill and its word is a regular expression
    ('security.reader_rule_check_v1(text,text,jsonb,uuid)', $x$  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'course_country_rows' then$x$, $x$  elsif k.value_kind = 'text_list' and p_field = 'english' and p_key = 'band_alias_words' then  -- CF-247 s2336
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if x !~ '^.+=(listening|reading|writing|speaking)$' then raise exception '%.%: % must be written "word=skill" (listening, reading, writing or speaking)', p_field, p_key, x using errcode = '22023'; end if;
      begin perform '' ~* regexp_replace(x, '=[a-z]+$', ''); exception when others then raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023'; end;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'course_country_rows' then$x$),
    -- a band named later
    ('security.english_later_band_holds_v1(text,text,text,text)', $x$  p_after := coalesce(p_after, ''); boundary$x$, $x$  p_after := security.english_speakers_masked_v1(coalesce(p_after, '')); boundary$x$),
    -- the IELTS block
    ('security.ielts_named_block_v2(text,jsonb)', $x$  lead_rx text; owner_rx text; pre text; lm text[]; lead_txt text;$x$, $x$  above_rx text; after_rx text; list_rx text; alias jsonb; shown text; semi int; listed boolean; hd text[]; cols text[];  -- CF-247 s2336
  lead_rx text; owner_rx text; pre text; lm text[]; lead_txt text;$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$  lead_rx := p_rules->>'lead'; owner_rx$x$, $x$  above_rx := p_rules->>'above'; after_rx := p_rules->>'after'; list_rx := p_rules->>'list_score';  -- CF-247 s2336: each absent unless its rule is set
  alias := case when jsonb_typeof(p_rules->'alias') = 'object' then p_rules->'alias' end;
  rest := security.english_speakers_masked_v1(rest);
  lead_rx := p_rules->>'lead'; owner_rx$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    win := lines[1];
    next_line := 2;$x$, $x$    win := lines[1];
    -- CF-247 s2336 English-ScoreForms: a table row of five scores under a line that names the overall score and each of the four skills once, in the header's own order. Structure only
    m := regexp_match(win, '^IELTS[^0-9]{0,60}' || b || '\s+' || b || '\s+' || b || '\s+' || b || '\s+' || b || '\s*$');
    if m is not null then
      hd := regexp_match(substr(rest, greatest(1, at - 300), at - greatest(1, at - 300)), '\n(([^\n]*\S[^\n]*)\n[^A-Za-z0-9]*)$');
      if hd is not null and hd[2] !~ '[0-9]' then
        select array_agg(lower(z.x[1]) order by z.o) into cols from regexp_matches(hd[2], '\m(overall|listening|reading|writing|speaking)\M', 'gi') with ordinality z(x, o);
        if array_length(cols, 1) = 5 and (select count(distinct z) from unnest(cols) z) = 5 then
          select jsonb_object_agg(cols[z.i], m[z.i]::numeric) filter (where cols[z.i] <> 'overall'), max(m[z.i]::numeric) filter (where cols[z.i] = 'overall'), min(m[z.i]::numeric) filter (where cols[z.i] <> 'overall')
            into vals, overall, lowest from generate_series(1, 5) z(i);
          if overall between 4 and 9 and lowest between 4 and overall then
            return jsonb_build_object('complete', true, 'overall', overall, 'lowest', lowest, 'quote', btrim(security.english_speakers_shown_v1(hd[1] || win))) || vals;
          end if;
        end if;
      end if;
    end if;
    next_line := 2;$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    if strpos(win, ';') > 0 then win := left(win, strpos(win, ';') - 1); end if;$x$, $x$    -- CF-247 s2336 English-ListBehindSemicolon: a skill with its score behind the semicolon continues the list ("overall 6.5; reading 6; writing 6"); any other semicolon ends the block.
    -- In a list that goes on this way each skill needs its own score: no every-band value fills one (fail closed)
    listed := false;
    semi := strpos(win, ';');
    while semi > 0 loop
      if substr(win, semi) !~* ('^;\s*(?:and\s+)?' || cnc || '\s*(?:band|score)?\s*:?\s*' || b) then win := left(win, semi - 1); exit; end if;
      listed := true;
      cut := strpos(substr(win, semi + 1), ';');
      semi := case when cut > 0 then semi + cut else 0 end;
    end loop;$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    win := btrim(win);
$x$, $x$    win := btrim(win);
    shown := win;  -- CF-247 s2336: the quote is the page's own words
    if alias is not null then
      win := security.english_band_aliases_v1(win, alias); tail := security.english_band_aliases_v1(tail, alias); cont := security.english_band_aliases_v1(cont, alias);
      after_win := security.english_band_aliases_v1(after_win, alias); wrest := security.english_band_aliases_v1(wrest, alias);
    end if;
$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    lead_txt := null;
    if m is null and lead_rx is not null$x$, $x$    lead_txt := null;
    -- CF-247 s2336 English-ScoreForms: the words between the name and its overall score, in a form of english.score_after_name_patterns; it starts at the name
    if m is null and after_rx is not null then
      lm := regexp_match(win, '^IELTS' || replace(after_rx, '{n}', '(?<![0-9.])' || b), 'i');
      if lm is not null then m := array[(select x from unnest(lm[2:]) x where x is not null limit 1)]; end if;
    end if;
    -- CF-247 s2336 English-ScoreLineAbove: the line above holds a score and nothing else, and the words before the name on its own line are a form of english.score_above_name_patterns
    if m is null and above_rx is not null then
      lm := regexp_match(substr(rest, greatest(1, at - 160), at - greatest(1, at - 160)), '\n[ \t]*(' || b || '[ \t\r]*\n\s*' || above_rx || '\s*)$', 'i');  -- fixed: the line above and the words before the label
      if lm is not null then lead_txt := lm[1]; m := array[lm[2]]; end if;
    end if;
    if m is null and lead_rx is not null$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    -- an every-band value fills a band only when the block gives no other band its own words
$x$, $x$    -- CF-247 s2336 English-ScoreForms: skills named before their score with the words of english.band_list_score_patterns between ("Writing and Reading no band less than 7.0"). The score
    -- is theirs alone, so it is no every-band value
    if list_rx is not null then
      for m in select regexp_matches(win, '\m(' || cnc || case when conn is not null then '(?:' || conn || cnc || ')*' else '' end || ')\s+' || list_rx || '\s*' || b || not_subset, 'gi') loop
        for c in select lower(x[1]) from regexp_matches(m[1], comp, 'gi') x loop
          if not vals ? c then vals := vals || jsonb_build_object(c, m[array_length(m, 1)]::numeric); end if;
        end loop;
        uniform := null;
      end loop;
    end if;
    -- an every-band value fills a band only when the block gives no other band its own words
$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    if uniform is not null then
      foreach k in array$x$, $x$    if listed then uniform := null; end if;  -- CF-247 s2336: a list behind a semicolon
    -- CF-247 s2336 English-ComponentAliasWords, fail closed: a score in the block that is not the overall, not the every-band value and not a named skill's belongs to words the reader
    -- does not know ("with written 7.0 and no band less than 6.5"): the page's reading is held, and no later statement is taken instead
    if uniform is not null and (select count(*) from regexp_matches(coalesce(lead_txt, '') || win, '(?<![0-9.])[4-9][.][05](?![0-9])', 'g')) > 2 + (select count(*) from jsonb_object_keys(vals)) then
      return jsonb_build_object('complete', false, 'reason', 'IELTS_BLOCK_INCOMPLETE', 'overall', overall, 'quote', security.english_speakers_shown_v1(coalesce(lead_txt, '') || shown), 'named', vals);
    end if;
    if uniform is not null then
      foreach k in array$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$'lowest', lowest, 'quote', coalesce(lead_txt, '') || win) || vals;$x$, $x$'lowest', lowest, 'quote', security.english_speakers_shown_v1(coalesce(lead_txt, '') || shown)) || vals;$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$'overall', overall, 'quote', coalesce(lead_txt, '') || win, 'named', vals);$x$, $x$'overall', overall, 'quote', security.english_speakers_shown_v1(coalesce(lead_txt, '') || shown), 'named', vals);$x$),
    -- the other tests: the same two words rules
    ('security.english_test_named_block_v2(text,text,uuid)', $x$  t text := coalesce(p_text, ''); start int := 1;$x$, $x$  alias jsonb := security.english_block_forms_v1(p_provider)->'alias'; shown text;  -- CF-247 s2336: english.band_alias_words, null unless set
  t text := security.english_speakers_masked_v1(coalesce(p_text, '')); start int := 1;$x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$    win := btrim(win);
$x$, $x$    win := btrim(win);
    shown := win;  -- CF-247 s2336: the quote is the page's own words
    if alias is not null then
      win := security.english_band_aliases_v1(win, alias); tailp := security.english_band_aliases_v1(tailp, alias); nextp := security.english_band_aliases_v1(nextp, alias);
      afterp := security.english_band_aliases_v1(afterp, alias); wrest := security.english_band_aliases_v1(wrest, alias);
    end if;
$x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$'overall', overall, 'quote', coalesce(lead_txt, '') || win) || vals;$x$, $x$'overall', overall, 'quote', security.english_speakers_shown_v1(coalesce(lead_txt, '') || shown)) || vals;$x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$'overall', overall, 'quote', coalesce(lead_txt, '') || win, 'named', vals);$x$, $x$'overall', overall, 'quote', security.english_speakers_shown_v1(coalesce(lead_txt, '') || shown), 'named', vals);$x$)
    ) v(sig, was, now_is) loop
    d := pg_get_functiondef(e.sig::regprocedure);
    if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2336: a statement to change is not found exactly once in %: %', e.sig, left(e.was, 80); end if;
    execute replace(d, e.was, e.now_is);
  end loop;
end $edit$;

do $post$
declare f record;
begin
  for f in select * from (values
      ('security.ielts_block_rules_v2(uuid)', '908bfa52b355a08bb2436242990ec61f'),
      ('security.ielts_named_block_v2(text,jsonb)', 'f40db45e127932fbb32d68648348b34e'),
      ('security.english_later_band_holds_v1(text,text,text,text)', 'ded2f3dc64917aaf8d01d545a3f1cc0b'),
      ('security.english_test_named_block_v2(text,text,uuid)', '65414beb7480593b65690c1fa30d8c26'),
      ('security.d74_proof_snapshot_v1(uuid,integer,jsonb)', 'abf432cb443318e30d10e3395f480057'),
      ('security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)', '410dc0acd5934491811a95f3af2d18b5'),
      ('security.reader_rule_check_v1(text,text,jsonb,uuid)', '38242ef0f342ce1537f565cc3de771bb')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2336 read-back: % is not the definition of this change', f.sig; end if;
  end loop;
  if (select count(*) from pipeline.reader_rule_keys k where k.field = 'english' and k.rule_key in ('score_above_name_patterns', 'score_after_name_patterns', 'band_list_score_patterns', 'band_alias_words')) <> 4 then raise exception 's2336 read-back: a rule key is missing'; end if;
  if exists (select 1 from pipeline.reader_rules x where x.field = 'english' and x.rule_key in ('score_above_name_patterns', 'score_after_name_patterns', 'band_list_score_patterns', 'band_alias_words')) then raise exception 's2336 read-back: a new key holds a value'; end if;
end $post$;
