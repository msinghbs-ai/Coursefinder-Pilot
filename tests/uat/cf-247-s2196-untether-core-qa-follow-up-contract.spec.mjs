// Guards: CF-247 s2196 Untether-Core (COORD-S1 releases 235 §1 and 237 §2; S3-Build QA HOLDs on #2569 and #2571, 26 Dec 2026 10:18:52): (a) a heading line is passed as a data row's own cell only where that row prints the cell, so a standalone line naming another audience between two web tables still bounds, whatever an earlier data cell says; (b) the header above a PDF or Markdown row passes every data row, an amount-only bridging row too, so the header returned is unchanged by it; (c) the rolled-back s2189 database test runs the Admit now intake writer on a dated start with a false, absent and string "true" international view (dated_audience_not_proved, no row, no receipt) and with JSON true (one row, one governed receipt); (d) the s2190 database test compares amount, currency and basis on both payloads, null-safe, and T17.16 holds one-sided mismatches as headline_fee_not_showing, not parked and not acknowledged; no university value in code; Rule 0 §2, §4, §5 and §7.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
const SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
const DBT_2189 = fs.readFileSync('supabase/tests/s2189_fee_not_fee_year_key.sql', 'utf8')
const DBT_2190 = fs.readFileSync('supabase/tests/s2190_t17_readback_headline_rule.sql', 'utf8')
const T17 = fs.readFileSync('tests/fixtures/untether-acceptance/t17.sql', 'utf8')
let O
test.beforeAll(async () => { O = await loadOps() })

// invented pages and rows: no university, address, code or amount from the catalogue; "Domestic" here is only the invented audience word the test sets
const KEYS = { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, 'fees.schedule_other_audience_patterns': ['\\bdomestic\\b'] }
const CTX = { build: 's2196', maxBytes: 1 << 20, maxPages: 10 }
const request = (html, schedule) => {
  const rules = { field: 'fees', keys: KEYS }
  return { op: 'fee_schedule_block', op_version: 1, job_id: 's2196', item_id: 's2196', evidence: { evidence_id: 's2196', sha256: sha(html), content_type: 'text/html',
    bytes_b64: Buffer.from(html).toString('base64') }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 's2196', schedule: { header: 'CRICOS', ...schedule } } }
}
const table = (head, rows) => `<table><thead><tr>${head.map((h) => `<th>${h}</th>`).join('')}</tr></thead><tbody>`
  + rows.map((r) => `<tr>${r.map((c) => `<td>${c}</td>`).join('')}</tr>`).join('') + '</tbody></table>'
const HEAD = ['Course', 'Study mode', 'CRICOS code', 'Fee']
// QA's probe: the 2027 international heading, a first table, a standalone line naming another audience, then a second table
const page = (firstMode) => '<html><body><h2>2027 International tuition fees per year</h2>'
  + table(HEAD, [['Bachelor of Alpha', firstMode, '000001A', '$41,000']])
  + '<p>Domestic</p>'
  + table(HEAD, [['Master of Beta', 'Main', '000002B', '$43,000']])
  + '</body></html>'
const run = async (html, sc = { fee_year: 2027, fee_period: 'year' }) => {
  const a = await O.ops.runOp(request(html, sc), CTX)
  expect(a.ok).toBe(true)
  return { rows: a.result.rows.map((r) => [r.code, r.amount]), excluded: a.result.excluded.map((x) => [x.code, x.reason]) }
}

test('(a): a standalone line naming another audience bounds the next table in both variants of the earlier data cell', async () => {
  // variant 1, the earlier data cell reads Main: the second table is bounded by the standalone line (as before)
  expect(await run(page('Main'))).toEqual({ rows: [['000001A', 41000]], excluded: [['000002B', 'OTHER_AUDIENCE']] })
  // variant 2, the earlier data cell reads Domestic: before s2196 the standalone line was passed as that cell, and the second table took the 2027
  // international heading; now it is read as itself. The first row names the other audience itself and is held by the row check.
  expect(await run(page('Domestic'))).toEqual({ rows: [], excluded: [['000001A', 'ROW_CONTRADICTS_HEADING'], ['000002B', 'OTHER_AUDIENCE']] })
})

