// Guards: CF-247 s1855 (COORD-20261208-476; D-FB-TZ, FB-8A.01; Platform Admin 8 Dec 2026 14:30: the default time zone is the branch time zone, a personal override kept): the picker names the branch default from the setting portal.default_timezone, read through the Portal's own reads; no zone name is written in the Portal. And FBC-20261208-052 item 3: English and fee rows show a plain source with the day checked, never the internal note.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { zoneCity } from '../../portal/src/lib/time.js'
import { englishLine, sourceText } from '../../portal/src/lib/courseDetailFormat.js'

const MIG = 'supabase/migrations/20261213293000_cf247_s1855_portal_branch_default_timezone_name.sql'
const strip = f => fs.readFileSync(f, 'utf8').replace(/^\s*\/\/.*$/gm, '')

test('the picker says "Use the branch default (<city>)" with the city of the setting\'s zone', () => {
  expect(zoneCity('Australia/Melbourne')).toBe('Melbourne')
  expect(zoneCity('America/Port_of_Spain')).toBe('Port of Spain')
  expect(zoneCity(null)).toBe('')
  const d = strip('portal/src/screens/Dashboard.jsx')
  expect(d).toContain("`Use the branch default${defaultTimezone ? ` (${zoneCity(defaultTimezone)})` : ''}`")
  expect(d).toContain("timezoneSource === 'default' ? ' (branch default)' : ''")
  expect(strip('portal/src/lib/portal.jsx')).toContain('defaultTimezone: state.context?.display?.default_timezone || null')
})

test('the default comes from the setting through portal_display_v1 and portal_context_v1, md5-guarded', () => {
  const m = fs.readFileSync(MIG, 'utf8')
  expect(m).toMatch(/^-- Replaces: /m); expect(m).toMatch(/^-- Retires: nothing/m)
  expect(m).toContain("'07c93ee58375de136b969701b047194d'")
  expect(m).toContain("'579a7da7bd61d974ef75331af784afeb'")
  expect(m).toContain("'default_timezone', case when security.portal_timezone_ok_v1(v_def) then v_def end,")
  expect(m).toContain("'default_timezone', v_d->>'default_timezone',")
  expect(m).not.toMatch(/Australia\//)
  expect(m).not.toMatch(/\b(drop|delete from|truncate)\b/i)
})

test('FBC-052: English and fee rows show a plain source, never the internal note', () => {
  expect(sourceText('University course page', '2026-12-08T03:00:00Z')).toMatch(/^University course page, checked \d{1,2} Dec 2026$/)
  expect(sourceText('', '2026-12-08')).toBe('')
  expect(englishLine({ test_name: 'IELTS Academic', overall_score: 7, notes: 'Course page (CRICOS code on page), coverage sweep | superseded in place by D74', source: 'University course page' }).source).toBe('University course page')
  expect(JSON.stringify(englishLine({ test_name: 'IELTS', notes: 'Layer 3 qwen/qwen3-30b' }))).not.toContain('qwen')
  const cd = strip('portal/src/components/CourseDetails.jsx')
  expect(cd).not.toMatch(/\{[ef]\.notes\b/)
  const m = fs.readFileSync(MIG, 'utf8')
  expect(m).toContain("'cacac6fac137d83d505e9094fa421f5e'"); expect(m).toContain("'9c09ad28ff7eea089cf50a2759786844'")
  expect(m).toContain("then 'University-wide English policy (no course-specific scores published)'")
  expect(m).toContain("then 'CRICOS register (total course amount)'")
  expect(m).toContain("a note still reaches the Portal")
})
