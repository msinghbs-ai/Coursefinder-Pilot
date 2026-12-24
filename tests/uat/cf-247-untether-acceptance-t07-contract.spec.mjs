// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T07 (one international fee, from the page to both consumers) runs main's own fee writers, search document build and Website and Zoho course answers on a scratch PostgreSQL: the printed amount, year, currency and basis are kept with their proof and answered alike, and a page that does not prove the fee writes nothing
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const REPLACE = 'tests/fixtures/proposed-sql/t07-d74-fee-replace-after-slot-rule.sql'
const BAND = 'tests/fixtures/proposed-sql/t07-admit-now-fee-level-band.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T07\.(\d+) /.exec(s)[1])))]

test('T07: the printed fee is written once with its proof, and the Website and Zoho answer the same fee', () => {
  const passed = runCase('t07.sql', { set: 'fee', vars: { replaces: 'false', band: 'false' }, before: [FEE] })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
  expect(passed).toHaveLength(24)
})

test('T07 changed fee and level band: with the proposed changes D74 replaces a changed fee, and Admit now holds a fee outside its level', () => {
  const passed = runCase('t07.sql', { set: 'fee', vars: { replaces: 'true', band: 'true' }, before: [FEE, REPLACE, BAND] })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
  expect(passed).toHaveLength(25)
})
