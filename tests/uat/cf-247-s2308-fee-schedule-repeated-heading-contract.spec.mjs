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
const pdf = (...pages) => ({ numPages: pages.length, getPage: async (n) => ({ getTextContent: async () => ({ items: pages[n - 1].flatMap((line, i) => line.map(([s, x, w, turn]) => ({ str: s, transform: turn ? [0, 6 * turn, -6 * turn, 0, x, 900 - i * 12] : [1, 0, 0, 1, x, 900 - i * 12], width: w }))) }) }) })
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

test('headings printed on their side: the lines beside each other are one heading, so the fee stands under its own; the same words printed flat are refused, never guessed', async () => {
  // each heading line runs up the page: its printed length (w) is no width; the lines of one heading stand 7 apart, headings further
  const up = (words, x, turn) => words.map((s, i) => [s, x + 7 * i, 60, turn])
  const head = (turn, order = (w) => w) => [['COURSE', 40, 30], ...up(['CODE'], 206, turn), ...up(['PROGRAM'], 256, turn), ...up(['YEARS'], 306, turn), ...up(['MIDYEAR'], 350, turn),
    ...up(order(['ANNUAL', 'INTERNATIONAL', 'STUDENT TUITION', 'FEE 2027']), 427, turn), ...up(order(['ANNUAL TUITION', 'FEE AFTER', 'SCHOLARSHIP']), 527, turn), ...up(['CAMPUS'], 606, turn), ...up(['HOURS'], 650, turn)]
  const sheet = (h, kind, ...rows) => [[['Invented International Guide', 40, 200]], h, [[kind, 40, 80]], ...rows]
  const doc = (h) => pdf(sheet(h, 'Undergraduate degrees', row('Bachelor of One', '000001A', '$30,000', '$24,000'), row('Bachelor of Two', '000002B', '$32,000', '$25,600', { short: true })), sheet(h, 'Postgraduate degrees', row('Master of Three', '000003C', '$34,000', '$27,200')))
  const fees = [['000001A', 30000], ['000002B', 32000], ['000003C', 34000]]
  for (const h of [head(1), head(-1, (w) => [...w].reverse())]) { const a = await run(doc(h)); expect([read(a), why(a), a.result.amount_header, a.unbacked_values]).toEqual([fees, [], FEE, []]) }
  expect(read(await run(doc(head(1)), { ...schedule, amount_header: 'SCHOLARSHIP' }))).toEqual([['000001A', 24000], ['000002B', 25600], ['000003C', 27200]])
  expect(read(await run(doc(head(undefined))))).toEqual([])  // not on its side: seven separate headings, none of them the named one
  // the text of the rows is what it was: only the place of a cell on its side is told better
  const p = await O.rows.pdfRows(doc(head(1)), 5), q = await O.rows.pdfRows(doc(head(undefined)), 5)
  expect(p.pages.map((x) => x.rows)).toEqual(q.pages.map((x) => x.rows)); expect(p.pages[0].cells[1][1]).toEqual({ x: 200, w: 6, turn: 1 })
})

