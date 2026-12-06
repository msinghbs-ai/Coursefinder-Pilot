// Guards: CF-247 s1588 (SS-Pilot consolidated handover 3 Dec 2026 21:10; Platform Admin D11 19:16 and D13 20:22): a session or month intake takes the
// page's own stated year (year_context, never the fee year) and a date only from the official calendar; a fee with no year beside it takes the page's
// year only when exactly that year is proven; the international fee block can be named by its markup (html_scope); the fee's own label decides its
// period (period_by_label); the mapping check accepts this vocabulary only with a year_context.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const M = fs.readFileSync('supabase/migrations/20261213053000_cf247_s1588_reader_d11_d13_entry_tables.sql', 'utf8')
const base = { page_view: { type: 'none' }, discovery: { method: 'map' }, identity: { rule: 'title' } }

test('D11: month intakes take the matching URL and title year and a calendar date; a 2026 page gives nothing for 2027', () => {
  const m = { ...base, year_context: [{ source: 'url', re: '/study/degrees/{year}/' }],
    patterns: { intakes: [{ kind: 'month', re: 'Start date[\\s\\S]{0,120}?(?<month>February)' }, { kind: 'month', re: 'Start date[\\s\\S]{0,140}?(?<month>July)' }] },
    calendar: { year: 2027, periods: { 'Semester 1': '2027-02-22', 'Semester 2': '2027-08-02' }, months: { February: 'Semester 1', July: 'Semester 2' }, scope: { campuses: ['Adelaide'] } } }
  const text = 'Start date Exact start date is outlined in the course timetable. February, July'
  const r = od.readIntakesV2(text, m, 2027, 'https://x.edu.au/study/degrees/2027/bachelor/int/', { title: '2027 degree entry' })
  expect(r.rows.map((x) => [x.period, x.date, x.year_basis])).toEqual([['Semester 1', '2027-02-22', 'page'], ['Semester 2', '2027-08-02', 'page']])
  expect(r.rows[0].calendar_scope).toEqual({ campuses: ['Adelaide'] })
  expect(od.readIntakesV2(text, m, 2027, 'https://x.edu.au/study/degrees/2026/bachelor/int/').status).toBe('no_intake_pattern')
})

test('D13: the page year reads; another year near the fee is held', () => {
  const m = { ...base, year_context: [{ source: 'text', re: 'International students, {year} entry' }], fee: { period: 'year', year_from_page: true },
    patterns: { fee_page_year: 'Annual tuition fee\\s*\\$\\s?([0-9][0-9,]{3,})' } }
  const ok = od.readFields('International students, 2027 entry. Annual tuition fee $41,500', m, 2027, null, '')
  expect([ok.fee_status, ok.fee?.amount, ok.fee?.year_basis]).toEqual(['read', 41500, 'page'])
  const held = od.readFields('International students, 2027 entry. Fees for 2026 starters. Annual tuition fee $39,000', m, 2027, null, '')
  expect(held.fee_status).toBe('year_conflict')
})

test('html_scope reads the international block, never the domestic one', () => {
  const raw = '<div class="course-fees domestic"><p>2027 tuition fees Yearly fee* ($AUD) $13,952</p></div><div class="course-fees international"><p>2027 tuition fees Yearly fee* ($AUD) $46,300.00</p></div>'
  const m = { ...base, page_view: { type: 'click', html_scope: '.course-fees.international' }, fee: { period: 'year' }, patterns: { fee: '{year}\\s+tuition\\s+fees\\s*Yearly\\s+fee\\*?\\s*\\(\\s*\\$\\s*AUD\\s*\\)\\s*\\$\\s?([0-9][0-9,]{3,})' } }
  const f = od.readFields(od.prepareText(raw), m, 2027, null, raw)
  expect([f.fee_status, f.fee?.amount]).toEqual(['read', 46300])
  const none = od.readFields('x', m, 2027, null, '<div class="course-fees domestic">2027 tuition fees Yearly fee* ($AUD) $13,952</div>')
  expect(none.fee_status).toBe('not_international_view')
})

test('period_by_label: the label decides; no label holds the fee', () => {
  const m = { ...base, fee: { period: 'year', period_by_label: [{ re: 'indicative annual tuition fee', period: 'year' }, { re: 'indicative total tuition fee to complete this course', period: 'total' }] },
    patterns: { fee: '{year} tuition fees\\s*A(?:UD)?\\s?\\$\\s?([0-9][0-9,]{3,})' } }
  const t = od.readFields('International 2027 tuition fees AUD$98,500 indicative total tuition fee to complete this course', m, 2027, null, '')
  expect([t.fee_status, t.fee_period, t.fee?.amount]).toEqual(['read', 'total', 98500])
  const y = od.readFields('International 2027 tuition fees AUD$53,900 indicative annual tuition fee (per calendar year)', m, 2027, null, '')
  expect(y.fee_period).toBe('year')
  expect(od.readFields('International 2027 tuition fees AUD$53,900', m, 2027, null, '').fee_status).toBe('no_period')
})

test('the mapping check takes the vocabulary only with a year_context; route and admit follow s1586', () => {
  expect(M).toContain("needs a year_context entry naming {year} (D11)")
  expect(M).toContain("fee.year_from_page needs patterns.fee_page_year and a year_context entry naming {year} (D13)")
  expect(M).toContain("fee.period_by_label: each rule has re and a fee period")
  expect(M).toContain("'c0f86cd5fccd3155fb3d0af9f913e5bc'")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')).toContain('readFeeScoped(raw, text, nx.mapping, Number(nx.fee_year))')
})

test('F5: IELTS reads in the overall-first, table-row and band-list layouts; other tests and test-centre text are not read', () => {
  const r = (t) => od.readIelts(t)
  expect(r('English language requirements IELTS Academic: overall 6.5, writing 6.0 TOEFL iBT (0-120): overall 79, writing 21')).toMatchObject({ overall: 6.5, lowest_band: null, bands: { writing: 6 } })
  expect(r('IELTS (Academic) : 6.5 Overall score, with minimum band scores: Listening 6.0, Reading 6.0, Writing 6.0 and Speaking 6.0 or Pearson Test')).toMatchObject({ overall: 6.5, lowest_band: 6 })
  expect(r('Test Overall Listening Reading Writing Speaking\nIELTS (Academic) 6.5 6.0 6.0 6.0 6.0')).toMatchObject({ overall: 6.5, lowest_band: 6 })
  expect(r('An IELTS overall band of 7.0 and no individual band below 6.5')).toMatchObject({ overall: 7, lowest_band: 6.5 })
  expect(r('IELTS test centre on campus. Book your IELTS test.')).toBeNull()
})
