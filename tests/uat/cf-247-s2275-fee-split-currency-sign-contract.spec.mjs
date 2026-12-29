// Guards: CF-247 s2275 (COORD-S1 release 443 §5): the operation fee_schedule_block reads a currency sign printed as its own cell beside its amount as one amount cell,
// as today's reader does since s2173; the quote is the cell the page prints. Invented schedules only.
import { test, expect } from '@playwright/test'
import * as F from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const S = '\u0024', head = 'International 2027 tuition fees per year'
const sc = { codes: ['012345A', '067890B'], fee_year: 2027, fee_period: 'year' }
let B, O, keys
test.beforeAll(async () => { B = await F.loadBaseline(); O = await F.loadOps(); keys = { ...F.EQUIVALENCE_RULES, 'all.cricos_code_patterns': ['^[0-9]{6}[0-9A-Z]$'], 'fees.schedule_amount_range': [1000, 200000] } })

test('the join: the sign and the amount after it, nothing else, with each cell\'s printed position', () => {
  const at = []
  expect(O.fee.joinCurrencySign(['a', S, '23,104', 'b'], at)).toEqual(['a', `${S} 23,104`, 'b'])
  expect(at).toEqual([0, 2, 3])
  expect(O.fee.joinCurrencySign([`AU ${S}`, '9'])).toEqual([`AU ${S} 9`])
  for (const same of [[S], [S, 'n/a'], ['x', '23,104'], ['ABCD', '9'], [`${S}5`, '6'], []]) expect(O.fee.joinCurrencySign(same)).toEqual(same)
})

test('a split and an unsplit row give the same rows as today\'s reader, and each keeps its printed line', () => {
  const rows = [head, `Example One | 012345A | ${S} | 23,104`, `Example Two | 067890B | ${S}24,500`]
  const doc = { type: 'application/pdf', schedule: sc, rows }
  const today = F.baselineRead(B, keys, doc), op = F.opRead(O.fee, O.rows, keys, doc)
  expect(today.ok && op.ok).toBe(true)
  expect(F.diff(today, op)).toEqual([])
  expect(op.rows.map((r) => [r.course_cricos ?? r.code, r.amount])).toEqual([['012345A', 23104], ['067890B', 24500]])
})

test('the quote of a split amount is the amount\'s own printed cell, so the value is backed', () => {
  const R = O.fee.compileRules(keys)
  const line = `Example One | 012345A | ${S} | 23,104`
  const [r] = O.fee.parseRows(R, [head, line]).rows
  const printed = line.split(' | ')
  expect(printed[r.feeCol]).toBe('23,104')
  expect(printed[r.codeCol]).toBe('012345A')
  expect(r.raw).toBe(line)
  expect(r.cellCount).toBe(3)  // the header row's own number of cells, so an amount column is still found by its header
})

test('several amounts with split signs: only the registration\'s amount header says which one was read', () => {
  const R = O.fee.compileRules(keys)
  const [r] = O.fee.parseRows(R, [`Example One | 012345A | ${S} | 23,104 | ${S} | 46,208`]).rows
  expect([r.amount, r.amountCells, r.cellCount, r.feeAt, r.feeCol]).toEqual([23104, 2, 4, 2, 3])
})
