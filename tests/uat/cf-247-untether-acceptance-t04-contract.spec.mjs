// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T04 (multiple international views) runs main's own start date proofs and writer on a scratch PostgreSQL: only the view with the matching university, course, campus, audience, edition and pinned copy is used
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

test('T04: of nine stored views only the matching one is written, with its own copy on the receipt; views that disagree wait for a person (s2180)', () => {
  const passed = runCase('t04.sql', { set: 'writer', before: ['tests/fixtures/untether-acceptance/writer.sql'] })
  expect([...new Set(passed.map((s) => Number(/^T04\.(\d+) /.exec(s)[1])))]).toEqual(Array.from({ length: 11 }, (_, i) => i + 1))
  expect(passed).toHaveLength(19)
})
