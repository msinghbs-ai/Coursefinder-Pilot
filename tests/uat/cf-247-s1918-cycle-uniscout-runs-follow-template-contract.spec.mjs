// Guards: UniScout runs started by the course page cycle follow the university template, several a tick within settings (fix to s1905 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07; COORD-S1 12 Dec 02:25)
// CF-247 s1918. supabase/migrations/20261216040000_cf247_s1918_cycle_uniscout_runs_follow_template.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216040000_cf247_s1918_cycle_uniscout_runs_follow_template.sql', 'utf8')

test('runs are attached to the template, starts and open runs are settings, unattached runs attached, live body md5-checked', () => {
  expect(s).toContain("perform security.workflow_attach_v1(v_srun, ''university.standard''")
  expect(s).toContain("perform security.workflow_attach_v1(r.id, 'university.standard'")
  expect(s).toContain("'course_cycle.uniscout_starts_per_tick'")
  expect(s).toContain("'course_cycle.uniscout_max_open_runs'")
  expect(s).toContain("<> 'bcef1d8dbd8810a3bd3ddf73b7ec3156'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
