// Guards: the course page cycle attaches the university template only to an open UniScout run, so a run the start closed is kept and the university is not retried every tick (fix to s1918 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1920. supabase/migrations/20261216060000_cf247_s1920_cycle_attach_open_runs_only.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216060000_cf247_s1920_cycle_attach_open_runs_only.sql', 'utf8')

test('attach only open runs; live body md5-checked; nothing dropped', () => {
  expect(s).toContain("and ur2.state not in (''done'', ''failed'', ''refused'')) then  -- CF-247 s1920")
  expect(s).toContain("<> '953921311dd284344d0f780e144650a5'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
