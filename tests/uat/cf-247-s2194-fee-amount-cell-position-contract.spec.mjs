// Guards: CF-247 s2194 FeeSchedule-AmountCellPosition (COORD-S1 releases 223 §3, 224 §3, 231 §3 and 233 §1 (c); approved by name by the Platform Admin 26 Dec 2026): fees.schedule_amount_cell_position is a generic optional [position, count] key registered with no value; with a value, a bound row whose segment prints another number of amount cells is held, and where the registration's amount header cannot name the column the position-th amount cell is the amount, with its own span; a header that names a column still decides; with no value nothing reads differently; Rule 0 §2, §4 and §5.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, fakePdf, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import * as E from '../../scripts/untether/equivalence.mjs'

const MIG = fs.readFileSync('supabase/migrations/20261217228000_cf247_s2194_fee_amount_cell_position_key.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2194_fee_amount_cell_position_key.sql', 'utf8')
const SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
const KEY = 'fees.schedule_amount_cell_position'
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
let O
test.beforeAll(async () => { O = await loadOps() })

// invented schedule (no university, address or catalogue value): one 2027 annual table whose rows print a semester amount then an annual amount
// (cases 15, 19 and 20's shape); one row prints the semester amount only (release 224 §3, draft 41's shape); one row prints three amounts.
const HEAD = '2027 International tuition fees per year'
const ROWS = ['Bachelor of Alpha | 000001A | $20,500 | $41,000', 'Bachelor of Beta | 000002B | $21,250 | $42,500', 'Master of Gamma | 000003C | $19,000',
  'Master of Delta | 000004D | $18,000 | $36,000 | $72,000']
const doc = (header = 'Course | CRICOS | Semester | Annual') => ['Fee schedule', HEAD, header, ...ROWS].join('\n')
const request = (extra, schedule = {}, text = doc()) => {
  const rules = { field: 'fees', keys: { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...extra } }
  return { op: 'fee_schedule_block', op_version: 1, job_id: 's2194', item_id: 's2194', evidence: { evidence_id: 's2194', sha256: sha(text), content_type: 'application/pdf',
    bytes_b64: Buffer.from(text).toString('base64') }, rules, rule_digest: sha(O.contract.canonicalJson(rules)),
    input: { identity: 's2194', schedule: { fee_year: 2027, fee_period: 'year', ...schedule } } }
}
// the container's answer: PDF rows handed in as text items, the way ops/op-rows.ts pdfRows reads them (fee-compare's fakePdf, one row per line)
const run = (req) => O.ops.runOp(req, { build: 's2194', maxBytes: 1 << 20, maxPages: 10,
  pdf: async () => fakePdf(Buffer.from(req.evidence.bytes_b64, 'base64').toString('utf8').split('\n')) })
const reads = (a) => a.result.rows.map((r) => [r.code, r.amount])
const held = (a) => a.result.excluded.map((x) => [x.code, x.reason])

