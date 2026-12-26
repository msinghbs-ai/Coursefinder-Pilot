// Guards: v7.4.3 release 261 §1 FeeSchedule-RepeatedHeading. A stored fee table can continue under its exact heading only with no intervening boundary. Count every listed code across the joined pages.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

// Use the retained reader itself, including the two checks made before register_source.
const source = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
function section(start, end) {
  const i = source.indexOf(start), j = source.indexOf(end, i)
  if (i < 0 || j <= i) throw new Error('Cannot locate fee reader section ' + start)
  return source.slice(i, j).replace(/export function/g, 'function')
}
const reader = new Function(transformSync(
  section('export function documentAudienceLine', '// PR-B B1 (CF-247, COORD-20261209-020): the English language tables') +
  section('const CODE_CELL', 'const j = (b: unknown'), { loader: 'ts' }
).code + '\nreturn { retainedScheduleYearContext, schedulePeriodRx, scheduleTableScope, tableBlockProvenance, parseRows, scheduleRules }')()

const heading = 'International 2027 tuition fees per semester'
const a = 'Example One | 012345A | $13,000'
const b = 'Example Two | 067890B | $14,000'
const list = { codes: ['012345A', '067890B'], fee_year: 2027, fee_period: 'semester' }
const other = [/\bdomestic\b/i]
const rules = { cells: [/^\$\d{1,3}(,\d{3})+$/], range: [1000, 100000], exclude: [] }

function read(lines) {
  const context = reader.retainedScheduleYearContext(lines, list, [], other)
  const scope = reader.scheduleTableScope(lines, context, list, other, reader.schedulePeriodRx(list.fee_period))
  const rows = reader.scheduleRules(reader.parseRows(scope.rows, rules), list).rows
    .filter(r => list.codes.includes(r.course_cricos) && !scope.excluded.includes(r.course_cricos))
  const proof = reader.tableBlockProvenance(lines, context, rows.map(r => r.raw), list.fee_year, other)
  return { scope, proof, rows: rows.map(r => [r.course_cricos, r.amount]) }
}

test('a single heading, and the heading repeated on page two, preserve both fees and the verbatim table proof', () => {
  for (const lines of [[heading, a, b], [heading, a, heading, b]]) {
    const { scope, proof, rows } = read(lines)
    expect(scope.hold).toBeNull()
    expect(rows).toEqual([['012345A', 13000], ['067890B', 14000]])
    expect(proof).toMatchObject({ ok: true, table: heading })
  }
})

test('keep the unique sibling but hold the code repeated at the same or a different price', () => {
  for (const repeat of [a, a.replace('13,000', '15,000')]) {
    const { scope, proof, rows } = read([heading, a, heading, repeat, b])
    expect(scope.hold).toBeNull()
    expect(scope.excluded).toContain('012345A')
    expect(rows).toEqual([['067890B', 14000]])
    expect(proof).toMatchObject({ ok: true, table: heading })
  }
})

test('a repeated heading cannot bridge another audience, year, period or table', () => {
  for (const boundary of ['Domestic students', '2028 tuition fees', 'Fees per year', 'Table 2']) {
    const lines = [heading, a, boundary, heading, b]
    const { scope } = read(lines)
    expect(scope.hold, boundary).toBeTruthy()
    const proof = reader.tableBlockProvenance(lines, heading, [a, b], list.fee_year, other)
    expect(proof.ok, boundary).toBe(false)
    expect(proof.reason, boundary).toBeTruthy()
  }
})
