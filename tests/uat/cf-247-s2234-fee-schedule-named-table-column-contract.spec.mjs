// Guards: CF-247 s2234 FeeSchedule-NamedTableAndColumn (approved by name by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list, release 370 §4; release 400 §2; RULE 0 §5): a fee list's registration may name the one table it reads, by the words printed above it, and the amount column, by its header words; without both proved on the copy the list is refused by name; a registration that names no table reads as before.
// Pure fixtures on invented lists in the four shapes release 400 §2 names (no university, address, code or amount of any catalogue): one heading
// repeated over several tables with an amount and an after-scholarship amount; an annual and a half-year column; one table per faculty under the same
// column heading with an earlier year's table below and a code shared by two degrees; one code against two amounts. Built on s2225 (FeeSchedule-OwnCodeRows).
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS, fakePdf } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
const IDX = fs.readFileSync('cloudflare/reader-burst/container/ops/op-index.ts', 'utf8')
let O
test.beforeAll(async () => { O = await loadOps() })

const keys = (extra = {}) => ({ ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...extra })
const rules = (extra = {}) => O.fee.compileRules(keys(extra))
// a PDF row stream: the rows are also the heading lines
const read = (R, rows, sc) => {
  const P = { rows, headings: rows, place: (l) => l, header: (l) => O.fee.headerAbove(R, rows, l) }
  const named = sc.table_heading !== undefined ? O.fee.namedTable(R, P, sc) : undefined
  const r = O.fee.readSchedule(R, rows, rows, sc, true, false, named)
  if (!r.ok) return { refused: r.reason, detail: r.detail ?? null }
  const out = O.fee.bindRows(R, r.rows, P, sc, null)
  const res = O.fee.resolveBound(out.rows)
  return { bound: res.rows.map((x) => [x.code, x.amount]), differing: res.differing, excluded: out.excluded.map((x) => [x.code, x.reason]),
    held: r.skipped.held_identity.map((h) => [h.codes, h.reason]), table: r.table }
}
const HEAD = '2027 International tuition fees per year'
const named = (table_heading, amount_header, extra = {}) => ({ fee_year: 2027, fee_period: 'year', table_heading, amount_header, amount_by_header: true, ...extra })

// shape 1: one heading repeated over two tables; the first amount is the fee, the second is after a scholarship (never the second)
const REPEATED = ['School of Alpha courses', HEAD, 'Course | CRICOS | Annual fee | Fee after scholarship', 'Bachelor of One | 000001A | $30,000 | $24,000',
  'School of Beta courses', HEAD, 'Course | CRICOS | Annual fee | Fee after scholarship', 'Bachelor of Two | 000002B | $32,000 | $25,600', 'Master of Three | 000003C | $34,000 | $27,200']

test('shape 1: the named table only, and the amount under the named column, never the after-scholarship amount', () => {
  const R = rules()
  const r = read(R, REPEATED, named('School of Beta courses', 'Annual fee', { codes: ['000002B', '000003C'] }))
  expect(r.bound).toEqual([['000002B', 32000], ['000003C', 34000]])
  expect(r.table).toBe('School of Beta courses')
  // the other table under the same heading is not read
  expect(read(R, REPEATED, named('School of Alpha courses', 'Annual fee')).bound).toEqual([['000001A', 30000]])
  // today (no table named, codes listed): the reading scopes to the first table under the repeated heading, so the listed codes are held and none is read
  const today = read(R, REPEATED, { fee_year: 2027, fee_period: 'year', codes: ['000002B', '000003C'], amount_header: 'Annual fee' })
  expect([today.bound, today.held]).toEqual([[], [[['000002B', '000003C'], 'CODE_NOT_UNIQUE_IN_TABLE']]])
})

