// Guards: CF-247 s2360 CoursePageCheck-OwnCodeFromSignedReading (COORD-S1 release 648): where a university states how a page labels its own register code, a page that prints a second code is this course's own by the
// one own code of its signed read; a page whose own code is another course's stays refused.
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const sql = readFileSync(`supabase/migrations/${readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2360_page_check_own_label.sql'))}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, ''), a = sql.split('$a$')[1], b = sql.split('$b$')[1]
const proof = readFileSync('supabase/tests/s2360_page_check_own_label.sql', 'utf8')

test('the old proof stays word for word; the new one stands beside it, behind the university\'s own rule', () => {
  const flat = (t) => t.replace(/\s+/g, ' ').replace(/[()]/g, '')
  expect(flat(b)).toContain(flat(a).trim()); expect(b).toContain('or coalesce(')
  expect(b).toContain("security.reader_rule_v1(t.provider_id, 'all', 'own_code_labels', null) is not null")
})

test('one own code, this course\'s, among the labelled codes; an unknown answer never passes', () => {
  expect(b).toContain('pp.printed_codes = jsonb_build_array(pp.printed_codes -> 0)'); expect(b).toContain('= any (k.own || k.cricos)')
  expect(b).toContain('pp.printed_label_codes @> jsonb_build_array(pp.printed_codes -> 0), false)')
})

test('one function, edited in place, checked before and after; nothing dropped, scheduled or written; no university, address or code', () => {
  expect(code).toContain("'655acd28ef37fcfcbbb1dc947b54efef'"); expect(code).toContain('is not found exactly once in the live definition'); expect(sql).not.toContain('$mig$')
  expect(code).not.toMatch(/\bdrop\s|\bdelete\s+from\b|\btruncate\b|create\s+temp|create\s+table|cron\.|insert\s+into|\bupdate\s+\w+\.|https?:\/\/|\b\d{6}[A-Z]\b/i)
  expect(sql).toMatch(/^-- Replaces: security\.course_page_check_v1 /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('the database proof names every way the page is refused again', () => {
  for (const w of ["another course''s own code", 'two own codes', 'no own code', 'the own code not among the labelled ones', 'another heading', 'the rule taken off', 'CF-DBTEST-PASSED s2360']) expect(proof).toContain(w)
  expect(proof).not.toMatch(/create\s+temp|\b\d{6}[A-Z]\b/i)
})
