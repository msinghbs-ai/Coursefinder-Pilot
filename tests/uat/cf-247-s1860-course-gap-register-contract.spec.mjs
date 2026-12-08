// Guards: CF-247 s1860 (COORD-20261208-486 items 1 and 3, Platform Admin 8 Dec 2026 19:06; COORD-20261208-487): the engine's daily gap register gives every course and field with no value (fee, intake, English, entry, duration; scholarship per university) one reason from the fixed list, in a fixed order, and the action it calls for; a gap with no reason is counted as unexplained on Platform health; filled gaps are closed, never deleted.
// CF-247 s1860. supabase/migrations/20261213293400_cf247_s1860_course_gap_register.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213293400_cf247_s1860_course_gap_register.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: lines, comment on table, catalogued job, nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toMatch(/comment on table pipeline\.course_field_gaps is/)
  expect(body).toMatch(/insert into pipeline\.rollup_targets[\s\S]*'course-gap-register'/)
  expect(body).toMatch(/insert into pipeline\.automation_catalogue[\s\S]*'course-gap-register'/)
  expect(body).not.toMatch(/^\s*(drop|truncate)\s+(table|function|schema)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("security.pipeline_num_v1('gaps.refusal_lookback_days'")
})

test('the reasons are a fixed list, taken in order, each with its action', () => {
  const reasons = ['layer4_waiting', 'no_official_link', 'not_captured', 'no_calendar', 'no_country_source', 'not_published', 'reader_refused']
  expect(body).toContain(`check (reason in (${reasons.map(r => `'${r}'`).join(', ')}))`)
  const order = ['layer4_waiting', 'no_official_link', 'not_captured', 'no_calendar', 'no_country_source', 'reader_refused']
  const caseStart = body.indexOf("case when r.l4 then 'layer4_waiting'")
  expect(caseStart).toBeGreaterThan(0)
  let last = caseStart - 1
  for (const r of order) { const i = body.indexOf(`'${r}'`, caseStart); expect(i).toBeGreaterThan(last); last = i }
  for (const a of ['platform_admin_queue', 'links_writer', 'capture_then_read', 'recorder_proposal', 'country_source_discovery', 'statement_row', 'configuration_item']) expect(body).toContain(`'${a}'`)
})

test('unexplained gaps are counted on Platform health, and filled gaps close', () => {
  expect(body).toMatch(/count\(\*\) filter \(where reason is null\) into v_unexplained/)
  expect(body).toMatch(/insert into pipeline\.platform_health_checks[\s\S]*'course_gaps'/)
  expect(body).toMatch(/set state = 'closed', closed_at = now\(\)/)
})
