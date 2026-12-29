// Guards: CF-247 s2225 FeeSchedule-OwnCodeRows (COORD-S1 release 287 §1, §2 and §4, name approved by COORD-S1): a fee list whose registration states own-code rows reads a row by the university's own course code (fees.schedule_own_code_cell_patterns), never by a registry code fall back; a registration that names its amount column by the printed heading takes the amount under that heading on every row, and a row whose heading or cell does not read is refused by name; one amount is never worked out from another; a list with registry codes and no statement reads byte for byte as before; no university value in code; Rule 0 §2, §4, §5 and §7.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS, fakePdf } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
const IDX = fs.readFileSync('cloudflare/reader-burst/container/ops/op-index.ts', 'utf8')
let O
test.beforeAll(async () => { O = await loadOps() })

// invented schedules and codes (no university, address or catalogue value); rows are a PDF row stream (rows are also the heading lines)
const OWN = ['^Q[A-Z][0-9]{2}$']  // an invented own-code scheme for the test only
const keysWith = (extra = {}) => ({ ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...extra })
const rules = (extra = {}) => O.fee.compileRules(keysWith(extra))
const read = (R, rows, sc) => {
  const P = { rows, headings: rows, place: (l) => l, header: (l) => O.fee.headerAbove(R, rows, l) }
  const r = O.fee.readSchedule(R, rows, rows, sc, true, false)
  if (!r.ok) return { refused: r.reason }
  const out = O.fee.bindRows(R, r.rows, P, sc, null)
  return { bound: out.rows.map((x) => [x.code, x.amount, x.feeAt]), excluded: out.excluded.map((x) => [x.code, x.reason]) }
}
const HEAD = '2027 International tuition fees per year'
const OWN_ROWS = [HEAD, 'Course | Code | 1st term fee | 1st year fee', 'Bachelor of Alpha | QA01 | $15,000 | $31,000', 'Diploma of Beta | QB02 | $21,210 | $41,820',
  'Master of Gamma | QC03 | $16,000 | -', 'Graduate Certificate of Delta | QD04 | $19,000 | ~']

test('the key is declared beside the other fee keys, optional, registered by this change; no value is held in code', () => {
  expect(SRC).toMatch(/\{ key: "fees\.schedule_own_code_cell_patterns", kind: "regex_list", required: false \},\s+\/\/ registered by s2225/)
  expect(O.fee.KEYS.filter((k) => k.key === 'fees.schedule_own_code_cell_patterns')).toEqual([{ key: 'fees.schedule_own_code_cell_patterns', kind: 'regex_list', required: false }])
  // the registry code and the own code are never mixed: a registration states one, the other is refused by name
  expect(IDX).toMatch(/rowCode !== "registry" && rowCode !== "own_code"/)
  expect(IDX).toMatch(/refusal: "RULE_KEY_MISSING", key: "fees\.schedule_own_code_cell_patterns"/)
})

test('§1: with no own-code value there is no own-code reading; with one, the own code takes the registry code\'s place', () => {
  expect(O.fee.ownCodeRules(rules())).toBeNull()
  const R = O.fee.ownCodeRules(rules({ 'fees.schedule_own_code_cell_patterns': OWN }))
  expect(R).not.toBeNull()
  // today's reading of the same list finds no row (no registry code is printed)
  expect(O.fee.parseRows(rules({ 'fees.schedule_own_code_cell_patterns': OWN }), OWN_ROWS).rows).toEqual([])
  // own-code rows: each row is found by its own code (the first amount is what parseRows notes; binding decides the amount)
  expect(O.fee.parseRows(R, OWN_ROWS).rows.map((r) => [r.code, r.amount, r.amountCells])).toEqual([['QA01', 15000, 2], ['QB02', 21210, 2], ['QC03', 16000, 1], ['QD04', 19000, 1]])
})

test('§2 and §4 case 1: own code with two amount columns: the amount under the named heading is read, never the first and never worked out', () => {
  const R = O.fee.ownCodeRules(rules({ 'fees.schedule_own_code_cell_patterns': OWN }))
  const sc = { fee_year: 2027, fee_period: 'year', row_code: 'own_code', amount_header: '1st year fee', amount_by_header: true }
  const r = read(R, OWN_ROWS, sc)
  // the first-year amount is not twice the term amount (41,820 is not 2 × 21,210): it is read as printed
  expect(r.bound).toEqual([['QA01', 31000, 3], ['QB02', 41820, 3]])
  // §4 case 2: a dash or a tilde in the named column refuses the row by name; the term amount beside it is never taken
  expect(r.excluded).toEqual([['QC03', 'AMOUNT_UNDER_HEADING_NOT_READ'], ['QD04', 'AMOUNT_UNDER_HEADING_NOT_READ']])
  // without the statement the same list reads as today: two amounts and a header naming another column is held, one amount is the first
  const today = read(R, OWN_ROWS, { fee_year: 2027, fee_period: 'year', amount_header: '1st year fee' })
  expect(today.excluded.slice(0, 2)).toEqual([['QA01', 'AMBIGUOUS_AMOUNT'], ['QB02', 'AMBIGUOUS_AMOUNT']])
})

