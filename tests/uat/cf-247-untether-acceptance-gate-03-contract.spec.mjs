// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case GATE-03 (source join) runs main's own D74 start and closing date joins on a scratch PostgreSQL: same offering passes after approval; edition-only, deadline-only, wrong stream, domestic and suspended fail
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const DIR = 'tests/fixtures/untether-acceptance'
const PROPOSED = 'tests/fixtures/proposed-sql/gate-03-inactive-course-reason.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^GATE-03\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 13 }, (_, i) => i + 1)

test('GATE-03: the same offering passes after approval and every control fails with its own reason', () => {
  const passed = runCase('gate-03.sql', { set: 'gate-03', vars: { suspended_start: 'OFFICIAL_COURSE_BINDING_MISSING' } })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(19)
})

test('GATE-03 suspended: the proposed reason names the suspension and changes no other step', () => {
  const passed = runCase('gate-03.sql', { set: 'gate-03', vars: { suspended_start: 'COURSE_SUSPENDED' }, before: [PROPOSED] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(19)
})

test('the acceptance fixtures reach no hosted database and hold no catalogue value', () => {
  const own = fs.readdirSync(DIR).filter((f) => /\.(sql|mjs)$/.test(f)).map((f) => `${DIR}/${f}`)
  const proposed = fs.readdirSync('tests/fixtures/proposed-sql').map((f) => `tests/fixtures/proposed-sql/${f}`)
  const files = own.concat(proposed)
  expect(files).toContain(PROPOSED)
  for (const f of files) {
    const text = fs.readFileSync(f, 'utf8')
    expect(text, f).not.toMatch(/supabase\.(co|com)|SUPABASE_|fetch\(|process\.env\.PG/)
    expect(text, f).not.toMatch(/\b\d{6}[A-Z]\b|\.edu\b|\buniversity of\b/i)  // RULE 0 §5
    for (const [, host] of text.matchAll(/https?:\/\/([a-z0-9.-]+)/gi)) expect(host, f).toMatch(/(^|\.)example\.test$/)
  }
})
