// Guards: CF-247 s2189 parts (ii) to (v) (COORD-S1 release 215 §4, Untether-Core): a table's own title above its header block is no end of that table, and with no proven block the walk still stops there; a column header printed one cell per line, or over several rows, is read as one block for the heading proof and for the amount column; a year inside a data row bounds only that row; the Admit now intake writer holds a dated start whose read does not prove the international view; no university value in code; Rule 0 §2, §4, §5 and §7.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const MIG = fs.readFileSync('supabase/migrations/20261217227000_cf247_s2189_fee_not_fee_year_key.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2189_fee_not_fee_year_key.sql', 'utf8')
const SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
let O
test.beforeAll(async () => { O = await loadOps() })

// invented schedules (no university, address or catalogue value); rows are a PDF row stream (rows are also the heading lines)
const rules = (extra = {}) => O.fee.compileRules({ ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...extra })
const read = (R, rows, sc) => {
  const P = { rows, headings: rows, place: (l) => l, header: (l) => O.fee.headerAbove(R, rows, l) }
  const kept = O.fee.parseRows(R, rows).rows
  const out = O.fee.bindRows(R, kept, P, sc, null)
  return { bound: out.rows.map((r) => [r.code, r.amount, r.heading?.start]), excluded: out.excluded.map((x) => [x.code, x.reason]) }
}

test('(ii) and (iii): a title with its header printed one cell per line proves its table; an unproven later table stops at its own title', () => {
  const R = rules()
  const rows = ['Example Institute fee tables', 'Table 3: 2027 International graduate course tuition fees', 'Faculty of Example', 'Course name', 'CRICOS code',
    '2027 International', 'course fee', '($AUD', 'per EFTSL)', 'Bachelor of Alpha | 000001A | $41,000', 'Master of Beta | 000002B | $42,500',
    'Table 4: research degrees', 'Course | CRICOS | Fee', 'Master of Gamma | 000003C | $38,000']
  const sc = { fee_year: 2027, fee_period: 'year' }
  // no heading of three lines or fewer proves table 3 (its period is printed five lines under its year); the block from the title does
  const windows = O.fee.provenWindows(R, rows, sc)
  expect(windows.map((w) => [w.start, w.end])).toEqual([[1, 9]])
  expect(O.fee.headerBlockEnd(R, rows, 1)).toBe(9)
  expect(O.fee.headerBlockEnd(R, rows, 11)).toBe(13)
  const r = read(R, rows, sc)
  expect(r.bound).toEqual([['000001A', 41000, 1], ['000002B', 42500, 1]])
  // table 4's own block proves nothing: its title is no table end for its row, but the walk never reaches table 3's heading
  expect(r.excluded).toEqual([['000003C', 'NO_PROVEN_HEADING']])
})

test('(iii): a column header wrapped over two rows names the amount column the registration asks for; one header row reads as before', () => {
  const R = rules()
  const sc = { fee_year: 2027, fee_period: 'semester', amount_header: 'AUD per semester, 4 subjects' }
  const two = ['2027 International tuition fees per semester', 'Course | CRICOS | AUD per | Fee for', 'Name | Code | semester, 4 subjects | one subject',
    'Bachelor of Alpha | 000001A | $41,000 | $5,125']
  expect(O.fee.headerAbove(R, two, 3)).toBe('Course Name | CRICOS Code | AUD per semester, 4 subjects | Fee for one subject')
  expect(read(R, two, sc).bound).toEqual([['000001A', 41000, 0]])
  // one header row: exactly today's header (the nearest non-data row)
  const one = ['2027 International tuition fees per semester', 'Course | CRICOS | AUD per semester, 4 subjects | Fee for one subject', 'Bachelor of Alpha | 000001A | $41,000 | $5,125']
  expect(O.fee.headerAbove(R, one, 2)).toBe(one[1])
  // rows of another cell count are not joined: the column stays unnamed and the row is held
  const uneven = ['2027 International tuition fees per semester', 'Course and code | AUD per', 'Name | Code | semester, 4 subjects | one subject',
    'Bachelor of Alpha | 000001A | $41,000 | $5,125']
  expect(O.fee.headerAbove(R, uneven, 3)).toBe(uneven[2])
  expect(read(R, uneven, sc).excluded).toEqual([['000001A', 'AMBIGUOUS_AMOUNT']])
})

