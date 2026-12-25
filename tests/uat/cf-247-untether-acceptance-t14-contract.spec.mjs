// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T14 (withdrawn offshore date) runs main's own start date writers and withdrawal route on a scratch PostgreSQL: a date withdrawn because it is only for a partner campus abroad does not return for the whole course, the valid sessions stay, a known campus keeps its date, and a new copy can prove a date again; the same for a withdrawn fee
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T14\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 8 }, (_, i) => i + 1)

test('T14: neither writer returns a withdrawn date or fee from the same copy or drops a campus, and the valid sessions stay', () => {
  const passed = runCase('t14.sql', { set: 'dates', before: [FEE] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(17)
})