test('the key is registered once, optional, with no value; the migration carries no catalogue value and its housekeeping lines', () => {
  expect(MIG).toMatch(/\('fees', 'schedule_amount_cell_position', '(?:[^']|'')+',\s*'(?:[^']|'')+',\s*'number_pair', null, 0,/)
  expect(MIG).toContain('on conflict do nothing;')
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: nothing/m)
  expect(MIG).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1\(|drop |delete from |create (or replace )?function/i)
  const KEYSQL = MIG.slice(MIG.indexOf('insert into pipeline.reader_rule_keys'), MIG.indexOf('on conflict do nothing;'))
  expect(KEYSQL.length).toBeGreaterThan(0)
  expect(KEYSQL).not.toMatch(/\$\s?[0-9]|\b20[0-9]{2}\b|\[[0-9]/)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2194")
  expect(O.fee.KEYS).toContainEqual({ key: KEY, kind: 'number_pair', required: false })
  expect(E.FEE_KEYS).toContain(KEY)
  // no position or count is held in code: the value is read from the key only
  expect(SRC).toContain('cellPosition: cellPosition(keys["fees.schedule_amount_cell_position"]),')
})

test('only two whole numbers 1 <= position <= count are a value; anything else reads as no value', () => {
  expect(O.fee.cellPosition([2, 2])).toEqual([2, 2])
  expect(O.fee.cellPosition([1, 3])).toEqual([1, 3])
  for (const v of [undefined, null, [], [2], [0, 2], [3, 2], [1.5, 2], ['2', '2'], [2, 2, 2], 'x']) expect(O.fee.cellPosition(v)).toBeNull()
})

test('with no value nothing changes: rows with two or more amounts and no amount header are AMBIGUOUS_AMOUNT, a one-amount row is read', async () => {
  const a = await run(request({}))
  expect(a.ok).toBe(true)
  expect(reads(a)).toEqual([['000003C', 19000]])
  expect(held(a)).toEqual([['000001A', 'AMBIGUOUS_AMOUNT'], ['000002B', 'AMBIGUOUS_AMOUNT'], ['000004D', 'AMBIGUOUS_AMOUNT']])
  // an invalid value is no value
  expect(reads(await run(request({ [KEY]: [3, 2] })))).toEqual([['000003C', 19000]])
})

test('with [2, 2]: the second amount cell is read with its own span; the one-amount and three-amount rows are held, never read', async () => {
  const a = await run(request({ [KEY]: [2, 2] }))
  expect(a.ok).toBe(true)
  expect(reads(a)).toEqual([['000001A', 41000], ['000002B', 42500]])
  expect(held(a)).toEqual([['000003C', 'AMOUNT_CELL_COUNT_DIFFERS'], ['000004D', 'AMOUNT_CELL_COUNT_DIFFERS']])
  // each amount is backed by its own cell (the second amount cell, column 3), never by the first
  expect(a.unbacked_values).toEqual([])
  for (const r of a.result.rows) {
    const span = a.spans.find((s) => s.id === r.span)
    expect(span.col).toBe(3)
    expect(span.text.replace(/[^0-9]/g, '')).toBe(String(r.amount))
  }
  // [1, 2] reads the first amount cell of the same rows
  expect(reads(await run(request({ [KEY]: [1, 2] })))).toEqual([['000001A', 20500], ['000002B', 21250]])
})

test('a registration amount header that names a column still decides: the key is read only where the header names none', async () => {
  // the header names the first amount column: today's rule reads it, whatever the key says
  const a = await run(request({ [KEY]: [2, 2] }, { amount_header: 'Semester' }, doc('Course | CRICOS | Semester | Annual')))
  expect(reads(a)).toEqual([['000001A', 20500], ['000002B', 21250]])
  // the header names the other column: held as today, never switched to the key's cell
  const b = await run(request({ [KEY]: [2, 2] }, { amount_header: 'Annual' }, doc('Course | CRICOS | Semester | Annual')))
  expect(reads(b)).toEqual([])
  expect(held(b)).toEqual([['000001A', 'AMBIGUOUS_AMOUNT'], ['000002B', 'AMBIGUOUS_AMOUNT'], ['000003C', 'AMOUNT_CELL_COUNT_DIFFERS'], ['000004D', 'AMOUNT_CELL_COUNT_DIFFERS']])
  // an amount header the header row does not print names no column: the key decides
  expect(reads(await run(request({ [KEY]: [2, 2] }, { amount_header: 'Tuition total' })))).toEqual([['000001A', 41000], ['000002B', 42500]])
})

test('the chosen cell is checked as the first cell is: another period\'s unit is a contradiction, a cell out of range is held', async () => {
  // a per-semester registration: the second cell prints another period's unit, so it is never read as the semester amount
  const unit = ['Fee schedule', '2027 International tuition fees per semester', 'Course | CRICOS | Fee | Fee', 'Bachelor of Alpha | 000001A | $20,500 | $41,000 / year'].join('\n')
  expect(held(await run(request({ [KEY]: [2, 2] }, { fee_period: 'semester' }, unit)))).toEqual([['000001A', 'PERIOD_CONTRADICTION']])
  expect(reads(await run(request({ [KEY]: [1, 2] }, { fee_period: 'semester' }, unit)))).toEqual([['000001A', 20500]])
  const range = ['Fee schedule', HEAD, 'Course | CRICOS | Semester | Annual', 'Bachelor of Alpha | 000001A | $20,500 | $4'].join('\n')
  const r = await run(request({ [KEY]: [2, 2] }, {}, range))
  expect(reads(r)).toEqual([])
  expect(held(r)).toEqual([['000001A', 'AMOUNT_CELL_COUNT_DIFFERS']])  // "$4" is no amount cell, so the row prints one
})
