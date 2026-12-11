// Guards: the course page cycle's capture step stops at course_cycle.capture_share_percent so the read step always runs (fix to s1905 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1910. supabase/migrations/20261215200000_cf247_s1910_cycle_read_time_reserve.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261215200000_cf247_s1910_cycle_read_time_reserve.sql', 'utf8')

test('the capture share is a setting, the live body is md5-checked, each edit found once, housekeeping lines, nothing dropped', () => {
  expect(s).toContain("'course_cycle.capture_share_percent', 'Course page cycle: share of a tick for captures'")
  expect(s).toContain("'security.course_page_cycle_tick_v1()'::regprocedure) <> '54b58241c168b0f03232a6a437333dd1'")
  expect(s).toContain('exit when clock_timestamp() >= v_cut_capture or v_caps >= v_batch;')
  expect(s).toContain('is found % time(s)')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate)\b/i)
})
