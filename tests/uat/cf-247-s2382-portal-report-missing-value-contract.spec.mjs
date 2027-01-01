// Guards: Portal-ReportMissingValue (Platform Admin named approval, 1 Jan 2027 09:26; COORD-S1 release 670 item 3): a missing or wrong value is reported from the Portal's course details to the one Reported issues list, marked as from the Portal, with no student details, and the reporter sees what became of it
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { shownValue, personalDetail, reportArgs, reportState, reportFields, SHOWN_MAX, PROBLEMS } from '../../portal/src/lib/reportFormat.js'
import { toApiError } from '../../portal/src/lib/apiErrors.js'

const read = f => fs.readFileSync(f, 'utf8')
const BODY = { primary_fee: { per_year: 30000, currency: 'AUD', year: 2027 }, fees: [], english_requirements: [{ test_name: 'IELTS', overall_score: 6.5 }], entry_requirements: [], entry_matrix: [],
  intakes: [{ label: 'July', year: 2027, start_date: '2027-07-19' }], campuses: [{ name: 'Main', city: 'Sydney' }], duration_value: 3, duration_unit: 'years', official_url: 'https://example.test/c', description: 'x'.repeat(900) }

test('the value on the screen is sent as it is shown; nothing is made up for a field with no value or an unknown category', () => {
  expect(shownValue('tuition_fee', BODY)).toContain('30,000')
  expect(shownValue('english', BODY)).toBe('IELTS 6.5 overall')
  expect(shownValue('intake', BODY)).toBe('Jul 2027, starts 2027-07-19')
  expect(shownValue('campus', BODY)).toBe('Main, Sydney')
  expect(shownValue('course_link', BODY)).toBe('https://example.test/c')
  expect(shownValue('description', BODY)).toHaveLength(SHOWN_MAX)
  expect(shownValue('academic_entry', BODY)).toBe('')
  expect(shownValue('academic_entry', { entry_requirements: [{ description: 'Year 12' }], entry_matrix: [{ country_name: 'Nepal', qualification: 'NEB', min_grade: '2.4' }] })).toBe('Year 12; Nepal NEB 2.4')
  for (const k of ['scholarship', 'other', 'constructor', 'toString']) expect(shownValue(k, BODY)).toBe('')
  for (const k of ['tuition_fee', 'english', 'academic_entry', 'intake', 'campus', 'duration', 'course_link', 'description']) expect(shownValue(k, {})).toBe('')
})

test('a note with contact details is stopped; amounts, dates and course codes are not', () => {
  expect(personalDetail('write to ana.k@example.com please')).toBe('an email address')
  expect(personalDetail('call +61 412 345 678')).toBe('a phone number')
  expect(personalDetail('call 0412 345 678')).toBe('a phone number')
  for (const ok of ['The fee is A$38,500 for 2027', 'Course 0100158 starts 2027-02-15', 'IELTS 6.5 (no band below 6.0)', 'Code 117557B, page 12, 20 000 to 25 000']) expect(personalDetail(ok), ok).toBe('')
})

test('the report carries the course, field, problem, note and what was shown, marked as from the Portal, and nothing about a student', () => {
  const a = reportArgs({ courseId: 'c1', category: 'intake', problem: 'missing', note: ' July is on the page ', shown: '', key: 'k1' })
  expect(a).toEqual({ course_id: 'c1', issue_categories: ['intake'], notes: `${PROBLEMS[0].label}. July is on the page`, displayed_value: undefined,
    displayed_snapshot: { screen: 'portal_course_details', problem: 'missing' }, origin: 'portal', idempotency_key: 'k1' })
  const form = read('portal/src/components/ReportValue.jsx')
  expect(form).not.toMatch(/\bmarket\b|student_country|proposal/i)
})

test('every state of a report has plain words, and the writer’s refusals are shown in its own words', () => {
  expect(reportState({ status: 'open', stage: 'received' }).label).toBe('Received')
  expect(reportState({ status: 'open', stage: 'awaiting_input' }).label).toBe('Question for you')
  expect(reportState({ status: 'fixed', stage: 'fixed' }).label).toBe('Fixed')
  expect(reportState({ status: 'not_changed', stage: 'received' }).label).toBe('Closed, not changed')
  expect(reportState({ status: 'open', stage: 'new_stage' }).label).toBe('With the data team')
  expect(reportFields({ issue_categories: ['intake', 'old_kind'] }, [{ key: 'intake', label: 'Intake or start date' }])).toBe('Intake or start date, old kind')
  expect(toApiError({ code: '42501', message: 'REPORT_OFF: reporting is switched off for you; ask a Curator to switch it on' })).toMatchObject({ kind: 'access', message: 'Reporting is switched off for you; ask a Curator to switch it on.' })
  expect(toApiError({ code: 'P0001', message: 'LIMIT: you have sent the most reports allowed in 24 hours; try again later' })).toMatchObject({ kind: 'limit' })
  expect(toApiError({ code: '42501', message: 'permission denied' }).message).toContain('Your role does not include this')
})

test('one list, one writer: the Portal calls only the report functions that exist, asks for its own reports only, and lists no category in code', () => {
  const files = ['portal/src/components/ReportValue.jsx', 'portal/src/lib/reports.js', 'portal/src/screens/Reports.jsx'].map(read).join('\n')
  expect([...new Set([...files.matchAll(/rpc\('([a-z0-9_]+)'/g)].map(m => m[1]))].sort()).toEqual(['counsellor_feedback_list_v1', 'counsellor_feedback_submit_v1', 'report_detail_v1'])
  expect(files).toContain("scope: 'mine'")
  expect(files).toContain('mine.categories.map')
  expect(read('portal/src/components/CourseDetails.jsx')).toContain('<ReportValue courseId={courseId || body.course_id} body={body} />')
  expect(read('portal/src/screens/Shell.jsx')).toMatch(/to: '\/reports', label: 'My reports', counsellor: true/)
})
