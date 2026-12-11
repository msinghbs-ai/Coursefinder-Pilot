// Guards: the course page cycle's re-point step stops at course_cycle.repoint_share_percent of the tick so captures are never starved (fix to s1905 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1908. supabase/migrations/20261215180000_cf247_s1908_cycle_repoint_time_share.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261215180000_cf247_s1908_cycle_repoint_time_share.sql', 'utf8')

test('the share is a setting, the live body is md5-checked, each edit is found once, housekeeping lines, nothing dropped', () => {
  expect(s).toContain("'course_cycle.repoint_share_percent', 'Course page cycle: share of a tick for re-pointing'")
  expect(s).toContain("'security.course_page_cycle_tick_v1()'::regprocedure) <> '55364708a1918aa43c44e2565c5f0c14'")
  expect(s).toContain('exit when clock_timestamp() >= v_cut_repoint;')
  expect(s).toContain('is found % time(s)')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate)\b/i)
})