test('§2: a heading that is not printed, or printed in two cells, refuses every row by name', () => {
  const R = O.fee.ownCodeRules(rules({ 'fees.schedule_own_code_cell_patterns': OWN }))
  const sc = (h) => ({ fee_year: 2027, fee_period: 'year', row_code: 'own_code', amount_header: h, amount_by_header: true })
  expect(read(R, OWN_ROWS.slice(0, 3), sc('Annual tuition')).excluded).toEqual([['QA01', 'AMOUNT_HEADING_NOT_FOUND']])
  const twice = [HEAD, 'Course | Code | 1st year fee (term) | 1st year fee', OWN_ROWS[2]]
  expect(read(R, twice, sc('1st year fee')).excluded).toEqual([['QA01', 'AMOUNT_HEADING_NOT_UNIQUE']])
  // a header of another width than the row names no column
  const narrow = [HEAD, 'Course | 1st term fee | 1st year fee', OWN_ROWS[2]]
  expect(read(R, narrow, sc('1st year fee')).excluded).toEqual([['QA01', 'AMOUNT_HEADING_NOT_FOUND']])
})

test('§4 last case: a list with registry codes and no statement reads byte for byte as before, with or without an own-code value set', () => {
  const rows = [HEAD, 'Course | CRICOS | Annual fee', 'Bachelor of Alpha | 000001A | $41,000', 'Master of Beta | 000002B | $43,000']
  const sc = { fee_year: 2027, fee_period: 'year' }
  const before = read(rules(), rows, sc)
  expect(before.bound).toEqual([['000001A', 41000, 2], ['000002B', 43000, 2]])
  expect(read(rules({ 'fees.schedule_own_code_cell_patterns': OWN }), rows, sc)).toEqual(before)
})

// the whole operation: the registration's statements arrive through the request, as the dispatcher sends them
const KEY = 'test-only-signing-key'
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
async function run(schedule, extra = {}, rows = OWN_ROWS) {
  const text = rows.join('\n')
  const rules = { field: 'fees', keys: keysWith(extra) }
  const req = { op: 'fee_schedule_block', op_version: 1, job_id: 'job-s2225', item_id: 'item-s2225',
    evidence: { evidence_id: 'ev-s2225', sha256: sha(text), content_type: 'application/pdf', bytes_b64: Buffer.from(text).toString('base64') }, rules,
    rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 'reg-s2225', schedule } }
  return O.ops.runOp(req, { build: 'test-build-s2225', maxBytes: 1 << 20, maxPages: 10, pdf: async () => fakePdf(rows) })
}

test('the operation route: own-code rows with the amount under the heading, each with its own code and amount spans', async () => {
  const schedule = { fee_year: 2027, fee_period: 'year', row_code: 'own_code', amount_header: '1st year fee', amount_by_header: true }
  const a = await run(schedule, { 'fees.schedule_own_code_cell_patterns': OWN })
  expect(a.ok).toBe(true)
  expect(a.result.rows.map((r) => [r.code, r.amount, r.year, r.period])).toEqual([['QA01', 31000, 2027, 'year'], ['QB02', 41820, 2027, 'year']])
  const span = (id) => a.spans.find((s) => s.id === id)
  expect([span(a.result.rows[0].code_span).text, span(a.result.rows[0].span).text, span(a.result.rows[0].span).col]).toEqual(['QA01', '$31,000', 3])
  // no own-code value: refused by the key's name, never read by the registry code
  const missing = await run(schedule)
  expect([missing.ok, missing.refusal, missing.key]).toEqual([false, 'RULE_KEY_MISSING', 'fees.schedule_own_code_cell_patterns'])
  // a row code the contract does not know, or the heading reading with no heading named, is refused
  expect((await run({ ...schedule, row_code: 'title' }, { 'fees.schedule_own_code_cell_patterns': OWN })).refusal).toBe('RULE_VALUE_INVALID')
  const noHeader = await run({ fee_year: 2027, fee_period: 'year', row_code: 'own_code', amount_by_header: true }, { 'fees.schedule_own_code_cell_patterns': OWN })
  expect([noHeader.refusal, noHeader.detail]).toEqual(['RULE_KEY_MISSING', 'registration amount header'])
})

// stage 2a: the database half (migration and rolled-back test)
const MIG = fs.readFileSync('tests/fixtures/migration-parts/reader_build_20261230b/20261217229866_cf247_s2225_fee_schedule_own_code_rows.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2225_fee_schedule_own_code_rows.sql', 'utf8')
test('stage 2a: the key and the two registration statements are registered with defaults that change nothing, and set only through the logged route', () => {
  expect(MIG).toMatch(/insert into pipeline\.reader_rule_keys[\s\S]*?'fees', 'schedule_own_code_cell_patterns'[\s\S]*?'regex_list', null, 0,[\s\S]*?on conflict do nothing;/)
  expect(MIG).toMatch(/add column if not exists row_code text not null default 'registry'/)
  expect(MIG).toMatch(/add column if not exists amount_by_header boolean not null default false/)
  expect(MIG).toMatch(/check \(row_code in \('registry', 'own_code', 'registry_below'\)\)/)
  // the registrations read hands each statement on only when it is stated: every other answer is as before
  expect(MIG).toContain("'rowCode', case when r.row_code <> 'registry' then r.row_code end, 'amountByHeader', case when r.amount_by_header then true end")
  expect(MIG).toMatch(/md5\(pg_get_functiondef\('public\.svc_fee_schedule_registrations_v2\(boolean\)'::regprocedure\)\) <> 'a534252fd6f9ff0d450f62d58a60d161'/)
  expect(MIG).toMatch(/insert into pipeline\.admin_control_events[\s\S]*?'fee_schedule_row_reading'[\s\S]*?'reverse'/)
  expect(MIG).toMatch(/revoke all on function security\.fee_schedule_registration_row_reading_set_v1\(text, text, boolean, text\) from public, anon, authenticated;/)
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  // no drop, no delete, no catalogue value
  expect(MIG).not.toMatch(/\b(drop|delete from|truncate)\b/i)
  expect(DBT).toMatch(/raise exception 'CF-DBTEST-PASSED s2225/)
})