test('shape 2: the annual column, never the half-year column', () => {
  const rows = ['International students', HEAD, 'Course | CRICOS | Annual fee | Half-year fee', 'Bachelor of Four | 000004D | $28,000 | $14,000']
  expect(read(rules(), rows, named('International students', 'Annual fee')).bound).toEqual([['000004D', 28000]])
})

test('shape 3: one table per faculty under the same column heading, an earlier year\'s table below, a code shared by two degrees', () => {
  const COL = 'Course | CRICOS | 2027 approximate annual cost | 2027 commencement fee'
  const rows = ['Faculty of Alpha', HEAD, COL, 'Master of Five | 000005E | $40,000 | $2,000',
    'Faculty of Beta', HEAD, COL, 'Master of Six | 000006F | $41,000 | $2,000', 'Master of Six (Extended) | 000006F | $41,000 | $2,000', 'Master of Seven | 000007G | $43,000 | $2,000',
    '2026 International tuition fees per year', COL.replaceAll('2027', '2026'), 'Master of Seven | 000007G | $39,000 | $1,800']
  const r = read(rules(), rows, named('Faculty of Beta', '2027 approximate annual cost', { codes: ['000006F', '000007G'] }))
  // the 2026 table below ends the named table: its amount is never read
  expect(r.bound).toEqual([['000007G', 43000]])
  // a listed code printed twice in the named table is held by name, never read once
  expect(r.held).toEqual([[['000006F'], 'CODE_NOT_UNIQUE_IN_TABLE']])
  // the faculty above is not read
  expect(read(rules(), rows, named('Faculty of Alpha', '2027 approximate annual cost')).bound).toEqual([['000005E', 40000]])
})

test('shape 4: one code against two amounts (two specialisations) is refused, never one fee', () => {
  const rows = ['Research degrees', HEAD, 'Course | CRICOS | Annual fee', 'Doctor of Eight (Specialisation A) | 000008H | $36,000', 'Doctor of Eight (Specialisation B) | 000008H | $38,000']
  const r = read(rules(), rows, named('Research degrees', 'Annual fee'))
  expect(r.bound).toEqual([])
  expect(r.differing).toEqual(['000008H'])
})

test('refused by name: words found nowhere, found twice, too short; a table named without its amount column', () => {
  const R = rules()
  expect(read(R, REPEATED, named('School of Gamma courses', 'Annual fee'))).toMatchObject({ refused: 'FEE_SCHEDULE_NAMED_TABLE_UNPROVED', detail: 'table_heading_not_found' })
  expect(read(R, REPEATED, named('courses', 'Annual fee'))).toMatchObject({ refused: 'FEE_SCHEDULE_NAMED_TABLE_UNPROVED', detail: 'table_heading_not_unique' })
  expect(read(R, REPEATED, named('Alp', 'Annual fee'))).toMatchObject({ refused: 'FEE_SCHEDULE_NAMED_TABLE_UNPROVED', detail: 'table_heading_too_short' })
  expect(read(R, REPEATED, { fee_year: 2027, fee_period: 'year', table_heading: 'School of Beta courses', amount_header: 'Annual fee' }))
    .toMatchObject({ refused: 'FEE_SCHEDULE_NAMED_TABLE_UNPROVED', detail: 'amount_column_not_named' })
  // a data line never names a table, even when it prints the words
  const dataWords = ['Intro', HEAD, 'Course | CRICOS | Annual fee', 'School of Beta courses | 000009J | $30,000']
  expect(read(R, dataWords, named('School of Beta courses', 'Annual fee'))).toMatchObject({ detail: 'table_heading_not_found' })
})

