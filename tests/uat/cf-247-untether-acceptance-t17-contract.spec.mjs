// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T17 (publication unavailable, then restored) runs main's own fee writers, publisher and queue run on a scratch PostgreSQL: while the search document build is busy a fee is recorded once and both consumers agree on the last published answer; when it is back both answer the new value; a build that fails keeps no unpublished value
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/t17-queue-closes-waiting-revisions.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T17\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 8 }, (_, i) => i + 1)

test('T17: a fee written while publication is unavailable has one record and reaches both consumers once it is back', () => {
  const passed = runCase('t17.sql', { set: 'publish', vars: { closes: 'false' }, before: [FEE] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(24)
})

test('T17 revision: with the proposed change the queue run that catches up also closes the waiting revisions', () => {
  const passed = runCase('t17.sql', { set: 'publish', vars: { closes: 'true' }, before: [FEE, PROPOSED] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(24)
})