test('a heading whose bottom line prints only the fee cells, its other words and a raised one above: read by place, over several tables, for own codes too; a dash or sign in the named column is refused', async () => {
  const top = [['st', 423, 4], ['st', 523, 4]], mid = [['Course', 40, 30], ['Code', 200, 20], ['Years', 250, 25], ['1', 420, 3], ['term', 429, 15], ['1', 520, 3], ['year', 529, 15]], fee = [['fee (Q)', 420, 30], ['fee (Q)', 520, 30]]
  const line = (t, c, a, b) => [[t, 40, 140], [c, 200, 20], ['3', 250, 5], [a, 420, 24], [b, 520, 24]]
  const doc = pdf([[['International courses and fees 2027', 40, 200]], [['ARTS', 40, 30]], top, mid, fee, [['Crafts', 40, 40]], line('Bachelor of One', 'QA01', '17 000', '34 000'), line('Bachelor of Two', 'QB02', '15 300', '32 000'), [['TRADES', 40, 40]], top, mid, fee,
    line('Bachelor of Three', 'QC03', '14 000', '28 000'), line('Certificate of Four', 'QD04', '15 500', '~')])
  const extra = { 'fees.schedule_own_code_cell_patterns': ['^Q[A-Z][0-9]{2}$'], 'fees.schedule_amount_cell_patterns': ['^[0-9]{1,3}(?: [0-9]{3})+$'], 'fees.schedule_document_audience_patterns': ['International courses'], 'fees.schedule_period_heading_patterns': ['year=courses and fees'] }
  const sc = (h) => ({ fee_year: 2027, fee_period: 'year', row_code: 'own_code', amount_header: h, amount_by_header: true })
  const a = await run(doc, sc('1 year fee (Q)'), extra)
  expect([read(a), why(a), a.result.rows.map((r) => r.own_code_prints)]).toEqual([[['QA01', 34000], ['QB02', 32000], ['QC03', 28000]], [['QD04', 'AMOUNTS_DIFFER_FROM_HEADINGS']], [1, 1, 1]])
  expect(read(await run(doc, sc('1 term fee (Q)'), extra)).slice(0, 3)).toEqual([['QA01', 17000], ['QB02', 15300], ['QC03', 14000]])
})

test('a course that prints a fee for each of several groups has no single fee: refused; the next course is read', async () => {
  const more = (a, b) => [[a, 420, 34], [b, 520, 34]]
  const a = await run(pdf(page('Research degrees', row('Doctor of One', '000001A', '$17,000', '$34,000'), more('$19,000', '$39,000'), row('Doctor of Two', '000002B', '$20,000', '$15,000')), page('Other degrees', row('Master of Three', '000003C', '$34,000', '$27,200'))))
  expect([read(a), why(a)]).toEqual([[['000002B', 20000], ['000003C', 34000]], [['000001A', 'SEVERAL_AMOUNTS_FOR_CODE']]])
})

test('one word printed as touching pieces is one cell, for a list that names its amount column only; pieces a space apart stay two', async () => {
  const cell = (y, ...c) => c.map(([str, x, w]) => ({ str, width: w, transform: [8, 0, 0, 8, x, y] }))
  const items = [...cell(700, ['International courses and fees 2027', 40, 200]), ...cell(660, ['Course', 40, 30], ['Code', 200, 20], ['Years', 250, 25], ['1 term', 420, 24], ['1 year', 520, 24]), ...cell(650, ['fee (Q)', 420, 30], ['fee (Q)', 520, 30]),
    ...cell(630, ['Bachelor of One', 40, 90], ['Q', 200, 4], ['A', 204, 4], ['01', 208, 8], ['3', 250, 5], ['20 210', 420, 24], ['4', 520, 4], ['1 820', 524.1, 20]), ...cell(610, ['Bachelor of Two', 40, 90], ['QB02', 200, 20], ['3', 250, 5], ['15 000', 420, 24], ['3', 520, 4], ['1 000', 526, 20])]
  const doc = { numPages: 1, getPage: async () => ({ getTextContent: async () => ({ items }) }) }
  const extra = { 'fees.schedule_own_code_cell_patterns': ['^Q[A-Z][0-9]{2}$'], 'fees.schedule_amount_cell_patterns': ['^[0-9]{1,3}(?: [0-9]{3})+$'], 'fees.schedule_document_audience_patterns': ['International courses'], 'fees.schedule_period_heading_patterns': ['year=courses and fees'] }
  const a = await run(doc, { fee_year: 2027, fee_period: 'year', row_code: 'own_code', amount_header: '1 year fee (Q)', amount_by_header: true }, extra)
  expect([read(a), a.unbacked_values]).toEqual([[['QA01', 41820]], []])
  expect(why(a)).toEqual([['QB02', 'AMOUNT_MARKED']])  // a gap of a quarter letter height: not one number, so the digit beside the amount refuses the row
  expect((await O.rows.pdfRows(doc, 5)).pages[0].rows[3]).toBe('Bachelor of One | Q | A | 01 | 3 | 20 210 | 4 | 1 820')  // every other list: the cells as before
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