test('(a): the walk names the standalone line, and a data row\'s own cell, printed in place, is still passed (release 215 §4 (v))', () => {
  const R = O.fee.compileRules(KEYS), html = page('Domestic'), sc = { fee_year: 2027, fee_period: 'year' }
  const h = O.rows.htmlRows(html, /CRICOS/i, false, { footnote: [], bare: [], barePrefix: '' })
  const headings = O.rows.htmlTextLines(html)
  const P = { rows: h.rows, headings, place: (l) => h.at[l], header: (l) => h.header[l], tableHeads: [...h.blocks, ...h.others] }
  const windows = O.fee.provenWindows(R, headings, sc, P.tableHeads)
  const near = O.fee.nearestHeading(R, P, windows, sc, 1)
  expect([near.reason, headings[near.at]]).toEqual(['OTHER_AUDIENCE', 'Domestic'])
  // a data row's title cell printing another year, where that row prints it, is still passed by a row of the next table (release 215 §4 (v))
  const same = '<html><body><h2>2027 International tuition fees per year</h2>'
    + table(HEAD, [['Bachelor of Alpha 2026 entry', 'Main', '000001A', '$41,000']]) + table(HEAD, [['Master of Beta', 'Main', '000002B', '$43,000']]) + '</body></html>'
  const h2 = O.rows.htmlRows(same, /CRICOS/i, false, { footnote: [], bare: [], barePrefix: '' }), hd2 = O.rows.htmlTextLines(same)
  const P2 = { rows: h2.rows, headings: hd2, place: (l) => h2.at[l], header: (l) => h2.header[l], tableHeads: [...h2.blocks, ...h2.others] }
  const w2 = O.fee.provenWindows(R, hd2, sc, P2.tableHeads)
  expect(O.fee.nearestHeading(R, P2, w2, sc, 1).heading?.text).toContain('2027 International tuition fees per year')
})

test('(a): a cell that cannot be matched where its row is stops the matching for that table, so its lines are read as themselves (fail closed)', () => {
  const R = O.fee.compileRules(KEYS), sc = { fee_year: 2027, fee_period: 'year' }
  // two web tables, each row printed directly under its own table's header row
  const headings = ['2027 International tuition fees per year', 'Course', 'Code', 'Fee', 'Bachelor of Alpha 2026 entry', '000001A', '$41,000',
    'Course', 'Code', 'Fee', 'Master of Beta', '000002B', '$43,000']
  const at = [4, 10]
  const bind = (rs) => O.fee.bindRows(R, O.fee.parseRows(R, rs).rows, { rows: rs, headings, place: (l) => at[l], header: () => null }, sc, null)
  // the first row prints another year itself, so the row check holds it either way; the question is only the second table's row
  // the first row's cells are printed where it is placed: its title line is passed as its own cell and the second row binds to the heading
  const inPlace = bind(['Bachelor of Alpha 2026 entry | 000001A | $41,000', 'Master of Beta | 000002B | $43,000'])
  expect(inPlace.rows.map((r) => [r.code, r.heading?.start])).toEqual([['000002B', 0]])
  expect(inPlace.excluded.map((x) => [x.code, x.reason])).toEqual([['000001A', 'ROW_CONTRADICTS_HEADING']])
  // the first row's title cell reads differently from the line printed there: nothing in that table is matched, so the line bounds the second row
  const other = bind(['Bachelor of Alpha 2026 entry (see note) | 000001A | $41,000', 'Master of Beta | 000002B | $43,000'])
  expect(other.excluded.map((x) => [x.code, x.reason])).toEqual([['000001A', 'ROW_CONTRADICTS_HEADING'], ['000002B', 'OTHER_YEAR']])
})

