// Guards: CF-247 s1802 (COORD-20261208-424; FB-8A.04; Intake Rule B "a day is never inferred from a month"): Course Comparison, the proposal editor and the proposal sheet show a month-only next intake as its month with the year of its next occurrence ("Mar 2027"), as the course rows do, and print a start day only from a published start date.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { nextIntakeShown, intakeText } from '../../portal/src/lib/courseDetailFormat.js'
import { sheetCourse } from '../../portal/src/lib/proposals.js'

const strip = f => fs.readFileSync(f, 'utf8').replace(/^\s*\/\/.*$/gm, '')

test('a month-only intake shows its month and next year, never a day', () => {
  expect(nextIntakeShown({ label: 'March', start_date: null }, '2026-12-08')).toBe('Mar 2027')
  expect(nextIntakeShown({ label: 'December', start_date: null }, '2026-12-08')).toBe('Dec 2026')
  expect(nextIntakeShown({ label: 'March', start_date: null }, '2026-12-08')).not.toMatch(/\b\d{1,2} Mar/)
})

test('a published start date or a stated year is shown as recorded', () => {
  expect(nextIntakeShown({ label: 'March 2027', start_date: '2027-03-02' }, '2026-12-08')).toBe('Mar 2027')
  expect(nextIntakeShown({ label: '', start_date: '2027-03-02' }, '2026-12-08')).toMatch(/2 Mar 2027/)
  expect(nextIntakeShown({ label: 'Semester 1', start_date: null }, '2026-12-08')).toBe('Semester 1')
  expect(nextIntakeShown(null)).toBeNull()
  expect(intakeText({ label: 'March', year: 2027 })).toBe('Mar 2027')
})

test('the proposal sheet uses the same rule and dates only a published start', () => {
  const k = sheetCourse({ course_id: 'c1', snapshot: { title: 'Bachelor of Nursing (synthetic)', next_intake: { label: 'March', start_date: null } } }, 0)
  expect(k.nextIntake).toMatch(/^Mar 20\d{2}$/)
  expect(k.startDate).toBeNull()
})

test('Compare, the proposal editor and the sheet read the one helper; "Starts" needs a published start date', () => {
  const saved = strip('portal/src/screens/Saved.jsx')
  expect(saved).toContain('{nextIntakeShown(c.next_intake) || NOT_RECORDED}')
  expect(saved).toMatch(/c\.next_intake\.start_date && c\.next_intake\.label && <small>Starts \{dateText\(c\.next_intake\.start_date, 'day'\)\}/)
  expect(strip('portal/src/screens/ProposalEditor.jsx')).toContain('{nextIntakeShown(intake) || NOT_RECORDED}')
  expect(strip('portal/src/lib/proposals.js')).toContain('[nextIntakeShown(i), i.note]')
})
