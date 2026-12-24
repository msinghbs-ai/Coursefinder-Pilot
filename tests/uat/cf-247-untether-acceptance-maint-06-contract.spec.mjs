// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case MAINT-06 (failure isolation) runs main's own start date writer, leases, write guards and publication revisions on a scratch PostgreSQL: a lost apply, a held lease and a partial publication never repeat a write
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const WRITER = 'tests/fixtures/untether-acceptance/writer.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/maint-06-intake-lease-isolation.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^MAINT-06\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 12 }, (_, i) => i + 1)

test('MAINT-06: lost apply, lease contention and partial publication keep one write each', () => {
  const passed = runCase('maint-06.sql', { set: 'writer', vars: { isolated: 'false' }, before: [WRITER] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(36)
})

test('MAINT-06 lease isolation: with the proposed change a leased course waits and its healthy sibling is written', () => {
  const passed = runCase('maint-06.sql', { set: 'writer', vars: { isolated: 'true' }, before: [WRITER, PROPOSED] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed.filter((s) => s.startsWith('MAINT-06.5 '))).toHaveLength(3)
  expect(passed).toHaveLength(37)
})
