// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T06 (application and event dates) runs one page through main's own reader and both start date writers on a scratch PostgreSQL: a closing date or an event date is never a start where the typed check is live, and the genuine extra term is kept
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'
import { reading } from '../fixtures/untether-acceptance/t06.mjs'

const WRITER = 'tests/fixtures/untether-acceptance/writer.sql'
const PROPOSED = 'tests/fixtures/proposed-sql/t06-d74-honours-typed-switch.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T06\.(\d+) /.exec(s)[1])))]

test('T06: the reader names what each date is, and Admit now writes only the genuine starts where the check is live', async () => {
  const { year, typed, sql } = await reading()
  expect(typed).toEqual([[`${year}-03-01`, 'candidate'], [`${year}-07-05`, 'candidate'], [`${year}-01-21`, 'hold', 'date_role_application'], [`${year}-01-28`, 'hold', 'date_role_event']])
  const passed = runCase('t06.sql', { set: 'admit', vars: { typed: 'false' }, before: [WRITER], sql })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5])
  expect(passed).toHaveLength(8)
})

test('T06 D74: with the proposed change the D74 writer asks the same check, and nothing changes where it is off', async () => {
  const passed = runCase('t06.sql', { set: 'admit', vars: { typed: 'true' }, before: [WRITER, PROPOSED], sql: (await reading()).sql })
  expect(steps(passed)).toEqual([1, 2, 3, 4, 5, 6])
  expect(passed).toHaveLength(10)
})
