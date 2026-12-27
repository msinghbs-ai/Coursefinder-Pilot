// Guards: CF-247 s2013 (Engine-FeeScheduleMultiCodeCell and Engine-FeeScheduleScopedQualification scope; PC-V743-AU53-18 fee-table-scope.mjs, PC-V743-AU53-ACCEPT-0919): a listed-code schedule reads only the table block of the heading that proved its year; another table, audience, year or period never lends its heading; a code printed more than once (same cell, same row or another row) is held; heading windows never span data; an audience line below data is never the document opening
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const slice = (a, b) => S.slice(S.indexOf(a), S.indexOf(b)).replace(/export function/g, 'function')
const m = new Function(transformSync(slice('export function documentAudienceLine', '// PR-B B1 (CF-247, COORD-20261209-020): the English language tables')
  + slice('const CODE_CELL', '// s1602 (Platform Admin 4 Dec 10:51, item 3)') + slice('// s1602 (Platform Admin 4 Dec 10:51, item 3)', 'const j = (b: unknown'), { loader: 'ts' }).code
  + '\nreturn { retainedScheduleYearContext, scheduleTableScope, parseRows, scheduleRules }')()
const rules = { cells: [/^\$\d{1,3}(,\d{3})+$/], range: [1000, 100000], exclude: [], docAudience: [/^International tuition tables\b/i], otherAudience: [/\bdomestic\b/i] }
const A = '012345A', B = '067890B', C = '054321C'
const row = (c) => 'Graduate | All disciplines | ' + c + ' | $13,000 | $9,750'
const own = 'International 2027 tuition fees per semester', sibling = 'Domestic 2027 tuition fees per semester'
const sc = { codes: [A, B], fee_year: 2027, fee_period: 'semester' }
const read = (rows) => {
  const yc = m.retainedScheduleYearContext(rows, sc, rules.docAudience, rules.otherAudience)
  if (!yc) return []
  const scope = m.scheduleTableScope(rows, yc, sc, rules.otherAudience)
  if (scope.hold) return []
  return m.scheduleRules(m.parseRows(scope.rows, rules), sc).rows.filter((r) => sc.codes.includes(r.course_cricos) && !scope.excluded.includes(r.course_cricos)).map((r) => r.course_cricos)  // the caller reads listed codes only
}

test('s2013: the proven block only; no borrowed heading', () => {
  expect(read([own, row(A + ', ' + B)])).toEqual([A, B])
  expect(read([own, row(C), 'Table 6', sibling, row(A + ', ' + B)])).toEqual([])
  expect(read([own, row(C), 'Table 6', 'International 2027 tuition fees per year', row(A + ', ' + B)])).toEqual([])
  expect(read([sibling, row(A), 'Table 6', own, row(A + ', ' + B)])).toEqual([A, B])
  expect(read(['2027 tuition fees per semester', row(A + ', ' + B), 'International tuition tables'])).toEqual([])
})

test('s2013: literal occurrences decide; the unique sibling is kept', () => {
  expect(read([own, row(A + ', ' + A)])).toEqual([])
  expect(read([own, row(A + ', ' + B + ', ' + A)])).toEqual([B])
  expect(read([own, row(A + ', ' + B), row(A)])).toEqual([B])
  expect(read([own, row(A + ', ' + B + ' (conditional)')])).toEqual([])
  expect(S).toContain('reason: "FEE_SCHEDULE_TABLE_SCOPE_UNPROVED"')
  expect(S).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(2[4-9]|3[0-9]|4[0-9])";/)
})
