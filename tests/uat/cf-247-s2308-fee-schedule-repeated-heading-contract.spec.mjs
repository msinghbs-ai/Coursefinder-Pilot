// Guards: CF-247 s2308 FeeSchedule-NamedTableAndColumn, one heading over several tables (COORD-S1 releases 467 section 3, 471 section 2): a stored PDF list that prints the same column heading over many tables, with the fee
// beside an after-scholarship amount, is read row by row, each row under its own heading and the fee under the named column by its place on the page; only for a registration that names its amount column.
// Pure fixtures on an invented list: no university, address, code or amount of any catalogue.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
let O
test.beforeAll(async () => { O = await loadOps() })

const FEE = 'ANNUAL INTERNATIONAL STUDENT TUITION FEE 2027', AFTER = 'ANNUAL TUITION FEE AFTER SCHOLARSHIP'
// a page: a title, one wide column heading in one line, a side label between it and its rows, then the rows
const HEADLINE = [['COURSE', 40, 60], ['CODE', 200, 30], ['PROGRAM', 250, 40], ['YEARS', 300, 30], ['MIDYEAR', 340, 40], [FEE, 390, 90], [AFTER, 490, 90], ['CAMPUS', 590, 40], ['HOURS', 640, 30]]
const row = (title, code, fee, after, { short = false } = {}) => [[title, 40, 140], [code, 200, 40], ['1234', 250, 20], ['3', 310, 5], ...(short ? [] : [['✓', 355, 6]]), ...(fee ? [[fee, 420, 34]] : []), ...(after ? [[after, 520, 34]] : []), ['S/P', 600, 15], ['120', 645, 15]]
const page = (kind, ...rows) => [[['Invented International Guide', 40, 200]], HEADLINE, [[kind, 40, 80]], ...rows]
const pdf = (...pages) => ({ numPages: pages.length, getPage: async (n) => ({ getTextContent: async () => ({ items: pages[n - 1].flatMap((line, i) => line.map(([s, x, w]) => ({ str: s, transform: [1, 0, 0, 1, x, 900 - i * 12], width: w }))) }) }) })
const keys = (extra = {}) => ({ ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, 'fees.schedule_period_heading_patterns': ['year=\\bannual\\b'], 'fees.schedule_document_audience_patterns': ['International Guide'], 'fees.schedule_amount_range': [1000, 90000], ...extra })
const CODES = ['000001A', '000002B', '000003C', '000004D']
const schedule = { fee_year: 2027, fee_period: 'year', codes: CODES, amount_header: FEE, amount_by_header: true }
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
async function run(doc, sc = schedule, extra = {}) {
  const rules = { field: 'fees', keys: keys(extra) }
  const req = { op: 'fee_schedule_block', op_version: 1, job_id: 'j', item_id: 'i', evidence: { evidence_id: 'e', sha256: sha('x'), content_type: 'application/pdf', bytes_b64: Buffer.from('x').toString('base64') }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 'reg', schedule: sc } }
  return O.ops.runOp(req, { build: 'b', maxBytes: 1 << 20, maxPages: 10, pdf: async () => doc })
}
const read = (a) => a.result?.rows.map((r) => [r.code, r.amount]), why = (a) => a.result?.excluded.map((x) => [x.code, x.reason])
const TWO = () => pdf(page('Undergraduate degrees', row('Bachelor of One', '000001A', '$30,000', '$24,000'), row('Bachelor of Two', '000002B', '$32,000', '$25,600')), page('Postgraduate degrees', row('Master of Three', '000003C', '$34,000', '$27,200'), row('Diploma of Four', '000004D', '$36,000', '$36,000')))

test('every listed row of both tables is read under its own heading; the fee, never the amount after the scholarship; each row quotes its own heading', async () => {
  const a = await run(TWO())
  expect([a.ok, a.unbacked_values, read(a), why(a)]).toEqual([true, [], [['000001A', 30000], ['000002B', 32000], ['000003C', 34000], ['000004D', 36000]], []])
  expect(new Set(a.result.rows.map((r) => r.heading_span)).size).toBe(2)
  // the other column, only when the registration names it
  expect(read(await run(TWO(), { ...schedule, amount_header: AFTER }))).toEqual([['000001A', 24000], ['000002B', 25600], ['000003C', 27200], ['000004D', 36000]])
})