test('release 406 §1: every width is searched and each distinct smallest place counted once; a heading on one line and wrapped elsewhere is not unique', () => {
  const R = rules()
  const want = named('Faculty of Beta', 'Annual fee')
  const at = (headings) => O.fee.namedTable(R, { rows: ['Master of Six | 000006F | $41,000'], headings, place: () => headings.length }, want)
  // Programme Control's headings: once on one line, once wrapped over two lines; refused, never read from the first place
  expect(at(['Faculty of Beta', 'Other heading', 'Faculty of', 'Beta'])).toMatchObject({ hold: 'table_heading_not_unique' })
  // the same two places in the other order
  expect(at(['Faculty of', 'Beta', 'Other heading', 'Faculty of Beta'])).toMatchObject({ hold: 'table_heading_not_unique' })
  // one wrapped place alone reads once: it is not counted again at width three
  const one = at(['Intro', 'Faculty of', 'Beta', HEAD])
  expect(one).toMatchObject({ hold: null })
  expect(one.table).toBe('Faculty of\nBeta')
  // one place on one line, with neighbours above and below, reads once
  expect(at(['Intro', 'Faculty of Beta', HEAD])).toMatchObject({ hold: null, table: 'Faculty of Beta' })
  // a place wrapped over three lines alone reads once
  expect(at(['Faculty', 'of', 'Beta', HEAD])).toMatchObject({ hold: null, table: 'Faculty\nof\nBeta' })
})

test('a web page: the one table right after the words; another table between them is refused (TABLE_HEADING_NOT_ADJACENT)', () => {
  const R = rules()
  // headings (text lines) and the rows of two tables, each placed after its own header row; table 0 sits between the words and table 1 in the second case
  const headings = ['Faculty of Beta', HEAD, 'Course CRICOS Annual fee', 'x', 'y']
  const rows = ['Master of Six | 000006F | $41,000']
  const P = (tableStart) => ({ rows, headings, place: () => 3, tableOf: () => 1, tableHeads: [{ start: tableStart, end: 3, head: 2 }] })
  expect(O.fee.namedTable(R, P(1), named('Faculty of Beta', 'Annual fee'))).toMatchObject({ hold: null })
  const between = { ...P(2), tableHeads: [{ start: 1, end: 1, head: 1, skipped: true }, { start: 2, end: 3, head: 2 }] }
  expect(O.fee.namedTable(R, between, named('Faculty of Beta', 'Annual fee'))).toMatchObject({ hold: 'table_heading_not_adjacent' })
})

test('a registration that names no table reads byte for byte as before', () => {
  const rows = [HEAD, 'Course | CRICOS | Annual fee', 'Bachelor of One | 000001A | $41,000', 'Master of Two | 000002B | $43,000']
  const sc = { fee_year: 2027, fee_period: 'year' }
  const R = rules()
  const P = { rows, headings: rows, place: (l) => l, header: (l) => O.fee.headerAbove(R, rows, l) }
  expect(O.fee.readSchedule(R, rows, rows, sc, true, false)).toEqual(O.fee.readSchedule(R, rows, rows, sc, true, false, undefined))
  expect(read(R, rows, sc).bound).toEqual([['000001A', 41000], ['000002B', 43000]])
  void P
})

// the whole operation, as the dispatcher sends a registration
const KEY = 'test-only-signing-key'
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
async function run(schedule, rows = REPEATED) {
  const text = rows.join('\n')
  const rl = { field: 'fees', keys: keys() }
  const req = { op: 'fee_schedule_block', op_version: 1, job_id: 'job-s2234', item_id: 'item-s2234',
    evidence: { evidence_id: 'ev-s2234', sha256: sha(text), content_type: 'application/pdf', bytes_b64: Buffer.from(text).toString('base64') }, rules: rl,
    rule_digest: sha(O.contract.canonicalJson(rl)), input: { identity: 'reg-s2234', schedule } }
  return O.ops.runOp(req, { build: 'test-build-s2234', maxBytes: 1 << 20, maxPages: 10, pdf: async () => fakePdf(rows) })
}

