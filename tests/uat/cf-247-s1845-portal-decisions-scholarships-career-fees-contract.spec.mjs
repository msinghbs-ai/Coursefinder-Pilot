// Guards: CF-247 s1845 (COORD-20261208-464; Platform Admin decisions 8 Dec 2026 14:30: D-FB-SCHOL, D-FB-CAREER, D-FB-1, D-FB-TZ; Wave 3 item 5 FB-10E.C12-01; FBC-20261208-045 and -046): Course details lists "Scholarships at this university" from its own server read, career outcomes are labelled "University-wide" with cohort, source and years, a proposal's tuition names the fee year, the default time zone reads as the branch default, and fees keep their cents, a programme matches with joining words between its words, and counsellor notes are read again when the courses on screen change.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { money } from '../../portal/src/lib/format.js'
import { careerNote } from '../../portal/src/lib/courseDetailFormat.js'
import { scholarshipsNote, scholarshipStatus } from '../../portal/src/lib/courseScholarshipsFormat.js'
import { sheetCourse } from '../../portal/src/lib/proposals.js'

const MIG = 'supabase/migrations/20261213292000_cf247_s1845_portal_course_scholarships_career_label.sql'
const strip = f => fs.readFileSync(f, 'utf8').replace(/^\s*\/\/.*$/gm, '')

test('FB-10E.C12-01: an amount with cents keeps them; a whole amount shows none', () => {
  expect(money(34432.5, 'AUD')).toBe('A$34,432.50')
  expect(money('34432.50', 'aud')).toBe('A$34,432.50')
  expect(money(34433, 'AUD')).toBe('A$34,433')
  expect(money(57640.0, 'AUD')).toBe('A$57,640')
  expect(money(34432.5, null)).toBe('34,432.50')
  expect(money(null, 'AUD')).toBeNull()
})

test('D-FB-CAREER: "University-wide" with the cohort, the survey and the years; never presented as the course', () => {
  const row = { survey: 'Graduate Outcomes Survey', years: '2022-2024', cohort: 'ALL' }
  expect(careerNote([row], 'Monash University')).toBe('University-wide (all graduates) · Graduate Outcomes Survey, 2022-2024. These results describe Monash University, not this course.')
  expect(careerNote([{ ...row, cohort: 'UG' }], 'X')).toContain('University-wide (all undergraduate graduates)')
  expect(careerNote([{ ...row, cohort: 'PGC' }], 'X')).toContain('(all postgraduate coursework graduates)')
  expect(careerNote([], 'X')).toBe('')
  expect(strip('portal/src/components/CourseDetails.jsx')).toContain('note={careerNote(outcomes, body.provider?.name)}')
})

test('D-FB-SCHOL: the note counts what fits against all the university publishes; statuses read as on the Scholarships screen', () => {
  expect(scholarshipsNote({ provider_name: 'Victoria University', provider_total: 11, total: 3, shown: 3 }))
    .toBe("3 of 11 published scholarships at Victoria University fit this course's level and intake.")
  expect(scholarshipsNote({ provider_name: 'Sydney', provider_total: 73, total: 30, shown: 20 })).toContain('the first 20 are listed')
  expect(scholarshipsNote({ provider_name: 'Sydney', provider_total: 73, total: 1, shown: 1 })).toContain('1 of 73 published scholarships at Sydney fits')
  expect(scholarshipsNote({ provider_name: 'X', provider_total: 0, total: 0, shown: 0 })).toBe('No published scholarships at X are held yet.')
  expect(scholarshipStatus('open_now')).toEqual(['green', 'Open now'])
  expect(scholarshipStatus('dates_not_published')).toEqual(['grey', 'Dates not published'])
  const cd = strip('portal/src/components/CourseDetails.jsx')
  expect(cd).toContain('<Section title="Scholarships at this university"')
  expect(cd).toContain('useCourseScholarships(courseId, market)')
  expect(strip('portal/src/lib/courseScholarships.js')).toContain("rpc('portal_course_scholarships_v2', { p_course_id: courseId, p_country: country || null })") // Portal-StudentCountryScholarships: v1 with the student's country
})

test('D-FB-1: a proposal tuition line names the fee year beside the amount', () => {
  const k = sheetCourse({ course_id: 'c1', snapshot: { title: 'Master of Accounting (synthetic)', fee: { per_year: 57640, currency: 'AUD', year: 2027 } } }, 0)
  expect(k.tuition).toBe('A$57,640 a year, 2027 fee')
  expect(sheetCourse({ course_id: 'c2', snapshot: { fee: { per_year: 34432.5, currency: 'AUD' } } }, 1).tuition).toBe('A$34,432.50 a year')
})

test('D-FB-TZ: the default zone reads as the branch default; the person can still change it', () => {
  const d = strip('portal/src/screens/Dashboard.jsx')
  expect(d).toContain("timezoneSource === 'default' ? ' (branch default)' : ''")
  expect(d).toContain("rpc('portal_timezones_v1')")
})

test('the migration: a new read beside the others, a G2 setting, a guarded career edit, no consumer object', () => {
  const m = fs.readFileSync(MIG, 'utf8')
  expect(m).toMatch(/^-- Replaces: /m); expect(m).toMatch(/^-- Retires: nothing/m)
  expect(m).toMatch(/'portal', 'course_scholarships_max', 'Course details: scholarships listed',[\s\S]*?'number', to_jsonb\(20\), 5, 100, 'scholarships',[\s\S]*?'public\.portal_course_scholarships_v1'/)
  expect(m).toContain("security.portal_setting_v1('course_scholarships_max')")
  expect(m).toContain('create or replace function public.portal_course_scholarships_v1(p_course_id uuid)')
  expect(m).toContain('revoke all on function public.portal_course_scholarships_v1(uuid) from public, anon;')
  expect(m).toContain("m.mapping_state = 'mapped'")
  expect(m).toContain("if md5(v_src) <> 'd32a9484be026516b978e291601aba73' then")
  expect(m).toMatch(/limit 1\)\),\s+\/\* s1845 \(D-FB-CAREER\)/)  // a block comment: a line comment would swallow the closing brackets that follow
  expect(m).not.toMatch(/website_v[23]_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(m).not.toMatch(/\b(drop|delete from|truncate)\b/i)
})

test('FBC-046: a programme meets a title with joining words between its words, where it is recognised and where each course is checked', () => {
  const m = fs.readFileSync(MIG, 'utf8')
  expect(m).toContain('create or replace function portal.prog_words_v1(p text)')
  expect(m).toMatch(/'\\m\(in\|of\|and\|the\|for\|with\)\\M'/)
  expect(m).toContain("<> '28ed6e404349a1b1bdd211f6d8c91e55' then")
  expect(m).toContain("<> '2a9799d347a2007c5a004040d0f959c5' then")
  expect(m).toContain("like '%' || portal.prog_words_v1(v_prog) || '%',")
  expect(m).toContain("like '%' || portal.prog_words_v1(v_w) || '%') then")
})

test('FBC-045: counsellor notes are read again when the courses on screen change; held notes stay until the reply', () => {
  const n = strip('portal/src/lib/courseNotes.js')
  expect(n).not.toContain('!kept.has(id)')
  expect(n).toContain('const need = list')
  expect(n).not.toMatch(/kept\.delete\(/)
})