test('(v): a year inside a data row bounds only that row, never the rows below it', () => {
  // a university whose amount cells print no dollar sign: its amount marker does not catch them, its amount cells do
  const R = rules({ 'fees.schedule_amount_cell_patterns': ['^(\\d{1,3}(?:,\\d{3})+)$'], 'fees.schedule_amount_marker_patterns': ['\\$\\s?\\d'] })
  const rows = ['2027 International tuition fees per year', 'Course | CRICOS | Annual fee', 'Bachelor of Alpha | 000001A | 41,000', 'Bridging study from 2028 | 42,000',
    'Master of Beta | 000002B | 43,000', 'Master of Delta, 2028 intake | 000004D | 44,000']
  const r = read(R, rows, { fee_year: 2027, fee_period: 'year' })
  expect(r.bound).toEqual([['000001A', 41000, 0], ['000002B', 43000, 0]])
  // the row that prints another year itself is still held by the row check
  expect(r.excluded).toEqual([['000004D', 'ROW_CONTRADICTS_HEADING']])
})

test('(v): in an HTML capture a data row\'s title cell, alone on its heading line, bounds only its own row', () => {
  const R = rules()
  // the heading lines print each cell on its own line; each row is placed after its own table's header row, as htmlRows places it (s2191). s2196
  // (release 235 §1 (a)): a cell line counts as the row's only where the row prints it, so the placement is the real one
  const headings = ['2027 International tuition fees per year', 'Course', 'Code', 'Fee', 'Bachelor of Alpha (commencing prior 2026)', '000001A', '$41,000',
    'Course', 'Code', 'Fee', 'Master of Beta', '000002B', '$43,000', 'Strategic plan 2025-2028', 'Course', 'Code', 'Fee', 'Master of Gamma', '000003C', '$45,000']
  const rows = ['Bachelor of Alpha (commencing prior 2026) | 000001A | $41,000', 'Master of Beta | 000002B | $43,000', 'Master of Gamma | 000003C | $45,000']
  const at = [4, 10, 17]
  const P = { rows, headings, place: (l) => at[l], header: () => null }
  const out = O.fee.bindRows(R, O.fee.parseRows(R, rows).rows, P, { fee_year: 2027, fee_period: 'year' }, null)
  // the second table is no longer stopped by the first table's title cell; a line that is no row's cell still bounds (third table)
  expect(out.rows.map((r) => [r.code, r.heading?.start])).toEqual([['000002B', 0]])
  expect(out.excluded.map((x) => [x.code, x.reason])).toEqual([['000001A', 'ROW_CONTRADICTS_HEADING'], ['000003C', 'OTHER_YEAR']])
})

test('source: generic only, read where release 215 §4 names it; today\'s reading is unchanged', () => {
  expect(SRC).toContain('const isRow = (R: FeeRules, line: string) => dataLine(R, line) || amountLine(R, line);')
  expect(SRC).toContain('const titleLine = (R: FeeRules, line: string) => !isRow(R, line) && R.tableEnd.some((p) => p.test(line));')
  expect(SRC).toContain('if (b === "TABLE_END" && headerBlockEnd(R, P.headings, i) > 0) return { heading: null, reason: "NO_PROVEN_HEADING", at: i };')
  // readSchedule, yearContext and tableScope still read data lines as today (the rolled-back comparison stays exact)
  const today = SRC.slice(SRC.indexOf('export function yearContext'), SRC.indexOf('// ---- Release 60'))
  expect(today).not.toMatch(/isRow|titleLine|headerBlockEnd/)
  expect(SRC).not.toMatch(/\b(January|February|March|April|May|June|July|August|September|October|November|December)\b/)
})

test('(iv): the Admit now intake writer holds a dated start whose read does not prove the international view', () => {
  expect(MIG).toMatch(/elsif r\.d is not null and r\.iv is distinct from 'true'::jsonb then\s+v_res := jsonb_build_object\('outcome', 'held', 'reason', 'dated_audience_not_proved'\);/)
  // the live definition it replaces is checked first, and the post-check reads the new branch back
  expect(MIG).toMatch(/md5\(pg_get_functiondef\('security\.reader_job_admit_intakes_v1\(uuid,jsonb\)'::regprocedure\)\) <> '[0-9a-f]{32}'/)
  expect(MIG).toContain("'dated_audience_not_proved'")
  expect(MIG).toMatch(/^-- Replaces: .*security\.reader_job_admit_intakes_v1/m)
  expect(DBT).toContain('dated_audience_not_proved')
})
