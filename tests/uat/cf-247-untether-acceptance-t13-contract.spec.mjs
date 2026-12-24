// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T13 (locked field, unrelated sibling, denied role) runs main's own course edit route, fee and start date writers and undo route on a scratch PostgreSQL: a value set or removed by a person never changes until the lock is released, its siblings go on, and the edit route refuses anyone below its role
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

test('T13: a locked fee holds against every writer, its siblings go on, and the server refuses a role that may not edit', () => {
  const passed = runCase('t13.sql', { set: 'locks', before: ['tests/fixtures/untether-acceptance/fee.sql'] })
  expect([...new Set(passed.map((s) => Number(/^T13\.(\d+) /.exec(s)[1])))]).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(passed).toHaveLength(26)
})
