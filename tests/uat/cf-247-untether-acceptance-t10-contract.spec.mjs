// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T10 (one malformed reading among 500) runs main's own start date and fee writers on jobs of 500 disposable pages on a scratch PostgreSQL: 499 reach their expected outcomes, the malformed one is held once, and nothing is written twice
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const WRITER = 'tests/fixtures/untether-acceptance/writer.sql'
const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T10\.(\d+) /.exec(s)[1])))]

// 500 pages a job: these take longer than an ordinary case
test.beforeEach(() => { test.setTimeout(240_000) })

test('T10 start dates: of 500 readings each writer gives 499 their own outcome and holds the malformed one (s2183)', () => {
  const passed = runCase('t10.sql', { set: 'admit', before: [WRITER] })
  expect(steps(passed)).toEqual([1, 2, 3, 4])
  expect(passed).toHaveLength(8)
})

test('T10 fees: of 500 readings each writer writes 499 and names the malformed one (s2183)', () => {
  const passed = runCase('t10-fees.sql', { set: 'fee', before: [FEE] })
  expect(steps(passed)).toEqual([5, 6])
  expect(passed).toHaveLength(5)
})
