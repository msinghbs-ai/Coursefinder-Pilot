// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T19 (no evidence, a missing field, a genuine absence) runs main's own writers, gap decision and consumers on a scratch PostgreSQL: each kind of gap has its own reason, and no date, fee or entry minimum is made up for any of them
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const ENTRY = 'tests/fixtures/untether-acceptance/entry.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/t19-unproved-year-keeps-a-class.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T19\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 8 }, (_, i) => i + 1)

test('T19: no page, no read, no pattern, no year, an older year and a silent page each keep their own reason, and nothing is made up', () => {
  const passed = runCase('t19.sql', { set: 'absence', vars: { classed: 'false' }, before: [FEE, ENTRY] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(21)
})

test('T19 unproved year: with the proposed change a value whose page proves no year closes with an absence class', () => {
  const passed = runCase('t19.sql', { set: 'absence', vars: { classed: 'true' }, before: [FEE, ENTRY, PROPOSED] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(21)
})
