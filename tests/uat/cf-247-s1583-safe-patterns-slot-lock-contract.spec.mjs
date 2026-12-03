// Guards: CF-247 s1583 (DR-1 qualification finding, 3 Dec 2026): a mapping pattern that does not compile is reported (bad_pattern), never a crash of the
// item; the view check uses the whole year-filled fee pattern (cutting it at its first "[" made an invalid expression for three universities);
// reader jobs opened together never pick the same slot.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const M = fs.readFileSync('supabase/migrations/20261213047000_cf247_s1583_reader_slot_lock.sql', 'utf8')

test('a fee pattern with a group before its first "[" reads; a broken pattern is bad_pattern, not a crash', () => {
  const m = { page_view: { type: 'click' }, fee: { period: 'year' }, patterns: { fee: '{year} tuition fees\\s*Yearly fee\\*?\\s*\\(\\$AUD\\)\\s*\\$\\s?([0-9][0-9,]{3,})' } }
  const f = od.readFields('International students 2027 tuition fees Yearly fee* ($AUD) $46,700.00', m, 2027, null, '')
  expect(f.fee_status).toBe('read')
  expect(f.fee.amount).toBe(46700)
  const bad = od.readFields('2027 x', { patterns: { fee: '{year} (unclosed', intakes: [{ kind: 'row', re: '(?<period>Semester {year}' }] } }, 2027, null, '')
  expect(bad.fee_status).toBe('bad_pattern')
  expect(bad.intake_status).toBe('bad_pattern')
})

test('the slot choice is serialised', () => {
  expect(M).toContain("perform pg_advisory_xact_lock(hashtext(''cf247 reader slot choice''));")
  expect(M).toContain("'ffd7aad440d55bb5e15cad8ad8c4b75a'")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
