// Guards: CF-247 s2285 FeeSchedule-NamedTableAndColumn, the code on the line below its row (COORD-S1 release 466 section 2): a stored PDF list that prints a course's amounts on one line and its
// registry code on the next is read only for a registration that says so (row_code registry_below) and names its amount column; heading words and amounts are joined by their place on the page;
// an amount printed with spaces between its thousands is one number; the dispatcher hands the registration's statements to the container and today's parser never reads such a list.
// Pure fixtures on an invented list: no university, address, code or amount of any catalogue.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS, fakePdf } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const MIGDIR = 'supabase/migrations', W = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
let O, D
test.beforeAll(async () => {
  O = await loadOps()
  const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 's2285-')), 'd.mjs')
  execFileSync('node_modules/.bin/esbuild', ['supabase/functions/fee-schedule-etl/ops-dispatch.ts', '--bundle', '--format=esm', '--platform=neutral', `--outfile=${out}`], { stdio: 'pipe' })
  D = await import(out)
})

// a page: each line a list of [text, left edge, width]; the heading is printed on three lines, its words over their own column
const HEAD = [[['Invented International Guide', 48, 120]], [['The annual fee is for full-time study in 2027', 48, 200]],
  [['nd', 443, 4], ['nd', 405, 4]], [['1', 440, 3], ['part', 449, 15], ['2', 403, 3], ['whole', 411, 17]],
  [['Course', 48, 25], ['Years', 250, 30], ['Where', 300, 39], ['fee (Q$)', 402, 26], ['fee (Q$)', 439, 26], ['Score', 481, 25]]]
const course = (code, first, second, extra = {}) => [[[extra.title ?? 'Bachelor of Invention', 48, 90]], ...(extra.above ?? []),
  [['3', 260, 11], ['XYZ', 315, 14], ...(first ? [[first, 405, 22]] : []), ...(second ? [[second, 442, 22]] : []), ['6', 477, 4], ['5.5', 490, 10]], ...(extra.between ?? []),
  [['Own: Q1', 48, 50], [`Code: ${code}`, 107, 48]], [['Words about the course.', 48, 300]]]
const page = (...blocks) => [...HEAD, ...blocks.flat()]
const pdf = (...pages) => ({ numPages: pages.length, getPage: async (n) => ({ getTextContent: async () => ({ items: pages[n - 1].flatMap((line, i) =>
  line.map(([s, x, w]) => ({ str: s, transform: [1, 0, 0, 1, x, 900 - i * 10], width: w }))) }) }) })
const keys = (extra = {}) => ({ ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, 'fees.schedule_amount_cell_patterns': ['^[0-9]{1,3}(?: [0-9]{3})+$'],
  'fees.schedule_period_heading_patterns': ['year=\\bannual fee is for full-time study\\b'], 'fees.schedule_document_audience_patterns': ['International Guide'], 'fees.schedule_amount_range': [1000, 90000], ...extra })
const schedule = { fee_year: 2027, fee_period: 'year', row_code: 'registry_below', amount_header: '2 whole fee (Q$)', amount_by_header: true }
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
async function run(doc, sc = schedule, extra = {}, type = 'application/pdf') {
  const rules = { field: 'fees', keys: keys(extra) }
  const req = { op: 'fee_schedule_block', op_version: 1, job_id: 'j', item_id: 'i', evidence: { evidence_id: 'e', sha256: sha('x'), content_type: type, bytes_b64: Buffer.from('x').toString('base64') }, rules,
    rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 'reg', schedule: sc } }
  return O.ops.runOp(req, { build: 'b', maxBytes: 1 << 20, maxPages: 10, pdf: async () => doc })
}
const read = (a) => a.result?.rows.map((r) => [r.code, r.amount])
const why = (a) => a.result?.excluded.map((x) => [x.code, x.reason])

