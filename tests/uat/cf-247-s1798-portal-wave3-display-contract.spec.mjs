// Guards: CF-247 s1798 (Portal feedback Wave 3, COORD-20261207-378; feedback work plan section 5): Portal display fixes. Item 6: the Scholarships "Eligible intake" filter offers no past-year intake and lists the rest in date order, with this year read in Melbourne time and no year written in code
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { currentIntakeOptions, labelYears, melbourneYear } from '../../portal/src/lib/intakeOptions.js'

const opt = (label, count = 1) => ({ label, count })

test('item 6: past-year intakes are not offered; the rest are in date order', () => {
  const got = currentIntakeOptions([opt('2013 Semester 1'), opt('July 2027'), opt('2018'), opt('February 2027'), opt('Rolling'), opt('2026 Trimester 3'), opt('March 2028')], 2027)
  expect(got.map(o => o.label)).toEqual(['February 2027', 'July 2027', 'March 2028', 'Rolling'])
  // a label spanning years stays while its last year is not past
  expect(currentIntakeOptions([opt('2026/2027 intake')], 2027).map(o => o.label)).toEqual(['2026/2027 intake'])
  expect(currentIntakeOptions(null, 2027)).toEqual([])
  expect(labelYears('Semester 2, 2027')).toEqual([2027])
})

test('item 6: the year is Melbourne time, never written in the code', () => {
  // 31 Dec 2026 14:00 UTC is already 1 Jan 2027 in Melbourne
  expect(melbourneYear(new Date('2026-12-31T14:00:00Z'))).toBe(2027)
  expect(melbourneYear(new Date('2026-12-31T12:00:00Z'))).toBe(2026)
  const src = fs.readFileSync('portal/src/lib/intakeOptions.js', 'utf8').replace(/^\s*\/\/.*$/gm, '')
  expect(src).not.toMatch(/\b20[2-9][0-9]\b/)
  expect(fs.readFileSync('portal/src/screens/Scholarships.jsx', 'utf8')).toContain('const intakes = currentIntakeOptions(f.intakes)')
})
