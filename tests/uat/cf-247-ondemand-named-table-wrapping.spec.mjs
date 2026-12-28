// Guards: CF-247 s2234 FeeSchedule-NamedTableAndColumn, release 400 §2. A registered table heading must occur once across all one-to-three-line layouts.
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const registration = {
  fee_year: 2027, fee_period: 'year', codes: ['000001A'],
  table_heading: 'Faculty of Beta', amount_header: 'Annual fee', amount_by_header: true,
}
const layouts = [['Faculty of Beta'], ['Faculty of', 'Beta'], ['Faculty', 'of', 'Beta']]
const columns = ['2027 International tuition fees per year', 'Course | CRICOS | Annual fee']
let fee, rules
test.beforeAll(async () => {
  fee = (await loadOps()).fee
  rules = fee.compileRules({ ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS })
})

function locate(first, second) {
  // The registered code occurs once. Duplicate-code checks cannot account for the refusal.
  const rows = [...first, ...columns, 'Bachelor of One | 000001A | $30,000',
    ...second, ...columns, 'Bachelor of Two | 000002B | $32,000']
  const table = fee.namedTable(rules, { rows, headings: rows, place: line => line }, registration)
  return { rows, table }
}

test('a unique wrapped heading counts once even with neighbouring heading lines', () => {
  for (const first of layouts) {
    const { table } = locate(first, ['Faculty of Alpha'])
    expect(table.hold).toBeNull()
    expect([...table.lines]).toEqual([first.length + columns.length])
    expect(table.excluded).toEqual([])
  }
})

test('the same heading wrapped differently above a second table refuses the whole list in either order', () => {
  for (const first of layouts) for (const second of layouts) {
    if (first.length === second.length) continue
    const { rows, table } = locate(first, second)
    const result = fee.readSchedule(rules, rows, rows, registration, true, false, table)
    expect.soft(result, first.length + ' lines then ' + second.length + ' lines').toMatchObject({
      ok: false, reason: 'FEE_SCHEDULE_NAMED_TABLE_UNPROVED', detail: 'table_heading_not_unique',
    })
    expect.soft(result.rows ?? []).toEqual([])
  }
})
