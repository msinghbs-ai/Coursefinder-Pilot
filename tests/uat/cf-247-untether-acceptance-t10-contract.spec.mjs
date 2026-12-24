// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T10 (one malformed reading among 500) runs main's own start date and fee writers on jobs of 500 disposable pages on a scratch PostgreSQL: 499 reach their expected outcomes, the malformed one is held once, and nothing is written twice
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const WRITER = 'tests/fixtures/untether-acceptance/writer.sql'
const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const DATE = 'tests/fixtures/proposed-sql/t10-admit-now-malformed-date.sql'
const AMOUNT = 'tests/fixtures/proposed-sql/t10-admit-now-malformed-fee.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T10\.(\d+) /.exec(s)[1])))]
const main = { isolates: 'false', d74: 'true' }
const proposed = { isolates: 'true', d74: 'false' }

// 500 pages a job: these take longer than an ordinary case
test.beforeEach(() => { test.setTimeout(240_000) })

test('T10 start dates: of 500 readings D74 gives 499 their own outcome and holds the malformed one once', () => {
  const passed = runCase('t10.sql', { set: 'admit', vars: main, before: [WRITER] })
  expect(steps(passed)).toEqual([1, 2, 3, 4])
  expect(passed).toHaveLength(7)
})

test('T10 fees: of 500 readings D74 writes 499 and holds the malformed one once', () => {
  const passed = runCase('t10-fees.sql', { set: 'fee', vars: main, before: [FEE] })
  expect(steps(passed)).toEqual([5, 6])
  expect(passed).toHaveLength(5)
})

test('T10 Admit now: with the proposed changes it writes the 499 and names the malformed one', () => {
  expect(runCase('t10.sql', { set: 'admit', vars: proposed, before: [WRITER, DATE] })).toHaveLength(3)
  expect(runCase('t10-fees.sql', { set: 'fee', vars: proposed, before: [FEE, AMOUNT] })).toHaveLength(2)
})
