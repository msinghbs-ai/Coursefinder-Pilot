// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case GATE-04 (isolation) runs main's own gap controller, read receipts and settling on a scratch PostgreSQL: a refusal, a lock or a stale answer leaves healthy siblings eligible, a changed rule reopens only its own pairs, and an unchanged replay writes nothing
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const steps = (list) => [...new Set(list.map((s) => Number(/^GATE-04\.(\d+) /.exec(s)[1])))]
const ALL = [1, 2, 3, 4, 5, 6, 7, 8]

test('GATE-04: a refusal, a lock and a stale answer stay with their own page; an unchanged replay writes nothing; one malformed pair is named and the run goes on (s2180)', () => {
  const passed = runCase('gate-04.sql', { set: 'gap' })
  expect(steps(passed)).toEqual(ALL)
  expect(passed.filter((s) => s.startsWith('GATE-04.8 '))).toHaveLength(4)
  expect(passed).toHaveLength(23)
})
