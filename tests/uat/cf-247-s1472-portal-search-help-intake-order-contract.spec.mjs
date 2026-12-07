// Guards: CF-247 s1472 (PC-20261130-PORTAL-PHASE2A-AUTHORISED; S1-Portal-UX-Search design §16 and fixtures v3 units U-8A04 and U-8A04b, FB-8A.04; S1-Portal-Admin-Config §25.3 item 2 (decision P1, S6c screen part) and §24.10): Course details lists intakes in date order, a month-only intake at its next occurrence and never with an inferred day; every course search box carries the fixed "describe the course, not the student" line; an invalid Portal default time zone is labelled "UTC (Portal default not set)"
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SRC = 'portal/src'
const read = (p) => fs.readFileSync(p, 'utf8')
const F = () => import('../../portal/src/lib/courseDetailFormat.js')

test('U-8A04: dated intakes in ascending date order, shown as recorded', async () => {
  const { orderIntakes } = await F()
  const r = orderIntakes([{ label: 'Nov 2027', start_date: '2027-11-01' }, { label: 'Mar 2027', start_date: '2027-03-01' }, { label: 'Jul 2027', start_date: '2027-07-05' }], '2026-11-30')
  expect(r.map((i) => i.shown)).toEqual(['Mar 2027', 'Jul 2027', 'Nov 2027'])
})

test('U-8A04b: month-only intakes (the reported Charles Sturt 074611E drawer) sort at their next occurrence and show the year, never a day', async () => {
  const { orderIntakes } = await F()
  const r = orderIntakes([{ label: 'July' }, { label: 'March' }, { label: 'November' }], '2026-11-30')
  expect(r.map((i) => i.shown)).toEqual(['Nov 2026', 'Mar 2027', 'Jul 2027'])
  expect(r.every((i) => !i.start_date)).toBe(true)  // no start date is made up; the screen still says "start date not recorded"
  // on 1 Dec November is past, so it moves to next year
  expect(orderIntakes([{ label: 'July' }, { label: 'November' }], '2026-12-01').map((i) => i.shown)).toEqual(['Jul 2027', 'Nov 2027'])
})

test('mixed records: a month with a year, a dated intake in the same month, and a label with no month keep a stable, honest order', async () => {
  const { orderIntakes } = await F()
  const r = orderIntakes([
    { label: 'Semester 1' },
    { label: 'February', year: 2028 },
    { label: 'Mar 2027', start_date: '2027-03-02' },
    { label: 'March 2027' },
    { label: 'Trimester 2' },
  ], '2026-11-30')
  // s1798 (Wave 3 item 9): one month format, so "March 2027" and "February" with year 2028 read "Mar 2027" and "Feb 2028"
  expect(r.map((i) => i.shown)).toEqual(['Mar 2027', 'Mar 2027', 'Feb 2028', 'Semester 1', 'Trimester 2'])
  expect(orderIntakes([], '2026-11-30')).toEqual([])
  expect(orderIntakes(null, '2026-11-30')).toEqual([])
})

test('Course details and the course card read the ordered list', () => {
  const details = read(`${SRC}/components/CourseDetails.jsx`)
  expect(details).toContain('intakes = orderIntakes(body.intakes || [])')
  expect(details).toContain('<li key={n}><strong>{i.shown}</strong>')
  // s1480 (Mockup v2 G11): the card lists every intake from the same ordered list; the earliest is still its first entry
  expect(read(`${SRC}/screens/Courses.jsx`)).toContain('const shown = orderIntakes(intakes)')
  expect(read(`${SRC}/screens/Courses.jsx`)).toContain("const intake = shown[0] || ''")
})

test('S6c screen part: the fixed helper line sits under both course search boxes (Dashboard and Courses)', async () => {
  const { SEARCH_HELP } = await import('../../portal/src/copy.js')
  expect(SEARCH_HELP).toBe("Describe the course, not the student. Don't type names or contact details.")
  for (const f of ['screens/Dashboard.jsx', 'screens/Courses.jsx']) {
    const s = read(`${SRC}/${f}`)
    const form = s.indexOf('<form className="searchbar"')
    expect(form).toBeGreaterThan(-1)
    const help = s.indexOf('<p className="muted small search-help">{SEARCH_HELP}</p>', form)
    expect(help).toBeGreaterThan(form)
    expect(help - s.indexOf('</form>', form)).toBeLessThan(20)  // directly after the form
  }
})

test('§24.10: an invalid portal.default_timezone (context source default_invalid) is labelled, not shown as a plain UTC choice', () => {
  expect(read(`${SRC}/screens/Dashboard.jsx`)).toContain("timezoneSource === 'default_invalid' ? 'UTC (Portal default not set)'")
})