test('the amount under the named heading, whichever column it is; the code from the line below; both quoted from the page', async () => {
  const doc = pdf(page(course('000001A', '34 000', '17 000'), course('000002B', '29 000', '14 500')))
  const a = await run(doc)
  expect([a.ok, a.unbacked_values, read(a)]).toEqual([true, [], [['000001A', 34000], ['000002B', 29000]]])
  expect(read(await run(doc, { ...schedule, amount_header: '1 part fee (Q$)' }))).toEqual([['000001A', 17000], ['000002B', 14500]])
  const span = (id) => a.spans.find((s) => s.id === id), r = a.result.rows[0]
  expect([span(r.code_span).kind, span(r.code_span).text, span(r.span).kind, span(r.span).text]).toEqual(['line', 'Own: Q1 | Code: 000001A', 'cell', '34 000'])
  expect(span(r.span).row).toBe(span(r.code_span).row - 1)
  // the worker takes the same rows, each with both quotes
  const m = D.mapAnswer(a)
  expect([m.ok, m.rows[0].amount, m.rows[0].raw]).toEqual([true, 34000, 'Own: Q1 | Code: 000001A\n34 000'])
})

test('refused by name: a missing, not applicable or extra amount; a mark at the amount; no row above; a heading named nowhere or twice', async () => {
  const one = async (...b) => why(await run(pdf(page(course('000001A', '34 000', '17 000'), ...b))))
  expect(await one(course('000002B', '~', '17 000'))).toEqual([['000002B', 'AMOUNTS_DIFFER_FROM_HEADINGS']])
  expect(await one(course('000002B', '34 000', null))).toEqual([['000002B', 'AMOUNTS_DIFFER_FROM_HEADINGS']])
  const extra = course('000002B', '34 000', '17 000'); extra[1].push(['12 000', 520, 22])
  expect(await one(extra)).toEqual([['000002B', 'AMOUNTS_DIFFER_FROM_HEADINGS']])
  expect(await one(course('000002B', '34 000', '17 000', { above: [[['#', 420, 3]]] }))).toEqual([['000002B', 'AMOUNT_MARKED']])
  expect(await one(course('000002B', '34 000', '17 000', { between: [[['*', 420, 3]]] }))).toEqual([['000002B', 'AMOUNT_MARKED']])
  // a mark at another column says nothing about this amount
  expect(await one(course('000002B', '34 000', '17 000', { above: [[['*', 323, 3]]], between: [[['*', 308, 3]]] }))).toEqual([])
  expect(await one(course('000002B', '34 000', '17 000', { between: [[['More words', 48, 60]]] }))).toEqual([['000002B', 'NO_FEE_ROW_ABOVE_CODE']])
  expect(await one(course('000002B', null, null))).toEqual([['000002B', 'NO_FEE_ROW_ABOVE_CODE']])
  const all = pdf(page(course('000001A', '34 000', '17 000')))
  expect(why(await run(all, { ...schedule, amount_header: 'fee (Q$)' }))).toEqual([['000001A', 'AMOUNT_HEADING_NOT_UNIQUE']])
  expect(why(await run(all, { ...schedule, amount_header: '3 whole fee (Q$)' }))).toEqual([['000001A', 'AMOUNT_HEADING_NOT_FOUND']])
})

test('a page break parts a row from its code and a table from its heading; two codes on one line are no course; two amounts for one code are none', async () => {
  const c = course('000002B', '34 000', '17 000')
  expect(why(await run(pdf(page(course('000001A', '30 000', '15 000'), c.slice(0, 2)), page(c.slice(2)))))).toEqual([['000002B', 'NO_FEE_ROW_ABOVE_CODE']])
  expect(why(await run(pdf(page(course('000001A', '30 000', '15 000')), c)))).toEqual([['000002B', 'AMOUNT_HEADING_NOT_FOUND']])
  const two = await run(pdf(page(course('000001A', '30 000', '15 000'), course('000002B Code: 000003C', '34 000', '17 000'))))
  expect([read(two), two.result.skipped.held_identity]).toEqual([[['000001A', 30000]], [{ codes: ['000002B', '000003C'], reason: 'CODE_LINE_NOT_ONE_CODE' }]])
  const differ = await run(pdf(page(course('000001A', '30 000', '15 000'), course('000001A', '34 000', '17 000'))))
  expect([read(differ), differ.result.skipped.differing_fees]).toEqual([[], ['000001A']])
  // the same course printed again with the same amount is one row
  expect(read(await run(pdf(page(course('000001A', '30 000', '15 000'), course('000001A', '30 000', '15 000')))))).toEqual([['000001A', 30000]])
})

