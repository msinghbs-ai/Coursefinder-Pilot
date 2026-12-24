// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T12 (supersession and rollback) runs main's own fee writers and governed undo routes on a scratch PostgreSQL: a valid change is applied once, a replacement that fails at any step leaves the old value and its history as they were, and each way back returns exactly the value it names, once
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/t12-older-copy-never-replaces-newer.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T12\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 11 }, (_, i) => i + 1)

test('T12: a change is applied once, a failed one leaves the old value and its history, and each way back is exact', () => {
  const passed = runCase('t12.sql', { set: 'undo', vars: { newest: 'false' }, before: [FEE] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(31)
})

test('T12 older copy: with the proposed change a reading of an older stored copy never replaces the value of a newer one', () => {
  const passed = runCase('t12.sql', { set: 'undo', vars: { newest: 'true' }, before: [FEE, PROPOSED] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(31)
})
