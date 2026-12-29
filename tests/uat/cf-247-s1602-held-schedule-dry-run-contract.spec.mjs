// Guards: CF-247 s1602 (Platform Admin 4 Dec 2026 10:51, item 3: qualify Fees & Intakes' held 2027 schedules; skip research-area fees under one
// code and ranges; hold a code listed twice with different fees; a held registration is dry-run only). Amended by CF-247 v7.2 PR-A A5 (9 Dec 2026):
// a per-session or per-semester fee is kept as printed with its period, never annualised (D78 and C44 superseded 8 Dec 2026).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const E = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const M = fs.readFileSync('supabase/migrations/20261213066000_cf247_s1602_fee_schedule_registrations_held_dry_run.sql', 'utf8')

function rules() {
  const m = E.match(/export function scheduleRules\([\s\S]*?\n\}\n/)
  expect(m).toBeTruthy()
  const js = m[0].replace(/^export function scheduleRules\([\s\S]*?\) \{/, '').replace(/\n\}\n$/, '')
    .replace(/new Map<string, Set<number>>\(\)/, 'new Map()').replace(/: string\[\] = \[\]/g, ' = []').replace(/new Set<string>\(\)/g, 'new Set()')
  return new Function('p', 'sc', js)
}

test('ranges, codes with differing fees and repeated codes are skipped; per-session fees are kept as printed (PR-A A5)', () => {
  const f = rules()
  const rows = [
    { course_cricos: '120006G', title: 'Bachelor of Arts', amount: 22656, raw: '120006G | Bachelor of Arts | $22,656' },
    { course_cricos: '092064M', title: 'PhD History', amount: 20000, raw: '092064M | PhD History | $20,000' },
    { course_cricos: '092064M', title: 'PhD Chemistry', amount: 24000, raw: '092064M | PhD Chemistry | $24,000' },
    { course_cricos: '064447F', title: 'Doctor of Philosophy', amount: 16000, raw: '064447F | Doctor of Philosophy | $16,000 - $19,500' },
    { course_cricos: '041109C', title: 'Master of IT', amount: 30000, raw: '041109C | Master of IT | $30,000' },
    { course_cricos: '041109C', title: 'Master of IT', amount: 30000, raw: '041109C | Master of IT | $30,000' },
  ]
  const out = f({ rows, rejected: [] }, { fee_period: 'session', periods_per_year: 2 })
  expect(out.rows.map((r) => [r.course_cricos, r.amount])).toEqual([['120006G', 22656], ['041109C', 30000]])
  expect(out.skipped.ranges).toEqual(['064447F'])
  expect(out.skipped.differing_fees).toEqual(['092064M'])
  expect(out.period).toBe('session')
  expect(out.skipped).not.toHaveProperty('annualised_by')
  expect(E).not.toMatch(/amount \* per\b/)
  const annual = f({ rows: rows.slice(0, 1), rejected: [] }, { fee_period: 'year' })
  expect(annual.rows[0].amount).toBe(22656)
})

test('a held registration is dry-run only; apply keeps the active-only register', () => {
  expect(E).toContain('await c.rpc("svc_fee_schedule_registrations_v2", { p_include_held: mode === "dry_run" })')
  expect(E).toContain('if (mode === "apply" && sc.held) throw Error("held registration: dry run only')
  expect(E).toMatch(/(const|let) parsedAll = (core \? [\s\S]*?: )?(split \? [^\n]*: )?scheduleRules\(parseRows\(/)  // s2013: a listed-code read narrows it
  expect(M).toContain("where r.state = 'active' or (p_include_held and r.state = 'held')")
  expect(M).toContain("'held', case when r.state = 'held' then true end")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: /m)
})
