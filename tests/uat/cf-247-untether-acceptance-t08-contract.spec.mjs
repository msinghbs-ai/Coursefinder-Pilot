// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T08 (entry policy for India and Nepal) runs main's own machine check for a university's country table and the Website and Zoho entry answers on a scratch PostgreSQL: a student is told only their own country's qualification, scale and audience, and a minimum the page does not print is never made up, and once the highest value of a scale is set (entry.scale_max, s2185) a number above it is left to a person
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const ENTRY = 'tests/fixtures/untether-acceptance/entry.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T08\.(\d+) /.exec(s)[1])))]

test('T08: each home country is told its own minimum on its own scale, nothing is borrowed or guessed, and a number its scale cannot hold is left to a person', () => {
  const passed = runCase('t08.sql', { set: 'entry', before: [FEE, ENTRY] })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(passed).toHaveLength(19)
})
