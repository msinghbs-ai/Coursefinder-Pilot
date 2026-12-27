// Guards: CF-247 AdmitNow-SavingsRefresh, release 294 §§1,4 and release 296 §1. A missing fixture must not count as a tested outcome.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

// Inspect the existing rollback proof as text only. S1 runs the database fixture.
const proof = fs.readFileSync('supabase/tests/s2213_admitnow_savings_refresh.sql', 'utf8')
function caseBody(letter, next) {
  const start = proof.indexOf('-- (' + letter + ')')
  const end = proof.indexOf('-- (' + next + ')', start + 1)
  expect(start, 'missing case ' + letter).toBeGreaterThanOrEqual(0)
  expect(end, 'missing case ' + next).toBeGreaterThan(start)
  return proof.slice(start, end).replace(/--[^\n]*/g, '').replace(/\s+/g, ' ').toLowerCase()
}

test('several rates without an assignment must reach the calculation or fail the fixture', () => {
  const d = caseBody('D', 'E')
  const call = d.indexOf('scholarship.refresh_course_financial_calculation(m_d)')
  expect(call).toBeGreaterThan(0)
  // A required selection, a missing-row exception, or a failing alternative to the guarded call.
  const before = d.slice(0, call)
  const required = /into strict m_d\b/.test(before) ||
    /if (?:m_d is null|not found) then raise exception\b/.test(before) ||
    (/if m_d is not null then/.test(before) && /\belse raise exception\b/.test(d.slice(call)))
  expect(required, 'no eligible multi-rate mapping must stop the proof').toBe(true)
  expect(d.slice(call)).toContain('award_rate_unassigned')
  expect(d.slice(call)).toContain('scholarship_saving_amount is not null')
})

test('the verified-date control must touch a fee before claiming a no-op', () => {
  const g = caseBody('G', 'H')
  const write = g.indexOf('update catalogue.course_fees')
  expect(write).toBeGreaterThan(0)
  const before = g.slice(0, write)
  const after = g.slice(write).split('if exists')[0]
  const required = /into strict c_g, f_g\b/.test(before) ||
    /if (?:f_g is null|c_g is null|not found) then raise exception\b/.test(before) ||
    /if not found then raise exception\b/.test(after)
  expect(required, 'a zero-row update cannot prove a verified-date change leaves the saving alone').toBe(true)
  expect(g.slice(write)).toContain('last_verified_at')
  expect(g.slice(write)).toContain('calculated_at')
})
