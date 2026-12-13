-- CF-247 "Update universal reader" (the universal English reader). APPROVED BY NAME: Platform Admin, 10 Dec 2026 23:08 AEDT ("Update universal
-- reader"; RULE 0.1), relayed by COORD-S1 to S1-Build-EN. Scope as approved: the English reader reads a test score printed BEFORE the test name, for
-- every country and university: "6.5 IELTS", "6.5 IELTS overall", "a minimum of 6.0 IELTS (Academic) with no band below 5.5", "79 TOEFL iBT",
-- "58 PTE Academic".
--
-- Fault: every English reader starts its window AT the test's name, so a score printed before the name is never seen (fields_v1 readIelts, the
-- deterministic reader elr-det, D74's named blocks security.ielts_named_block_v2 and security.english_test_named_block_v1, and the container mirror
-- d74-proof.ts).
-- Fix (generic engine; no catalogue value): when the words after a test's name state no overall score, the named-block readers take the score printed
-- just before the name on the same line, in a form reader rule english.score_lead_patterns names ({n} is the score), unless what is printed just
-- before that score owns it (reader rule english.score_lead_owner_patterns: another test, a qualification such as an ATAR or GPA, a band, a year).
-- The quote then starts at the score, so it is still the page's own words, unbroken. Both keys are registered here WITHOUT values: with no row the
-- readers answer exactly as before. Their values are configuration (security.reader_rule_set_v1, global rows), set live after this merges, with the
-- matching english.overall_patterns form for the fields_v1 reading.
--   1. pipeline.reader_rule_keys: english.score_lead_patterns (pattern_list), english.score_lead_owner_patterns (regex_list).
--   2. security.ielts_block_rules_v1 and security.d74_proof_snapshot_v1 (ielts_block): two more values, lead and owner_rx (the container's mirror reads
--      them from the snapshot; a new rules_sha, so no reading made on the old rules is promoted).
--   3. security.ielts_named_block_v2 and security.english_test_named_block_v1: the score before the name, as above.
-- Built on S2-DEV-B's IELTS every-band whole-word fix (migration 20261214233000, Pilot #2187, live 23:40; pg_get_functiondef md5 after it
-- 7263d4dd... and 2aa91607..., confirmed live 23:50): its edits are kept, never overwritten; the prosrc md5s below are the bodies after it. Guards: each live body is md5-checked first (prosrc, read 10 Dec 2026 23:45 AEDT); each edit point must be found exactly once. G1: no job.
-- G2: no operational value (the 120-character look-back is a fixed parse window, marked). G3: no consumer object. No spend. Nothing dropped.
-- live md5 before: security.ielts_block_rules_v1 1bcf55ef9960fa6bdb6f29bf78773a5d; security.ielts_named_block_v2 59e02d7cddc5cf2aa027ea87a14d3cff;
--   security.english_test_named_block_v1 0285d363b88f8b1b175a8febc4b71e64; security.d74_proof_snapshot_v1 2332e8bee86994b9cf766c766200bc31.
-- Replaces: security.ielts_block_rules_v1, security.ielts_named_block_v2, security.english_test_named_block_v1, security.d74_proof_snapshot_v1
--   (a score printed before the test name); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
select 'english', k, l, h, vk, null, 0, 'patterns', u, true, s, 'CF-247 universal English reader'
  from (values
    ('score_lead_patterns', 'Score printed before a test''s name', 'Regular expressions (case ignored) for the words from a score ({n}) up to a test''s name, when the page prints the score before the name ("6.5 IELTS", "79 TOEFL iBT", "6.5 overall in IELTS"). Read only when the words after the name state no overall, and only from the same line. Use (?: ) groups only. No row: a score before the name is not read.', 'pattern_list',
     'security.ielts_named_block_v2, security.english_test_named_block_v1, d74-proof.ts', 621),
    ('score_lead_owner_patterns', 'What owns a score printed before a test''s name', 'Regular expressions (case ignored), matched at the end of the words before that score: when one matches, the score belongs to what is printed there (another test, a qualification such as an ATAR or GPA, a band, a year) and is not the test''s score. Use (?: ) groups only. No row: a score before the name is not read.', 'regex_list',
     'security.ielts_named_block_v2, security.english_test_named_block_v1, d74-proof.ts', 622)
  ) v(k, l, h, vk, u, s)
on conflict (field, rule_key) do nothing;

