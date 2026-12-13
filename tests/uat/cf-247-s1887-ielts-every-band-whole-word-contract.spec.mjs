// Guards: CF-247 s1887, "IELTS every-band whole-word fix" (APPROVED BY NAME, Platform Admin 10 Dec 2026 23:05 AEDT; DEVB-20261210-063): in the D74 English block readers the every-band words ("each", "all", "every") match only as whole words, so "overall band score" never copies the overall score into the four bands; each function gets one exact md5-guarded edit and nothing else changes
// CF-247 s1887. supabase/migrations/20261214233000_cf247_ielts_every_band_whole_word.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261214233000_cf247_ielts_every_band_whole_word.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')

// The every-band alternatives as the migration writes them, turned into JS regular expressions (ARE \m is a word start, JS \b before a letter)
const toJs = (are) => new RegExp(are.replace(/\\m/g, '\\b'), 'i')
const IELTS_NEW = String.raw`\m(?:each|all)\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?:\s+(?:score|at|of|minimum|at\s+least))*\s*:?\s*([4-9](?:[.][05])?)(?![.0-9])`
const IELTS_OLD = IELTS_NEW.slice(2)

test('both block readers get exactly one md5-guarded edit that adds a word start to the every-band words', () => {
  const s = sql()
  expect(s).toContain("('security.ielts_named_block_v2(text,jsonb)', 'c1614c2e39ef735ee9fe098219c57152')")
  expect(s).toContain("('security.english_test_named_block_v1(text,text)', '2d6c6791921c477adcd62f269577dbef')")
  expect(s).toContain(String.raw`v_new text := $a$|\m(?:each|all)\s+(?:bands?|components?|sub-?tests?|sections?|skills?)`)
  expect(s).toContain(String.raw`v_new text := $a$|\m(?:each|all|every)\s+(?:of\s+the\s+)?(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\s+skills?)`)
  expect((s.match(/is not found exactly once/g) || []).length).toBe(2)
  expect(s).toContain('-- Replaces: security.ielts_named_block_v2')
  expect(s).toContain('-- Retires: nothing.')
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function))\b/i)
  expect(s).not.toMatch(/https?:\/\//)   // no catalogue value
})

test('"overall band" no longer reads as a rule for every band; a stated every-band rule still does', () => {
  const oldRx = toJs(IELTS_OLD), newRx = toJs(IELTS_NEW)
  const overallOnly = 'IELTS (Academic) overall band score of 6.5'
  expect(overallOnly.match(oldRx)?.[1]).toBe('6.5')        // the defect: "over-all band score of 6.5"
  expect(overallOnly.match(newRx)).toBeNull()
  for (const [text, band] of [
    ['IELTS overall band score of 6.5 with all bands at least 6.0', '6.0'],
    ['IELTS 7.0 overall, each band 6.5', '6.5'],
    ['IELTS Academic overall 6.5; All sections: 6.0', '6.0'],
  ]) expect(text.match(newRx)?.[1], text).toBe(band)
  const s = sql()
  expect(s).toContain("security.ielts_named_block_v2('IELTS (Academic) overall band score of 6.5', rules)")
  expect(s).toContain('an overall-only block still reads complete')
})