test('without the named amount column the list is refused by name, as before', async () => {
  const a = await run(TWO(), { fee_year: 2027, fee_period: 'year', codes: CODES })
  expect([a.ok, a.refusal, a.detail]).toEqual([false, 'NO_MATCH', 'FEE_SCHEDULE_TABLE_SCOPE_UNPROVED:heading_not_unique'])
})

test('a row with a missing cell still takes the fee by its place; a missing or extra amount is refused, never read from the next column', async () => {
  const doc = pdf(page('Undergraduate degrees', row('Bachelor of One', '000001A', '$30,000', '$24,000', { short: true }), row('Bachelor of Two', '000002B', '', '$25,600')), page('Postgraduate degrees', row('Master of Three', '000003C', '$34,000', '$27,200')))
  const a = await run(doc)
  expect(read(a)).toEqual([['000001A', 30000], ['000003C', 34000]]); expect(why(a)).toEqual([['000002B', 'AMOUNTS_DIFFER_FROM_HEADINGS']])
})

test('a code printed in two tables with two fees is held; with one fee it is read once; a table of another year is never read', async () => {
  const differ = await run(pdf(page('Undergraduate degrees', row('Bachelor of One', '000001A', '$30,000', '$24,000')), page('Postgraduate degrees', row('Bachelor of One', '000001A', '$31,000', '$24,000'), row('Master of Three', '000003C', '$34,000', '$27,200'))))
  expect(read(differ)).toEqual([['000003C', 34000]])
  const same = await run(pdf(page('Undergraduate degrees', row('Bachelor of One', '000001A', '$30,000', '$24,000')), page('Program table', row('Bachelor of One', '000001A', '$30,000', '$24,000'))))
  expect(read(same)).toEqual([['000001A', 30000]])
  const old = page('Older degrees', row('Master of Three', '000003C', '$29,000', '$20,000')).map((l) => l.map(([t, x, w]) => [t.replace('2027', '2026'), x, w]))
  expect(read(await run(pdf(...[page('Undergraduate degrees', row('Bachelor of One', '000001A', '$30,000', '$24,000')), page('Postgraduate degrees', row('Diploma of Four', '000004D', '$36,000', '$36,000')), old])))).toEqual([['000001A', 30000], ['000004D', 36000]])
})

test('a heading printed over three lines: its words are joined over their own column, so the fee is taken and never the amount after the scholarship', async () => {
  const words = [[['ANNUAL INTERNATIONAL', 390, 90], ['ANNUAL TUITION', 490, 90]], [['STUDENT TUITION', 390, 90], ['FEE AFTER', 490, 90]],
    [['COURSE', 40, 60], ['CODE', 200, 30], ['PROGRAM', 250, 40], ['YEARS', 300, 30], ['MIDYEAR', 340, 40], ['FEE 2027', 390, 90], ['SCHOLARSHIP FEE', 490, 90], ['CAMPUS', 590, 40], ['HOURS', 640, 30]]]
  const sheet = (kind, ...rows) => [[['Invented International Guide', 40, 200]], ...words, [[kind, 40, 80]], ...rows]
  const a = await run(pdf(sheet('Undergraduate degrees', row('Bachelor of One', '000001A', '$30,000', '$24,000')), sheet('Postgraduate degrees', row('Master of Three', '000003C', '$34,000', '$27,200', { short: true }))))
  expect([a.ok, a.unbacked_values, read(a), why(a)]).toEqual([true, [], [['000001A', 30000], ['000003C', 34000]], []])
})

test('a row that prints two codes gives its fee to neither; a course with its own row keeps its own fee', async () => {
  const a = await run(pdf(page('Undergraduate degrees', row('Bachelor of One', '000001A', '$30,000', '$24,000'), row('Bachelor of One / Bachelor of Two', '000001A / 000002B', '$39,000', '$31,200')), page('Postgraduate degrees', row('Master of Three', '000003C', '$34,000', '$27,200'))))
  expect(read(a)).toEqual([['000001A', 30000], ['000003C', 34000]])
})

test('source contract: only a registration that names its amount column; no heading, word, code or amount in code', () => {
  expect(SRC).toContain('if (scope.hold === "heading_not_unique" && sc.amount_by_header && sc.amount_header) table = null;')
  expect(SRC).toContain('under.reason === "AMOUNT_HEADING_NOT_FOUND" && P.placed')
  expect(SRC).not.toMatch(/scholarship|INDICATIVE|Postgraduate/i)
})
