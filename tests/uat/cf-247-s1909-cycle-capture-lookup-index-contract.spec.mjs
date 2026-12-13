// Guards: the course page cycle's capture lookup uses the address index (fix to s1905 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07): two index-friendly scans instead of an OR that read the whole evidence table
// CF-247 s1909. supabase/migrations/20261215190000_cf247_s1909_cycle_capture_lookup_index.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261215190000_cf247_s1909_cycle_capture_lookup_index.sql', 'utf8')

test('md5-checked, two index-friendly scans, housekeeping lines, nothing dropped', () => {
  expect(s).toContain("'security.course_page_cycle_fc_at_v1(text)'::regprocedure) <> 'd3d5fc29c80493a9e046a1e6a11f2ee4'")
  expect(s).toContain("lower(e.source_url) = u.full_")
  expect(s).toContain("lower(e.source_url) ~>=~ (u.base || '?') and lower(e.source_url) ~<~ (u.base || '@')")
  expect(s).not.toMatch(/lower\(e\.source_url\) like/)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate)\b/i)
})
