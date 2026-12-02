// Guards: CF-247 s1539 (S1-Build, 2 Dec 2026, found in the s1538 live check): resume after a maintenance pause never switches on the cron row
// of a job whose work a live lane or rule dispatches (security.job_dispatched_v1), so a job folded during a pause does not run twice.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261212051000_cf247_s1539_maintenance_resume_dispatched.sql', 'utf8')

test('resume leaves a dispatched job off and reports it', () => {
  expect(SQL).toContain("'ed389d68c994079cd9fc00104befc6f3'")
  expect(SQL).toContain('elsif security.job_dispatched_v1(r.name) is not null then')
  expect(SQL).toContain("'left_off_retired', v_retired, 'left_off_dispatched', v_dispatched,")
  expect(SQL).toContain("raise exception 's1539: fragment % does not occur exactly once', i;")
})

test('housekeeping', () => {
  expect(SQL).toMatch(/^-- Replaces: pipeline\.resume_from_maintenance/m)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