test('a year of another matter between the heading and the row still stops it, unless the rule names the phrase', async () => {
  const doc = pdf([...page(course('000001A', '34 000', '17 000')), [['Best of Lists 2026', 48, 90]], ...HEAD.slice(2), ...course('000002B', '34 000', '17 000')])
  expect(why(await run(doc))).toEqual([['000002B', 'OTHER_YEAR']])
  expect(read(await run(doc, schedule, { 'fees.schedule_not_fee_year_patterns': ['\\bBest of Lists 20[0-9]{2}\\b'] }))).toEqual([['000001A', 34000], ['000002B', 34000]])
})

test('only as stated: without the amount column, with a named table, from a web page, or with an unknown value it is refused; a silent registration reads as before', async () => {
  const doc = pdf(page(course('000001A', '34 000', '17 000'))), r = async (...x) => { const a = await run(...x); return [a.ok, a.refusal] }
  expect(await r(doc, { ...schedule, amount_by_header: false })).toEqual([false, 'RULE_KEY_MISSING'])
  expect(await r(doc, { ...schedule, table_heading: 'Any table' })).toEqual([false, 'RULE_VALUE_INVALID'])
  expect(await r(doc, { ...schedule, header: 'x' }, {}, 'text/html')).toEqual([false, 'CONTENT_TYPE_UNSUPPORTED'])
  expect(await r(doc, { ...schedule, row_code: 'below' })).toEqual([false, 'RULE_VALUE_INVALID'])
  expect(read(await run(doc, { fee_year: 2027, fee_period: 'year' }))).toEqual([])
  // PDF rows are the same text as before; the places are beside them
  const d = await O.rows.pdfRows(fakePdf(['a | b', 'c']), 10)
  expect(d.pages[0].rows).toEqual(['a | b', 'c']); expect(d.pages[0].cells.map((x) => x.length)).toEqual([2, 1])
})

test('the dispatcher hands the statements on only when stated; today\'s parser never reads a list that states one', () => {
  const plain = { fee_year: 2027, fee_period: 'year', amountHeader: 'Fee' }
  expect(D.opSchedule(plain)).toEqual({ fee_year: 2027, fee_period: 'year', amount_header: 'Fee' })
  expect(D.opSchedule({ ...plain, rowCode: 'registry_below', amountByHeader: true, tableHeading: 'T' })).toEqual({ fee_year: 2027, fee_period: 'year', amount_header: 'Fee', row_code: 'registry_below', amount_by_header: true, table_heading: 'T' })
  expect([D.operationOnly(undefined), D.operationOnly(plain), D.operationOnly({ rowCode: 'own_code' }), D.operationOnly({ amountByHeader: true }), D.operationOnly({ tableHeading: 'T' })]).toEqual([false, false, true, true, true])
  const at = (s) => { expect(W.split(s).length, s).toBe(2); return W.indexOf(s) }
  expect(at('if (!core && operationOnly(reg[t(body.schedule)])) {')).toBeLessThan(at('const groupMode = sc.groupRows === true;'))
  expect(W).toContain('reason: "FEE_SCHEDULE_OPERATION_ONLY"')
})

test('source contract: the registration\'s closed set in the database and the operation; no heading, word, code or amount in code', () => {
  const mig = fs.readdirSync(MIGDIR).map((f) => `${MIGDIR}/${f}`).filter((f) => f.endsWith('.sql')).map((f) => fs.readFileSync(f, 'utf8')).find((t) => t.includes('fee_schedule_registrations_row_code_check check'))
  expect(mig).toContain("check (row_code in ('registry', 'own_code', 'registry_below'))")
  expect(mig).toContain("if v_code = 'registry_below' and (not p_amount_by_header or exists (select 1 from pipeline.fee_schedule_registrations t where t.schedule_key = p_schedule and t.table_heading is not null)) then")
  expect(mig).toContain("select r.table_heading, r.amount_by_header and r.row_code <> 'registry_below', r.amount_header_quote into v_before, v_abh, v_hdr")
  const fn = SRC.slice(SRC.indexOf('export function codeBelowRows('))
  expect(fn).not.toMatch(/\b\d{6}[A-Z]\b|\bcricos\b|\bA\$|first|term|\b20\d\d\b/i)
})
