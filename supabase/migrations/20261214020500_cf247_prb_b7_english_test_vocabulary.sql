-- CF-247 PR-B item B7 (9 Dec 2026, S2-Build; COORD-20261209-023 item 4; PR-B approved by name by the Platform Admin 9 Dec 17:45 AEDT).
-- Catalogue English test vocabulary out of the D74 English readers (scope from S2-Build's inventory, relay S2BUILD-20261209-1826: every
-- function reachable from the four D74 batches). The words a page prints for a test were written into code:
--   - security.english_test_named_block_v1: each test's printed label (PTE, TOEFL iBT, OET), the test names that end a block, and the words
--     after a label that mean it is not a score (a preparation course, a test centre);
--   - security.ielts_named_block_v1: the test names that end an IELTS block, and the words after "IELTS" that mean another product;
--   - security.elr_det_quote_ok_v1: the names by which a quote must mention each test.
-- All are now reader rules (13 keys registered here without values; COORD sets today's values as global rows). The test codes themselves
-- (IELTS, PTE, TOEFL_IBT, OET: ref.english_tests codes) stay engine identifiers. No row: the reader finds no label (no score), no block end
-- (the block runs to its line end), no skip word, or no mention (the quote is not accepted).
-- The three readers now read rule rows, so they become STABLE (the first two already are after B3); no index uses them.
-- The named-block readers' edits are in 20261214020200 (after its B3 change, because the dry run runs each file alone); this file registers
-- the 13 keys and changes security.elr_det_quote_ok_v1.
-- Guards: elr_det_quote_ok_v1's live body is md5-checked; every edit point must be found exactly once. G1: no job. G2: no operational value. G3: no consumer object. No spend. No catalogue value.
-- Nothing is dropped or deleted.
-- Replaces: the test labels, block-end names and skip words written into security.english_test_named_block_v1 and security.ielts_named_block_v1,
--   and the mention names written into security.elr_det_quote_ok_v1 (prosrc md5 b9804e7fe38665219a3314aed0822f70)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
select 'english', k, l, h, 'regex_list', null, m, 'patterns', u, true, s, 'CF-247 PR-B B7'
  from (values
    ('block_label_patterns_pte', 'PTE label', 'Regular expressions (case ignored) for the printed name that starts a PTE score block. No row: no PTE block is read.', 1, 'security.english_test_named_block_v1', 48),
    ('block_label_patterns_toefl_ibt', 'TOEFL iBT label', 'Regular expressions (case ignored) for the printed name that starts a TOEFL iBT score block. No row: no TOEFL iBT block is read.', 1, 'security.english_test_named_block_v1', 49),
    ('block_label_patterns_oet', 'OET label', 'Regular expressions (case ignored) for the printed name that starts an OET score block. No row: no OET block is read.', 1, 'security.english_test_named_block_v1', 50),
    ('test_block_end_names', 'Test names that end a PTE, TOEFL iBT or OET block', 'Regular expression fragments (whole words, case ignored): a block ends where another test is named. No row: a block runs to its line end.', 0, 'security.english_test_named_block_v1', 51),
    ('ielts_block_end_names', 'Test names that end an IELTS block', 'Regular expression fragments (whole words): an IELTS block ends where another test is named. No row: a block runs to its line end.', 0, 'security.ielts_named_block_v1', 52),
    ('test_label_skip_patterns', 'Words after a test name that are not a score', 'Regular expression fragments (case ignored): a PTE, TOEFL iBT or OET name followed by one of these (a preparation course, a test centre) starts no block.', 0, 'security.english_test_named_block_v1', 53),
    ('ielts_label_skip_patterns', 'Words after IELTS that name another product', 'Regular expression fragments (case ignored): "IELTS" followed by one of these (another IELTS product, a test centre, a course) starts no block.', 0, 'security.ielts_named_block_v1', 54),
    ('mention_patterns_ielts', 'IELTS named in a quote', 'Regular expressions (case ignored): a recorded IELTS reading is accepted only when its quote names the test in one of these forms. No row: none is accepted.', 1, 'security.elr_det_quote_ok_v1', 55),
    ('mention_patterns_toefl_ibt', 'TOEFL iBT named in a quote', 'Regular expressions (case ignored): a recorded TOEFL iBT reading is accepted only when its quote names the test in one of these forms.', 1, 'security.elr_det_quote_ok_v1', 56),
    ('mention_patterns_pte', 'PTE named in a quote', 'Regular expressions (case ignored): a recorded PTE reading is accepted only when its quote names the test in one of these forms.', 1, 'security.elr_det_quote_ok_v1', 57),
    ('mention_patterns_oet', 'OET named in a quote', 'Regular expressions (case ignored): a recorded OET reading is accepted only when its quote names the test in one of these forms.', 1, 'security.elr_det_quote_ok_v1', 58),
    ('mention_patterns_celpip', 'CELPIP named in a quote', 'Regular expressions (case ignored): a recorded CELPIP reading is accepted only when its quote names the test in one of these forms.', 1, 'security.elr_det_quote_ok_v1', 59),
    ('mention_patterns_cambridge', 'Cambridge test named in a quote', 'Regular expressions (case ignored): a recorded Cambridge (C1 Advanced or C2 Proficiency) reading is accepted only when its quote names the test in one of these forms.', 1, 'security.elr_det_quote_ok_v1', 60)
  ) v(k, l, h, m, u, s)
on conflict (field, rule_key) do nothing;

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.elr_det_quote_ok_v1(text,jsonb,text)'::regprocedure) <> 'b9804e7fe38665219a3314aed0822f70' then
    raise exception 'B7: security.elr_det_quote_ok_v1 is not the expected live body';
  end if;
end
$do$;

create or replace function security.elr_det_quote_ok_v1(p_key text, p_value jsonb, p_quote text) returns boolean
language sql stable set search_path to ''
as $function$
  -- PR-B B7: the names by which the quote must mention the test are reader rule english.mention_patterns_<key>; with no row nothing is accepted
  with nums as (
    select v from (select p_value->>'overall' v union all select x.value from jsonb_each_text(case when jsonb_typeof(p_value->'components') = 'object' then p_value->'components' else '{}'::jsonb end) x) z
     where v is not null)
  select p_quote ~* coalesce(security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'mention_patterns_' || lower(coalesce(p_key, '')), null), 'alternation'), '^\b$')
     and not exists (select 1 from nums where p_quote !~ ('(^|[^0-9.])' || replace(trim_scale(nums.v::numeric)::text, '.', '\.') || '(\.0+)?($|[^0-9])'))
     and (p_value->>'grade' is null or p_quote ~ ('(^|[^A-Za-z])' || replace(p_value->>'grade', '+', '\+') || '($|[^A-Za-z+])'))
$function$;
