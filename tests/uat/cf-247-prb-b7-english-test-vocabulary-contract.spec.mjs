// Guards: CF-247 PR-B B7 (COORD-20261209-023 item 4; PR-B approved by name 9 Dec 2026 17:45) and Rule 0 items 5 and 7: the words a page prints for an English test (labels, block-end names, skip words, quote mentions) are reader rules in the D74 English readers; the test codes stay engine identifiers.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const b7 = fs.readFileSync('supabase/migrations/20261214020500_cf247_prb_b7_english_test_vocabulary.sql', 'utf8')
const b3 = fs.readFileSync('supabase/migrations/20261214020200_cf247_prb_b3_english_band_groups.sql', 'utf8')
const named = b3.slice(b3.indexOf('-- PR-B B7 (in this file'))
const news = named.split('$n$').filter((_, i) => i % 2 === 1).join('\n')
const elr = b7.slice(b7.indexOf('create or replace function security.elr_det_quote_ok_v1'))

test('thirteen keys are registered without values', () => {
  for (const t of ['pte', 'toefl_ibt', 'oet']) expect(b7).toContain(`('block_label_patterns_${t}'`)
  for (const t of ['ielts', 'toefl_ibt', 'pte', 'oet', 'celpip', 'cambridge']) expect(b7).toContain(`('mention_patterns_${t}'`)
  for (const k of ['test_block_end_names', 'ielts_block_end_names', 'test_label_skip_patterns', 'ielts_label_skip_patterns']) expect(b7).toContain(`('${k}'`)
  expect(b7).not.toMatch(/insert into pipeline\.reader_rules\b/i)
})

test('the named-block readers read labels, block ends and skip words from the rules, after the B3 change', () => {
  expect(named).toContain("'block_label_patterns_' || lower(p_test)")
  expect(named).toContain("'test_block_end_names'")
  expect(named).toContain("'ielts_block_end_names'")
  expect(named).toContain("'test_label_skip_patterns'")
  expect(named).toContain("'ielts_label_skip_patterns'")
  expect(named).toContain('does not carry the B3 change')
  expect(news).not.toMatch(/Pearson Test of English|Internet\[- \]based|Life Skills|C1 Advanced|Occupational English|test centre/)
})

test('a quote mention is read from mention_patterns_<key>; no written-in test name remains', () => {
  expect(elr).toContain("'mention_patterns_' || lower(coalesce(p_key, ''))")
  expect(elr).toMatch(/language sql stable/i)
  expect(elr).not.toMatch(/International English Language Testing|Pearson|Occupational English|Cambridge|CELPIP|TOEFL/)
  expect(b7).toContain("'b9804e7fe38665219a3314aed0822f70'")
})
