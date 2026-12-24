// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance cases GATE-01 (precedence) and GATE-05 (rollback) on the active mapping-version pointer run main's own switch, roll-back, writer and proofs on a scratch PostgreSQL
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const BASE = ['writer.sql', 'pointer.sql'].map((f) => `tests/fixtures/untether-acceptance/${f}`)
const PROPOSED = 'tests/fixtures/proposed-sql/gate-05-rollback-expected-version.sql'
const steps = (list) => [...new Set(list.map((s) => s.split(' ')[0]))]
const ALL = [1, 2, 3, 4, 5].map((n) => `GATE-01.${n}`).concat([1, 2, 3, 4, 5, 6, 7].map((n) => `GATE-05.${n}`))

test('GATE-01 and GATE-05: the active version decides, and a roll-back restores the prior version and keeps what was written', () => {
  const passed = runCase('gate-01-05.sql', { set: 'pointer', vars: { fenced: 'false' }, before: BASE })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(28)
})

test('GATE-05 lost answer: with the proposed change a repeated roll-back is refused', () => {
  const passed = runCase('gate-01-05.sql', { set: 'pointer', vars: { fenced: 'true' }, before: [...BASE, PROPOSED] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed.filter((s) => s.includes('GAP'))).toEqual([])
  expect(passed).toHaveLength(28)
})
