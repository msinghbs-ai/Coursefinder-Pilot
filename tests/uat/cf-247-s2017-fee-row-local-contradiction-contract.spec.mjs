// Guards: CF-247 s2017 (Engine-FeeScheduleHeadingRules and Engine-FeeScheduleScopedQualification scope; PC-ACCEPT-1016): in a listed-code schedule's proven table, a data row that itself names another audience or another year holds its codes (ROW_AUDIENCE_OR_YEAR_CONTRADICTS_TABLE) while ordinary rows are kept; the declared amount header is proved in that table's own header lines only
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const slice = (a, b) => S.slice(S.indexOf(a), S.indexOf(b)).replace(/export function/g, 'function')
const m = new Function(transformSync(slice('export function documentAudienceLine', '// PR-B B1 (CF-247, COORD-20261209-020): the English language tables')
  + slice('const CODE_CELL', '// s1602 (Platform Admin 4 Dec 10:51, item 3)'), { loader: 'ts' }).code + '\nreturn { retainedScheduleYearContext, scheduleTableScope }')()
const other = [/\bdomestic\b/i]
const A = '012345A', B = '067890B'
const sc = { codes: [A, B], fee_year: 2027, fee_period: 'semester' }
const own = 'International 2027 tuition fees per semester'
const scope = (rows) => m.scheduleTableScope(rows, m.retainedScheduleYearContext(rows, sc, [], other), sc, other)

test('s2017: a row naming another audience or year is held; ordinary rows stay', () => {
  const r1 = scope([own, 'Course | Code | Fee', 'Master of Arts (Domestic) | ' + A + ' | $13,000', 'Master of Science | ' + B + ' | $14,000'])
  expect(r1.hold).toBeNull()
  expect(r1.contradicted).toEqual([A])
  expect(r1.excluded).toEqual([A])
  const r2 = scope([own, 'Course | Code | Fee', 'Master of Arts 2026 entry | ' + A + ' | $13,000', 'Master of Science | ' + B + ' | $14,000'])
  expect(r2.contradicted).toEqual([A])
  const r3 = scope([own, 'Course | Code | Fee', 'Master of Arts | ' + A + ' | $13,000', 'Master of Science 2 years | ' + B + ' | $14,000'])
  expect(r3.contradicted).toEqual([])
  expect(r3.excluded).toEqual([])
  expect(r3.header).toEqual([own, 'Course | Code | Fee'])
})

test('s2017: the amount header is proved in the proven table only, and the held reason is named', () => {
  expect(S).toContain('scheduleHeaderPrinted(scopeHeader ?? [...headingRows, ...pageRows], sc.amountHeader)')
  expect(S).toContain('reason: "ROW_AUDIENCE_OR_YEAR_CONTRADICTS_TABLE"')
  expect(S).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(2[5-9]|3[0-9]|4[0-9])";/)
})
