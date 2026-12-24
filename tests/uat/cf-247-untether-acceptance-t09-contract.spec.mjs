// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T09 (fees on settings version 1, start dates on version 2) runs main's own fee and start date writers on a scratch PostgreSQL: each field is written only from a reading made with its own active settings, and a missing pointer, reading record or stored copy stops that field and authorises no other
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/t09-admit-now-reading-made-with-active-version.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T09\.(\d+) /.exec(s)[1])))]

test('T09: D74 writes each field only from its own active settings version', () => {
  const passed = runCase('t09.sql', { set: 'fields', vars: { asks: 'false' }, before: [FEE] })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(passed).toHaveLength(22)
})

test('T09 Admit now: with the proposed change it asks the same question for each field', () => {
  const passed = runCase('t09.sql', { set: 'fields', vars: { asks: 'true' }, before: [FEE, PROPOSED] })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(passed).toHaveLength(22)
})
