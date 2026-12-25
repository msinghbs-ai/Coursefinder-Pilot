// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T20 (a second country, and a settings version rolled back) runs main's own writers, consumers and mapping-version routes on a scratch PostgreSQL: a university in another country goes through the same path with its own register and currency, and a roll-back restores exactly the earlier settings digest
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T20\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 6 }, (_, i) => i + 1)

test('T20: a second country goes through the same path with its own register and currency, one with no configuration is held, and a settings version is rolled back exactly', () => {
  const passed = runCase('t20.sql', { set: 'country', before: [FEE] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(20)
})
