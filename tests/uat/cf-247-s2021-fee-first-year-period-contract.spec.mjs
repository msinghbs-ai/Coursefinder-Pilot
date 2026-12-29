// Guards: CF-247 s2021 Engine-FeeScheduleFirstYearPeriod (Platform Admin approval by name under Rule 0, PC-V743-FEE-PERIOD-01, Admin #3581): a fee list's first-year period is read only through the university's own fees.period_patterns; the table whose own header prints the declared amount header is chosen; another heading of the same form ends the table; year, audience, period conflicts and adjacent tables hold; the verified apply needs basis and period both first_year and re-reads the effective pattern; the amount is never annualised
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const MIG = fs.readFileSync('supabase/migrations/20261217181900_cf247_s2021_fee_schedule_first_year_period.sql', 'utf8')
const slice = (a, b) => S.slice(S.indexOf(a), S.indexOf(b)).replace(/export function/g, 'function')
const m = new Function(transformSync(slice('export function documentAudienceLine', '// PR-B B1 (CF-247, COORD-20261209-020): the English language tables')
  + slice('const CODE_CELL', '// s1602 (Platform Admin 4 Dec 10:51, item 3)'), { loader: 'ts' }).code
  + '\nreturn { retainedScheduleYearContext, scheduleTableScope, periodPatternMap, schedulePeriodRx }')()

const doc = [/admission guide\W+for international students/i]
const pats = m.periodPatternMap(['first_year=indicative[[:space:]]+year[[:space:]]+1[[:space:]]+tuition', 'semester=per[[:space:]]+semester', 'bad', '=x'])
const A = '012345A', B = '067890B'
const h1 = 'Course name CRICOS 2027 indicative Year 1 tuition fee (SAUD)/1.0 EFTSL*'
const h2 = 'Course name CRICOS 2027 indicative Year 1 tuition fee ($AUD)/1.0 EFTSL#'
const rows = ['2027 Admission Guide FOR INTERNATIONAL STUDENTS', 'Table heading notes', h1, 'B Design ' + A + ' 3 Feb/Aug 55,100', 'Faculty notes', h2, 'B Computing ' + B + ' 5 Feb/Aug 63,600']
const sc = (codes, hdr) => ({ fee_year: 2027, fee_period: 'first_year', codes, amountHeader: hdr })

test('s2021: first_year is read only through configuration', () => {
  expect(Object.keys(pats)).toEqual(['first_year', 'semester'])
  expect(m.retainedScheduleYearContext(rows, sc([A]), doc, [], {})).toBeNull()
  expect(m.retainedScheduleYearContext(rows, sc([A]), doc, [], pats)).toContain(h1)
  expect(m.retainedScheduleYearContext(rows.map((r) => r.replace('2027 indicative', '2026 indicative')), sc([A]), doc, [], pats)).toBeNull()  // other year
  expect(m.retainedScheduleYearContext(rows.slice(1), sc([A]), doc, [], pats)).toBeNull()  // no audience
})

test('s2021: the declared amount header chooses its own table; the next same-form heading ends a table', () => {
  const yA = m.retainedScheduleYearContext(rows, sc([A], '2027 indicative Year 1 tuition fee (SAUD)/1.0 EFTSL'), doc, [], pats, '2027 indicative Year 1 tuition fee (SAUD)/1.0 EFTSL')
  const yB = m.retainedScheduleYearContext(rows, sc([B], '2027 indicative Year 1 tuition fee ($AUD)/1.0 EFTSL'), doc, [], pats, '2027 indicative Year 1 tuition fee ($AUD)/1.0 EFTSL')
  expect(yA).toContain(h1); expect(yB).toContain(h2)
  const rx = m.schedulePeriodRx('first_year', pats)
  const sA = m.scheduleTableScope(rows, yA, sc([A, B]), [], rx)
  expect(sA.hold).toBeNull(); expect(sA.excluded).toEqual([B])  // the adjacent table's code is not read under this heading
  const sB = m.scheduleTableScope(rows, yB, sc([B]), [], rx)
  expect(sB.hold).toBeNull(); expect(sB.excluded).toEqual([])
  const conflicting = rows.map((r) => r === h1 ? h1 + ' annual' : r)
  const yC = m.retainedScheduleYearContext(conflicting, sc([A]), doc, [], pats)
  expect(m.scheduleTableScope(conflicting, yC, sc([A]), [], rx).hold).toBe('period')  // a conflicting period in the heading holds
})

test('s2021: the database side pairs basis and period, re-reads the pattern and never annualises', () => {
  expect(MIG).toContain("printed_period is null or printed_period = 'first_year'")
  expect(MIG).toContain("'FIRST_YEAR_PERIOD_UNPROVED'")
  expect(MIG).toContain("(r.basis = ''first_year'' and security.fee_schedule_period_v1(r) = ''first_year'')")
  expect(MIG).toContain('first-year fee as printed (never annualised; CF-247 s2021)')
  expect(MIG).toContain('security.fee_basis_family_v1(security.fee_schedule_period_v1(parent)) is distinct from')
  expect(MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')).not.toMatch(/drop |delete from|cron\.schedule|https?:\/\/|00026A|Sydney/i)
  expect(S).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(2[7-9]|3[0-9]|4[0-9])";/)
})
