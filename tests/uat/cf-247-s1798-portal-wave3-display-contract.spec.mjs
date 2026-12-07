// Guards: CF-247 s1798 (Portal feedback Wave 3, COORD-20261207-378; feedback work plan section 5): Portal display fixes. Item 6: the Scholarships "Eligible intake" filter offers no past-year intake and lists the rest in date order (the display zone's year, none in code); item 9: one month format ("Sep 2027"); item 4 (FB-8B.PF-01): the intake the search asked for is marked on the course card; item 7 (FB-11E.C02-02): a search stopped by the statement time limit is tried once more and then shown in plain words
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { currentIntakeOptions, labelYears, displayYear } from '../../portal/src/lib/intakeOptions.js'
import { setDisplayZone } from '../../portal/src/lib/time.js'
import { shortMonths } from '../../portal/src/lib/format.js'
import { orderIntakes, intakeHit } from '../../portal/src/lib/courseDetailFormat.js'
import { toApiError } from '../../portal/src/lib/apiErrors.js'

const opt = (label, count = 1) => ({ label, count })

test('item 6: past-year intakes are not offered; the rest are in date order', () => {
  const got = currentIntakeOptions([opt('2013 Semester 1'), opt('July 2027'), opt('2018'), opt('February 2027'), opt('Rolling'), opt('2026 Trimester 3'), opt('March 2028')], 2027)
  expect(got.map(o => o.label)).toEqual(['February 2027', 'July 2027', 'March 2028', 'Rolling'])
  // a label spanning years stays while its last year is not past
  expect(currentIntakeOptions([opt('2026/2027 intake')], 2027).map(o => o.label)).toEqual(['2026/2027 intake'])
  expect(currentIntakeOptions(null, 2027)).toEqual([])
  expect(labelYears('Semester 2, 2027')).toEqual([2027])
})

test('item 6: the year is the display time zone\'s (as the intake order), never written in the code', () => {
  setDisplayZone('Australia/Melbourne')  // a person in Melbourne (the zone comes from portal_context_v1 at run time)
  // 31 Dec 2026 14:00 UTC is already 1 Jan 2027 in Melbourne
  expect(displayYear(new Date('2026-12-31T14:00:00Z'))).toBe(2027)
  expect(displayYear(new Date('2026-12-31T12:00:00Z'))).toBe(2026)
  const src = fs.readFileSync('portal/src/lib/intakeOptions.js', 'utf8').replace(/^\s*\/\/.*$/gm, '')
  expect(src).not.toMatch(/\b20[2-9][0-9]\b/)
  expect(fs.readFileSync('portal/src/screens/Scholarships.jsx', 'utf8')).toContain('const intakes = currentIntakeOptions(f.intakes || [])')
})

test('item 9: a month written in full before a year reads as the Portal writes its dates', () => {
  expect(shortMonths('September 2027')).toBe('Sep 2027')
  expect(shortMonths('Intake: February, 2028')).toBe('Intake: Feb, 2028')
  expect(shortMonths('March')).toBe('March')  // no year after it: as written
  expect(shortMonths('Semester 1 2027')).toBe('Semester 1 2027')
  expect(shortMonths(null)).toBe('')
  expect(fs.readFileSync('portal/src/lib/courseDetailFormat.js', 'utf8')).toContain('shortMonths(')
  // s1802: Compare, the proposal editor and the sheet reach the one month format through nextIntakeShown (courseDetailFormat.js)
  for (const f of ['portal/src/screens/Saved.jsx', 'portal/src/screens/ProposalEditor.jsx', 'portal/src/lib/proposals.js']) {
    expect(fs.readFileSync(f, 'utf8'), f).toContain('nextIntakeShown(')
  }
})

test('item 4: the searched intake is marked; a month-only label counts by its next occurrence', () => {
  const today = '2026-12-07'
  const want = { month: 2, year: 2027 }
  const got = orderIntakes([{ label: 'July', year: null }, { label: 'Semester 1', year: 2027, start_date: '2027-02-15' }, { label: 'November 2027' }], today, want)
  expect(got.map(i => [i.shown, i.hit])).toEqual([['Semester 1 2027', true], ['Jul 2027', false], ['Nov 2027', false]])
  expect(orderIntakes([{ label: 'February' }], today, { month: 2, year: null }).map(i => i.hit)).toEqual([true])
  expect(orderIntakes([{ label: 'February' }], today, null).map(i => i.hit)).toEqual([false])
  expect(intakeHit('2028-02-00', want)).toBe(false)
  const src = fs.readFileSync('portal/src/screens/Courses.jsx', 'utf8')
  expect(src).toContain('<mark className="intake-hit" title="The intake you searched for">')
  expect(src).toContain("x?.key === 'intake_month'")
  expect(src).toContain('if (firstHit && !cardItems.some(i => i.hit)) cardItems = [...items.slice(0, CARD_INTAKES - 1), firstHit]')
  expect(src).toContain("{f.intakeLine && !f.hit && <Pill tone=\"blue\">{f.intakeCount > 1 ? 'Intakes' : 'Intake'}: {f.intakeLine}</Pill>}")
})

test('item 7: a statement time-out is its own kind, tried once more, then said plainly', () => {
  const e = toApiError({ code: '57014', message: 'canceling statement due to statement timeout' })
  expect(e.kind).toBe('timeout')
  expect(e.message).toBe('This search took too long to answer. Please try again, or narrow it with a level, a place or a university.')
  expect(toApiError({ message: 'canceling statement due to statement timeout' }).kind).toBe('timeout')
  expect(toApiError({ code: 'XX000', message: 'boom' }).kind).toBe('failed')
  const api = fs.readFileSync('portal/src/lib/api.js', 'utf8')
  expect(api).toContain("if (e.kind !== 'timeout' || signal?.aborted) throw e")
  expect(api.match(/return once\(\)/g)).toHaveLength(1)  // one more try, never a loop
})
