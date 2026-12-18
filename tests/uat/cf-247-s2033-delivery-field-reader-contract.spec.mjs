// Guards: CF-247 s2033 Engine-DeliveryFieldReader (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-23, Admin #3664): course delivery mode is a D74 batch field read only through configuration (delivery_patterns, delivery_mode_words, delivery_exclude_patterns), off until a pattern is set; Protected Checks (stored hash, international view, official binding, manual locks, first fill) run first; two modes on a page, an unmapped label or a disagreeing campus mode are held; course mode only, through the existing UniAdmit dispatcher with pilot_write_v1 receipts and publication; no catalogue value in code
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261217183000_cf247_s2033_delivery_field_reader.sql', 'utf8')
const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const T = fs.readFileSync('supabase/tests/s2033_delivery_reader.sql', 'utf8')

test('s2033: configuration only, off until a pattern is set', () => {
  for (const k of ["'delivery_patterns'", "'delivery_mode_words'", "'delivery_exclude_patterns'"]) expect(M).toContain(k)
  expect(M).toContain('where jsonb_array_length(cfg.pats) > 0 and p.printed is not null')
  expect(M).toContain("when 'delivery' then jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'delivery_patterns', null)) = 'array'")
  expect(M).toContain('case when m.word_mode in (select vocab.mode from vocab) then m.word_mode end mode')  // a mode the catalogue already uses
})

test('s2033: protected checks first, holds for disagreement, first fill only', () => {
  const order = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'DELIVERY_AMBIGUOUS', 'DELIVERY_WORDS_UNKNOWN',
    'QUOTE_NOT_ON_PAGE', 'CAMPUS_MODE_DISAGREES', 'MANUAL_LOCK', 'FIELD_ALREADY_FILLED', "else 'ROW_VERIFIED'"].map((s) => M.indexOf(s))
  expect(order.every((i, k) => i > 0 && (k === 0 || i > order[k - 1]))).toBe(true)
  expect(M).toContain("where c.id=item.course_id and nullif(btrim(c.delivery_mode), '') is null")
  expect(M).toContain("'contract','pilot_write_v1'")
  expect(M).toContain("security.gdam_publish_v1(")
  expect(code).not.toMatch(/course_campuses\s+(set|insert)|update catalogue\.course_campuses|insert into catalogue\.course_campuses/i)
})

test('s2033: the dispatcher runs delivery beside duration; guarded edits; no catalogue value in code', () => {
  expect(M).toContain("if md <> 'f96cd0639a4ecd7f0874e6c9c1a46085'")
  expect(M).toContain("if md <> 'c7bc2eecba125c3e7d94c8c800bfd149'")
  expect(M).toContain("when 'delivery' then security.d74_delivery_batch_v1(")
  expect(M).toContain("'NO_STRUCTURED_DELIVERY_ROWS'")
  expect(code).not.toMatch(/on_campus|online|blended|face to face|https?:\/\/|drop |delete from|cron\.schedule/i)
  expect(T).toContain('CF-DBTEST-PASSED s2033')
})
