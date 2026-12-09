// Guards: CF-247 s1396 (PC-20261130-GDAM-UNBLOCK, Platform Admin 30 Nov 2026 10:37): the Deakin 2027 International Course Guide is a qualified Decision 162 fee schedule for course 114205F only; the worker refuses any other code of that schedule and reads the registered code when none is named
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const w = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const m = fs.readFileSync('supabase/migrations/20261202005000_cf247_s1396_deakin_2027_fee_schedule.sql', 'utf8')

test('the Deakin schedule is registered for 114205F only, on the official host', () => {
  expect(w).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.([7-9]|[1-9][0-9])";/)  // v0.9.7 or later (s1602: v0.9.8)
  expect(fs.readFileSync('supabase/migrations/20261213039500_cf247_s1570_fee_schedule_registrations.sql', 'utf8')).toContain("('deakin_2027_course_guide', '00113B', 'https://www.deakin.edu.au/__data/assets/pdf_file/0034/274669/deakin-international-course-guide.pdf', 2027, 'annual',")  // s1570: the register is data
  expect(fs.readFileSync('supabase/migrations/20261213039500_cf247_s1570_fee_schedule_registrations.sql', 'utf8')).toContain("null, null, false, array['114205F'], false")
  expect(w).toContain('if (!(await ownSite(c, sc.provider_cricos, su)))')  // PR-B B1: the provider's own site (data), not a host list in code
  expect(fs.readFileSync('supabase/migrations/20261213039500_cf247_s1570_fee_schedule_registrations.sql', 'utf8').match(/array\['/g)).toHaveLength(1)  // s1570: the register rows
})

test('a run naming another code is refused; a run naming none reads the registered code only', () => {
  expect(w).toContain('if (sc.codes && asked && asked.some((x) => !sc.codes!.includes(x))) throw Error("codes outside the schedule\'s registered codes: "')
  expect(w).toContain('const only = sc.codes ? new Set(asked && asked.length ? asked : sc.codes) : asked ? new Set(asked) : null;')
})

test('the migration registers and qualifies one source, scoped, with the qualified file hash, and changes no lock, job or consumer object', () => {
  expect(m).toContain("'scope_codes', jsonb_build_array('114205F')")
  expect(m).toContain("'618f7767e1709941ad789edd34ba4198e9fb09a4049eeabc6d6b3b58eadd45e8'")
  expect(m).toContain("s.metadata->>'provider_cricos' = '00113B'")
  expect(m).toMatch(/-- Replaces: nothing\.\n-- Retires: nothing\./)
  expect(m).toContain("post-check: manual locks changed")
  expect(m).not.toMatch(/\b(delete from|drop table|drop function|truncate)\b/i)
})