test('the operation route: the named table and column read with their spans; a named table without the column, or a heading that is not text, is refused', async () => {
  const a = await run(named('School of Beta courses', 'Annual fee'))
  expect(a.ok).toBe(true)
  expect(a.result.rows.map((r) => [r.code, r.amount])).toEqual([['000002B', 32000], ['000003C', 34000]])
  const span = (id) => a.spans.find((s) => s.id === id)
  expect(span(a.result.rows[0].span).text).toBe('$32,000')
  const noCol = await run({ fee_year: 2027, fee_period: 'year', table_heading: 'School of Beta courses', amount_header: 'Annual fee' })
  expect([noCol.ok, noCol.refusal, noCol.detail]).toEqual([false, 'RULE_KEY_MISSING', 'registration amount column'])
  const notText = await run({ ...named('School of Beta courses', 'Annual fee'), table_heading: ['School of Beta courses'] })
  expect([notText.refusal, notText.detail]).toEqual(['RULE_VALUE_INVALID', 'registration table heading'])
  const missing = await run(named('School of Gamma courses', 'Annual fee'))
  expect([missing.ok, missing.refusal, missing.detail]).toEqual([false, 'NO_MATCH', 'FEE_SCHEDULE_NAMED_TABLE_UNPROVED:table_heading_not_found'])
})

test('source contract: no heading, word, code or amount in code; the named reading is stated by the registration only', () => {
  const fn = SRC.slice(SRC.indexOf('export function namedTable('), SRC.indexOf('\n}\n', SRC.indexOf('export function namedTable(')))
  expect(fn).not.toMatch(/https?:\/\/|\b(19|20)\d{2}\b|\$\s?\d|\b\d{6}[0-9A-Z]\b/)
  expect(fn.replace(/\/\/[^\n]*/g, '').match(/"[^"]*"/g).filter((x) => /[a-z]/i.test(x) && x !== '"\\n"')).toEqual(['"table_heading_too_short"', '"table_heading_not_found"', '"table_heading_not_unique"', '"no_rows"', '"table_not_placed"',
    '"table_not_placed"', '"table_heading_not_adjacent"', '"year"'])
  expect(IDX).toContain('if (sc.amount_by_header !== true) return { ok: false, out: { ok: false, refusal: "RULE_KEY_MISSING", detail: "registration amount column" } };')
  expect(IDX).toContain('tableOf = (l) => h.table[l];')
})

// stage 2: the database half (migration and rolled-back test)
const MIG = fs.readFileSync('tests/fixtures/migration-parts/reader_build_20261230b/20261217229866_cf247_s2225_fee_schedule_own_code_rows.sql', 'utf8')  // carried with s2225: the gate dry-runs each file alone
const DBT = fs.readFileSync('supabase/tests/s2234_fee_schedule_named_table.sql', 'utf8')
test('stage 2: one optional registration statement, handed on only when stated, set only through its logged route and only with the amount column named', () => {
  expect(MIG).toContain('  add column if not exists table_heading text;  -- CF-247 s2234')
  expect(MIG).toContain("'tableHeading', r.table_heading)))  -- CF-247 s2234: present only when the registration names its table")
  expect(MIG).toContain("<> '11590f529543bcdeabbbe339d183c3d6' then")
  expect(MIG).toMatch(/if v_new is not null and \(v_abh is distinct from true or v_hdr is null\) then/)
  expect(MIG).toMatch(/insert into pipeline\.admin_control_events[\s\S]*?'fee_schedule_table_heading'[\s\S]*?'reverse'/)
  expect(MIG).toContain('revoke all on function security.fee_schedule_registration_table_set_v1(text, text, text) from public, anon, authenticated;')
  expect(MIG).toMatch(/^-- Replaces: public\.svc_fee_schedule_registrations_v2\(boolean\), in place \(three optional fields added\)/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(MIG).not.toMatch(/\b(drop|delete from|truncate)\b|create\s+temp/i)
  expect(MIG).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|https?:\/\/|\b\d{6}[A-Z]\b/i)
  expect(DBT).toMatch(/raise exception 'CF-DBTEST-PASSED s2234/)
})
