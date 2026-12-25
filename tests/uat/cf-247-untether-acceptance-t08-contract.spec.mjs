// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T08 (entry policy for India and Nepal) runs main's own machine check for a university's country table and the Website and Zoho entry answers on a scratch PostgreSQL: a student is told only their own country's qualification, scale and audience, and a minimum the page does not print is never made up
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const ENTRY = 'tests/fixtures/untether-acceptance/entry.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/t08-entry-minimum-possible-on-its-scale.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T08\.(\d+) /.exec(s)[1])))]

test('T08: each home country is told its own minimum on its own scale, and nothing is borrowed or guessed', () => {
  const passed = runCase('t08.sql', { set: 'entry', vars: { possible: 'false' }, before: [FEE, ENTRY] })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(passed).toHaveLength(17)
})

test('T08 possible minimum: with the proposed change, once the highest values are set, a number its scale cannot hold is left to a person', () => {
  const passed = runCase('t08.sql', { set: 'entry', vars: { possible: 'true' }, before: [FEE, ENTRY, PROPOSED] })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(passed).toHaveLength(20)
})
