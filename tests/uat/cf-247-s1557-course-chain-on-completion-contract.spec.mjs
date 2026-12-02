// Guards: Platform Admin 3 Dec 2026 09:50 (AU-FIRST-20261203 latency): when a course page capture finishes, that course's admission, intake dates and fee reader request run at once with the same guards, locks, holds, identity and year checks; the scheduled runs remain as the sweep; no new cron; time to admit is measured per stage
// CF-247 S1557. supabase/migrations/20261212094000_cf247_s1557_course_chain_on_completion.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212094000_cf247_s1557_course_chain_on_completion.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the read record runs the chain for a read page, and a chain failure never fails the read', () => {
  expect(code).toContain("if md5(d) <> '861e03ee676b2209b7ffcec705496a41' then")
  expect(code).toContain('perform security.course_chain_on_read_v1(p_course_id);')
  expect(code).toContain("insert into pipeline.course_chain_runs(course_id, result) values (p_course_id, jsonb_build_object('error', left(sqlerrm, 200)));")
})

test('admission uses the scheduled rules\' own plan for a one-course window and only their extractor and attributes', () => {
  expect(code).toContain("perform set_config('cf247.adm_lo', security.uuid_pred_v1(p_course)::text, true);")
  expect(code).toContain("perform set_config('cf247.adm_hi', p_course::text, true);")
  expect(code).toContain("r.rule_code in ('coverage-admit', 'coverage-admit-intakes') and r.enabled")
  expect(code).toContain('security.coverage_admission_apply_v1(v_rows, v_ext,')
})

test('intake dates run bounded for the course unless the scheduled apply holds its lock; fee pages go first in line only when they show an international fee', () => {
  expect(code).toContain("if pg_try_advisory_xact_lock(hashtext('cf247 intake dates apply')) then")
  expect(code).toContain('security.intake_dates_apply_v1(v_rows, array[p_course])')
  expect(code).toContain(`g.candidates->'fee'->'candidates' @> '[{"international": true}]'::jsonb`)
  expect(code).toContain("insert into pipeline.fee_course_requests(course_id, requested_at, reason)")
})

test('switches and sizes are settings; focus countries from the setting; no new cron; nothing dropped', () => {
  for (const k of ['chain.on_completion', 'chain.focus_countries_only', 'chain.admit_rows_per_course']) expect(code).toContain(`'${k}'`)
  expect(code).toContain('security.provider_in_focus_country_v1(g.provider_id)')
  expect(code).not.toMatch(/cron\.schedule|insert into pipeline\.admission_rules/)
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger|column)\b|delete from|truncate/i)
})

test('time to admit is reported per stage with median, slowest and the longest wait', () => {
  expect(code).toContain('create or replace function security.time_to_admit_v1(p_since timestamptz, p_limit int default 50) returns jsonb')
  expect(code).toContain("'longest_wait_stage'")
  expect(code).toContain("'median_min', z.med, 'slowest_min', z.mx")
  expect(code).toContain('comment on table pipeline.course_chain_runs is')
})
