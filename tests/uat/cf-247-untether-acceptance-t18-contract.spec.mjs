// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T18 (one annual fee everywhere) runs main's own fee writers, document build and both consumers on a scratch PostgreSQL: the search card, the course page and Zoho answer the printed amount, currency, year and basis, a registered total never takes its place, and a stored fee that no longer agrees with the page is put right
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/t18-fee-mismatch-is-seen.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T18\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 5 }, (_, i) => i + 1)

test('T18: card, course page and Zoho answer the annual fee the page prints; what main does not see today is stated', () => {
  const passed = runCase('t18.sql', { set: 'card', vars: { seen: 'false' }, before: [FEE] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(17)
})

test('T18 mismatch: with the proposed change a wrong published answer and a wrong basis are both seen', () => {
  const passed = runCase('t18.sql', { set: 'card', vars: { seen: 'true' }, before: [FEE, PROPOSED] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(17)
})
