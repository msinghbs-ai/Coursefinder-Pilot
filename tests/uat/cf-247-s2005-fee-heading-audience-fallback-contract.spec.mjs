// Guards: CF-247 s2005 Engine-FeeScheduleHeadingRules regression fix (package approved by name, Platform Admin 17 Dec 2026 23:13): a schedule heading that states the audience itself is always preferred, exactly as before s2000; the document's own audience line (fees.schedule_document_audience_patterns) proves the audience only when no such heading qualifies, and then the year context carries that line, so the database's independent check (international, fee word, year) sees it; the year, fee word and period still come from the table's own heading
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const ETL = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const fn = ETL.slice(ETL.indexOf('export function documentAudienceLine'), ETL.indexOf('// PR-B B1 (CF-247, COORD-20261209-020): the English language tables'))

test('s2005: own-audience heading first; the document line only as fallback, carried in the context', () => {
  expect(fn).toContain('const own = heading(true);\n  if (own) return own;')
  expect(fn).toContain('const audienceLine = documentAudienceLine(rows, documentAudience);')
  expect(fn).toContain('return `${audienceLine}\\n${table}`;')
  expect(fn).toContain('(!needAudience || /\\binternational\\b/i.test(candidate)) && /\\b(tuition|fees?)\\b/i.test(candidate) && period.test(candidate)')
  expect(fn).toContain('yearsShown.includes(year) && yearsShown.every((shown) => shown === year)')
  expect(ETL).toContain('retainedScheduleYearContext(headingRows, sc, readRules.docAudience || [], readRules.otherAudience || [])')
  expect(ETL).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.2[0-2]";/)
  expect(ETL).not.toMatch(/international enrolments/i)
})

test('s2005: the behaviour on a document whose last table states its audience only in the title', async () => {
  const src = fn.replace(/export function/g, 'function')
    .replace(/\((rows): string\[\], (patterns): RegExp\[\]\): (string \| null|boolean)/g, '($1, $2)')
    .replace(/\(rows: string\[\], schedule: Pick<Schedule, "fee_year" \| "fee_period">, documentAudience: RegExp\[\] = \[\],\s*otherAudience: RegExp\[\] = \[\]\): string \| null/, '(rows, schedule, documentAudience = [], otherAudience = [])')
    .replace('(needAudience: boolean): string | null =>', '(needAudience) =>').replace('const yearsShown: readonly string[]', 'const yearsShown')
  const lead = 'const CODE_CELL = /^\\d{6}[0-9A-Z]$/;\n'
  const mod = await import('data:text/javascript,' + encodeURIComponent(lead + src + '\nexport { retainedScheduleYearContext }'))
  const rows = ['Tuition fee tables - International enrolments', 'Table 2: 2027 international tuition fees per EFTSL (annual)', '012345A | Course | $50,000',
    'Table 6: 2027 Study Abroad Tuition Fees', 'Fees are charged per semester', '012346B | Study Abroad | $13,000']
  const aud = [/tuition fee tables\W+international enrolments/i]
  const annual = mod.retainedScheduleYearContext(rows, { fee_year: 2027, fee_period: 'year' }, aud)
  expect(annual).toBe(mod.retainedScheduleYearContext(rows, { fee_year: 2027, fee_period: 'year' }))
  expect(annual).toMatch(/international/i)
  const sem = mod.retainedScheduleYearContext(rows, { fee_year: 2027, fee_period: 'semester' }, aud)
  expect(sem.split('\n')[0]).toBe('Tuition fee tables - International enrolments')
  expect(sem).toMatch(/2027/); expect(sem).toMatch(/per semester/)
  expect(mod.retainedScheduleYearContext(rows, { fee_year: 2027, fee_period: 'semester' })).toBeNull()
  expect(mod.retainedScheduleYearContext(rows, { fee_year: 2028, fee_period: 'semester' }, aud)).toBeNull()
})
