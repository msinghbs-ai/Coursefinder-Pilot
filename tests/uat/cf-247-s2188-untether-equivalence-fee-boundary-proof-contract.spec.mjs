// Guards: CF-247 s2188 (COORD-S1 release 212 §3 and §4, Untether-Equivalence; S1-Acceptance gate C review 2): the fee harness hands each registration's amount header (amount_header_quote) to both readers as today's reader reads it; the fee proof lists every differing course of a schedule, not the first 50, each with the boundary line (its line in the heading stream and its text) that stopped an OTHER_YEAR, TABLE_END, OTHER_AUDIENCE or OTHER_PERIOD drop, the header row above the row with its cell count, amount cells and amount column, and for a course today kept with no exclusion the stage that dropped it, walked with the operation's own code (feeReadContext, nearestHeading) so the walk cannot drift from bindRows; the English band ladder proof quotes the cell that prints the differing number; mode fee runs the fee schedule component alone (no pin, not gate C) with drafts left out for the before rows, its report carrying counts only
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import * as LADDER from '../../cloudflare/reader-burst/test/c1/pinned-band-ladder-compare.mjs'
import * as E from '../../scripts/untether/equivalence.mjs'
import { storeRow, proofOf } from '../../scripts/untether/publish-run.mjs'

const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
let O
test.beforeAll(async () => { O = await loadOps() })

// a fixture schedule: invented codes and words, no university, address or catalogue value. Its first heading prints an issue date (another year),
// the shape release 212 case 4 describes; its second table prints two amounts per row with no registered amount header (case 15's shape).
const MD = ['# Example Institute', '', '2027 International Indicative Annual Tuition Fees November 2026', '', '| Program | Code | Annual fee |', '|---|---|---|',
  '| Bachelor of Alpha | 000001A | $41,000 |', '| Bachelor of Beta | 000002B | $42,500 |', '', 'Table 2 Postgraduate', '', '2027 International Indicative Annual Tuition Fees', '',
  '| Program | Code | Annual fee | Half-year fee |', '|---|---|---|---|', '| Master of Gamma | 000003C | $38,000 | $19,000 |', '| Master of Delta | 000004D | $36,000 |'].join('\n')
const KEYS = { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS }
const request = (schedule) => {
  const rules = { field: 'fees', keys: KEYS }
  return { op: 'fee_schedule_block', op_version: 1, job_id: 's2188', item_id: 's2188', evidence: { evidence_id: 's2188', sha256: sha(MD), content_type: 'text/markdown',
    bytes_b64: Buffer.from(MD).toString('base64') }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 's2188', schedule } }
}
const CTX = { build: 's2188', maxBytes: 1 << 20, maxPages: 10 }

test('§4 (a): the fee component hands the registration\'s amount header to the harness, as svc_fee_schedule_registrations_v1 hands it to today\'s reader', () => {
  const sql = E.feeCte({ cutoff: '2026-12-25T05:30:00Z' })
  expect(sql).toContain("'amountHeader', r.amount_header_quote")
  // the harness passes it to both readers under the names each reads
  const h = fs.readFileSync('cloudflare/reader-burst/test/c1/pinned-fee-offline.ts', 'utf8')
  expect(h).toContain('...(reg.amountHeader ? { amount_header: reg.amountHeader } : {})')
  expect(fs.readFileSync('cloudflare/reader-burst/test/c1/fee-compare.mjs', 'utf8')).toContain('...(doc.schedule.amount_header ? { amountHeader: doc.schedule.amount_header } : {})')
})

test('§3: the walk the proof uses is the operation\'s own: nearestHeading names the boundary line bindRows stopped at, and the answer is unchanged', async () => {
  const a = await O.ops.runOp(request({ fee_year: 2027, fee_period: 'year' }), CTX)
  expect(a.ok).toBe(true)
  expect(a.result.rows.map((r) => r.code)).toEqual(['000004D'])
  expect(a.result.excluded.map((x) => [x.code, x.reason])).toEqual([['000001A', 'OTHER_YEAR'], ['000002B', 'OTHER_YEAR'], ['000003C', 'AMBIGUOUS_AMOUNT']])
  const got = await O.ops.feeReadContext(request({ fee_year: 2027, fee_period: 'year' }), Buffer.from(MD), CTX)
  expect(got.ok).toBe(true)
  const { R, sc, rows, headings, place, header } = got.c, P = { rows, headings, place, header }
  const windows = O.fee.provenWindows(R, headings, sc)
  const row = a.result.excluded[0].row, near = O.fee.nearestHeading(R, P, windows, sc, row)
  expect(near).toMatchObject({ heading: null, reason: 'OTHER_YEAR' })
  expect(headings[near.at]).toBe('2027 International Indicative Annual Tuition Fees November 2026')  // the printed issue date, not a fee of another year
  // the header row above the two-amount row and its cells: what a registration amount header would have to name
  const g = a.result.excluded[2].row
  expect(header(g)).toBe('Program | Code | Annual fee | Half-year fee')
  // with the amount header registered, the operation reads the named column
  const b = await O.ops.runOp(request({ fee_year: 2027, fee_period: 'year', amount_header: 'Annual fee' }), CTX)
  expect(b.result.rows.find((r) => r.code === '000003C')?.amount).toBe(38000)
  const src = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
  expect(src).toContain('const near = nearestHeading(R, P, windows, sc, r.line), heading = near.heading;')
  const idx = fs.readFileSync('cloudflare/reader-burst/container/ops/op-index.ts', 'utf8')
  expect(idx).toContain('const got = await feeReadContext(req, bytes, ctx);')
  const h = fs.readFileSync('cloudflare/reader-burst/test/c1/pinned-fee-offline.ts', 'utf8')
  for (const s of ['await feeReadContext(req, fromB64(req.evidence.bytes_b64), ctx)', 'fee.nearestHeading(R, P, windows, sc, at)', 'proven_windows: ex.proven_windows, explain: ex.explain'])
    expect(h).toContain(s)
})