do $do$
declare
  v_def text; v_n int; ed jsonb; pr jsonb;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.ielts_block_rules_v1()', 'md5', '1bcf55ef9960fa6bdb6f29bf78773a5d', 'pairs', jsonb_build_array(
      jsonb_build_array($a$'ielts_block_end_names', null), 'words'))$a$,
                        $b$'ielts_block_end_names', null), 'words'),
    /* CF-247 universal English reader: a score printed before the name */
    'lead', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_patterns', null), 'alternation'),
    'owner_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_owner_patterns', null), 'alternation'))$b$))),
    jsonb_build_object('fn', 'security.d74_proof_snapshot_v1(uuid,integer,jsonb)', 'md5', '2332e8bee86994b9cf766c766200bc31', 'pairs', jsonb_build_array(
      jsonb_build_array($a$'ielts_block_end_names', null), 'words')));$a$,
                        $b$'ielts_block_end_names', null), 'words'),
      -- CF-247 universal English reader: a score printed before the name
      'lead', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_patterns', null), 'alternation'),
      'owner_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_owner_patterns', null), 'alternation')));$b$))),
    jsonb_build_object('fn', 'security.ielts_named_block_v2(text,jsonb)', 'md5', '59e02d7cddc5cf2aa027ea87a14d3cff', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  skip_rx text; end_rx text;  -- PR-B B7: skip words and block-end test names from reader rules$a$,
                        $b$  skip_rx text; end_rx text;  -- PR-B B7: skip words and block-end test names from reader rules
  lead_rx text; owner_rx text; pre text; lm text[]; lead_txt text;  -- CF-247 universal English reader: a score printed before the name$b$),
      jsonb_build_array($a$  end_rx := p_rules->>'end_rx';$a$,
                        $b$  end_rx := p_rules->>'end_rx';
  lead_rx := p_rules->>'lead'; owner_rx := p_rules->>'owner_rx';$b$),
      jsonb_build_array($a$    continue when m is null;$a$,
                        $b$    -- CF-247 universal English reader (APPROVED BY NAME, Platform Admin 10 Dec 2026 23:08 AEDT): no overall after the name, so the score printed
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
    continue when m is null;$b$),
      jsonb_build_array($a$'lowest', lowest, 'quote', win) || vals;$a$,
                        $b$'lowest', lowest, 'quote', coalesce(lead_txt, '') || win) || vals;$b$),
      jsonb_build_array($a$'reason', 'IELTS_BLOCK_INCOMPLETE', 'overall', overall, 'quote', win, 'named', vals);$a$,
                        $b$'reason', 'IELTS_BLOCK_INCOMPLETE', 'overall', overall, 'quote', coalesce(lead_txt, '') || win, 'named', vals);$b$))),
    jsonb_build_object('fn', 'security.english_test_named_block_v1(text,text)', 'md5', '0285d363b88f8b1b175a8febc4b71e64', 'pairs', jsonb_build_array(
      jsonb_build_array($a$'test_label_skip_patterns', null), 'alternation');  -- PR-B B7$a$,
                        $b$'test_label_skip_patterns', null), 'alternation');  -- PR-B B7
  -- CF-247 universal English reader: a score printed before the name
  lead_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_patterns', null), 'alternation');
  owner_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_owner_patterns', null), 'alternation');
  pre text; lm text[]; lead_txt text;$b$),
      jsonb_build_array($a$    if m is not null then overall := m[1]::numeric; end if;$a$,
                        $b$    -- CF-247 universal English reader (APPROVED BY NAME, Platform Admin 10 Dec 2026 23:08 AEDT): no overall after the name, so the score printed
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
    if m is not null then overall := m[1]::numeric; end if;$b$),
      jsonb_build_array($a$'overall', overall, 'quote', win) || vals;$a$,
                        $b$'overall', overall, 'quote', coalesce(lead_txt, '') || win) || vals;$b$),
      jsonb_build_array($a$'overall', overall, 'quote', win, 'named', vals);$a$,
                        $b$'overall', overall, 'quote', coalesce(lead_txt, '') || win, 'named', vals);$b$)))
  );
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'universal English reader: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'universal English reader: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('universal English reader' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'universal English reader: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;

comment on function security.ielts_named_block_v2(text,jsonb) is 'D74 IELTS block reader (s1752; CF-247 PR L rules argument). Every-band words match as whole words only (CF-247 IELTS every-band whole-word fix, s1887). Universal English reader (Platform Admin 10 Dec 2026 23:08): with no overall after the name, the score printed just before it (english.score_lead_patterns, english.score_lead_owner_patterns).';
comment on function security.english_test_named_block_v1(text,text) is 'D74 PTE, TOEFL iBT and OET block reader (s1844). Every-band words match as whole words only (CF-247 IELTS every-band whole-word fix, s1887). Universal English reader (Platform Admin 10 Dec 2026 23:08): with no overall after the name, the score printed just before it (english.score_lead_patterns, english.score_lead_owner_patterns).';