test('(b): an amount-only bridging row between a four-cell header and the course row leaves the header unchanged', () => {
  // a university whose amount cells print no sign (bare amounts): the bridging row has no code and no amount marker, only amount cells
  const R = O.fee.compileRules({ ...KEYS, 'fees.schedule_amount_cell_patterns': ['^(\\d{1,3}(?:,\\d{3})+)$'] })
  const sc = { fee_year: 2027, fee_period: 'year', amount_header: 'Per year' }
  const plain = ['2027 International tuition fees per year', 'Course | CRICOS | Per year | Per unit', 'Bachelor of Alpha | 000001A | 41,000 | 5,125']
  const bridged = [plain[0], plain[1], 'Includes | levy | 12,000 | 1,500', plain[2]]
  expect(O.fee.headerAbove(R, plain, 2)).toBe('Course | CRICOS | Per year | Per unit')
  // before s2196 the bridging row was read as the header and the real header stacked on it ("Per year 12,000")
  expect(O.fee.headerAbove(R, bridged, 3)).toBe(O.fee.headerAbove(R, plain, 2))
  const read = (rows) => {
    const P = { rows, headings: rows, place: (l) => l, header: (l) => O.fee.headerAbove(R, rows, l) }
    const out = O.fee.bindRows(R, O.fee.parseRows(R, rows).rows, P, sc, null)
    return { rows: out.rows.map((r) => [r.code, r.amount, r.feeAt]), excluded: out.excluded.map((x) => [x.code, x.reason]) }
  }
  expect(read(bridged)).toEqual(read(plain))
  expect(read(plain)).toEqual({ rows: [['000001A', 41000, 2]], excluded: [] })
})

test('source: generic only; the cell lines are matched in place; headerAbove passes every data row', () => {
  expect(SRC).toContain('if (isRow(R, line) || rowCellLines(R, P).has(i)) continue;')
  expect(SRC).toContain('while (i >= 0 && isRow(R, rows[i])) i--;')
  expect(SRC).not.toMatch(/rowCells\(|rowCellCache/)
  expect(SRC).not.toMatch(/\b(January|February|March|April|May|June|July|August|September|October|November|December)\b/)
  expect(SRC).not.toMatch(/\bdomestic\b/i)
  // today's reading (yearContext, tableScope, readSchedule) is untouched
  const today = SRC.slice(SRC.indexOf('export function yearContext'), SRC.indexOf('// ---- Release 60'))
  expect(today).not.toMatch(/isRow|titleLine|headerBlockEnd|rowCellLines/)
})

test('(c): the s2189 database test runs the intake writer on a rolled-back dated fixture', () => {
  for (const k of ["'iv_false'", "'iv_absent'", "'iv_string'", "'iv_true'"]) expect(DBT_2189).toContain(k)
  expect(DBT_2189).toContain("security.reader_job_admit_intakes_v1(jb, null)")
  expect(DBT_2189).toContain("security.admit_now_intakes_v1(p, array[c], gen_random_uuid(), null)")
  expect(DBT_2189).toContain("not (x->>'outcome' = 'held' and x->>'reason' = 'dated_audience_not_proved')")
  expect(DBT_2189).toMatch(/a\.action = 'admit_now_intake_insert' and a\.target = row_id::text/)
  expect(DBT_2189).toContain("raise exception 's2196-undo'")
  expect(DBT_2189).toContain("raise exception 'CF-DBTEST-PASSED s2189")
  expect(DBT_2189).not.toMatch(/create\s+(temp|temporary)\b/i)
})

test('(d): the s2190 test compares amount, currency and basis on both payloads, null-safe; T17.16 holds one-sided mismatches unparked', () => {
  expect(DBT_2190).toContain("foreach sd in array array['w', 'z'] loop")
  for (const f of ['source', 'amount', 'currency', 'basis']) expect(DBT_2190).toMatch(new RegExp(`\\(pl #>> array\\[sd, 'item', 'tuition', '${f}'\\]\\)(::numeric end\\))? is distinct from`))
  expect(DBT_2190).not.toMatch(/\{w,item,tuition,amount\}'\)::numeric <> /)
  for (const side of ["'w', 'amount'", "'z', 'currency'", "'w', 'basis'", "'z', 'amount'"]) expect(T17).toContain(side)
  expect(T17).toContain("T17.16 one-sided")
})