test('§3: the fee proof lists every differing course with its explanation, and the store keeps the whole course list while other lists stay bounded', () => {
  const deltas = Array.from({ length: 120 }, (_, i) => ({ code: `${String(i).padStart(6, '0')}A`, today: 30000 + i, c1: null, class: 'EXCLUDED:OTHER_YEAR' }))
  const explain = [{ code: '000000A', reason: 'OTHER_YEAR', row_line: 7, row_text: 'Bachelor | 000000A | $30,000', boundary_line: 3, boundary_text: '2027 fees November 2026',
    header_row: 'Program | Code | Fee', cell_count: 3, amount_cells: 1, fee_at: 2 }, { code: '000001A', reason: null, stage: 'NOT_A_CANDIDATE' }]
  const r = { key: 'k', evidence_id: 'e', registration: 'r', qualifying: true, class: 'CLASSIFIED', blocks: [], deltas, today: { ok: true, rows: [] },
    answer: { ok: true, rows: [], unbacked_values: [] }, proven_windows: 3, explain }
  const p = E.feeRow('p', r, { unregistered: [] }).proof
  expect(p.courses).toHaveLength(120)
  expect(p.proven_windows).toBe(3)
  expect(p.courses[0]).toEqual({ course_code: '000000A', old_amount: 30000, new_amount: null, reason: 'EXCLUDED:OTHER_YEAR', row_line: 7, row_text: 'Bachelor | 000000A | $30,000',
    boundary_line: 3, boundary_text: '2027 fees November 2026', header_row: 'Program | Code | Fee', cell_count: 3, amount_cells: 1, fee_at: 2 })
  expect(p.courses[1]).toMatchObject({ course_code: '000001A', stage: 'NOT_A_CANDIDATE' })
  expect(p.courses[2]).toEqual({ course_code: '000002A', old_amount: 30002, new_amount: null, reason: 'EXCLUDED:OTHER_YEAR' })
  const s = storeRow({ harness: 'fee_schedule_block', case_no: 0, class: 'review', proof: p })
  expect(s.detail.proof.courses).toHaveLength(120)
  expect(proofOf({ courses: Array(60).fill(1), other: Array(60).fill(1) })).toEqual({ courses: Array(60).fill(1), other: Array(50).fill(1) })
  expect(proofOf({ nested: { courses: Array(60).fill(1) } }).nested.courses).toHaveLength(50)  // only the proof's own course list is widened
})

test('§3: the English band ladder proof quotes the cell that prints the differing number', () => {
  const spans = [{ id: 't0.r1.c0', row: 1, text: 'Academic test (any form)' }, { id: 't0.r1.c1', row: 1, text: '6.5 overall' }, { id: 't0.r1.c2', row: 1, text: '6.0 each' }]
  expect(LADDER.ladderProof('english', [{ table: 0, row: 1, note: 'number_with_words_today_unread' }], { spans, unbacked_values: [] }).quote).toMatchObject({ text: '6.5 overall', row: 1 })
  // a row with no number keeps its first cell
  expect(LADDER.ladderProof('english', [{ table: 0, row: 2, note: null }], { spans: [{ id: 't0.r2.c0', row: 2, text: 'Overall' }], unbacked_values: [] }).quote.text).toBe('Overall')
})

test('§4: mode fee runs the fee component alone with drafts left out for the before rows; its report carries counts, never page text', () => {
  expect(E.draftIds('36, 37,38')).toEqual([36, 37, 38])
  expect(E.draftIds('')).toEqual([])
  expect(E.draftIds('36;x')).toBeNull()
  expect(E.harnessField(E.FEE_BEFORE)).toBe('fees')
  const row = { registration: 'reg_a', evidence_id: 'e', equal: false, backed: true, dispatched: true, class: 'CLASSIFIED',
    proof: { rows_read: { today: 4, c1: 1 }, proven_windows: 3, courses: [{ course_code: '000001A', reason: 'EXCLUDED:OTHER_YEAR', row_text: 'page words', boundary_text: 'printed heading' }] } }
  const results = { fee_schedule_block: { rows: [row] }, [E.FEE_BEFORE]: { rows: [row] } }
  const r = E.report(results, { digest: 'd'.repeat(64), set: { cohort: 'C', cutoff: 'x', digest: 'a'.repeat(64) }, overlay: { ids: [36] }, harnesses: {}, unwired: [], unreadable: 0 })
  r.without_drafts = [36]
  const md = E.feeOnlyMarkdown(r, results)
  expect(md).toContain('no pin, not a gate C run')
  expect(md).toContain('| Case | Registration (SHA-256 of the key) |')
  expect(md).toContain('| 0 | reg_a | review | 4 | 1 | 3 | EXCLUDED:OTHER_YEAR 1 |')
  expect(md).toContain(`## ${E.FEE_BEFORE}`)
  for (const t of ['page words', 'printed heading', '000001A']) { expect(md).not.toContain(t); expect(JSON.stringify(r)).not.toContain(t) }
  const wf = fs.readFileSync('.github/workflows/untether-equivalence.yml', 'utf8')
  expect(wf).toContain('elif [ "$MODE" = fee ]; then')
  expect(wf).toContain('--without-drafts "$WITHOUT_DRAFTS"')
  expect(wf).toContain("if: ${{ always() && inputs.mode != 'pin' && hashFiles('out/DIFFERENCE-REPORT.json') != '' }}")
  expect(wf).not.toMatch(/schedule:|push:|pull_request:/)  // still hand-started only
})
