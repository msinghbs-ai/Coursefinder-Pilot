// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T14 (withdrawn offshore date) runs main's own start date writers and withdrawal route on a scratch PostgreSQL: a date withdrawn because it is only for a partner campus abroad does not return for the whole course, the valid sessions stay, a known campus keeps its date, and a new copy can prove a date again; the same for a withdrawn fee
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/t14-admit-now-campus-and-withdrawn-dates.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T14\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 8 }, (_, i) => i + 1)

test('T14: D74 never returns the withdrawn date or drops a campus, the valid sessions stay; what Admit now does today is stated', () => {
  const passed = runCase('t14.sql', { set: 'dates', vars: { scoped: 'false' }, before: [FEE] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(19)
})

test('T14 campus: with the proposed change Admit now holds a campus it cannot place and a date withdrawn from the same copy', () => {
  const passed = runCase('t14.sql', { set: 'dates', vars: { scoped: 'true' }, before: [FEE, PROPOSED] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(17)
})
