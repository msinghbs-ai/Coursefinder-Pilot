// Guards: the course page cycle's no-view wait is NULL-safe, so courses with no capture outcome are captured; the stall alarm watches captures on their own while the credit gate is open (fix to s1914 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1917. supabase/migrations/20261216030000_cf247_s1917_cycle_null_outcome_and_capture_alarm.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216030000_cf247_s1917_cycle_null_outcome_and_capture_alarm.sql', 'utf8')

test('NULL-safe no-view filter, capture-only alarm, live body md5-checked, nothing dropped', () => {
  expect(s).toContain("and not (coalesce(t.capture_outcome, '''') = ''no_buildable_view''")
  expect(s).toContain('if v_due > 0 and v_caps = 0 and v_gate_open')
  expect(s).toContain("and coalesce((z.detail->>''gate_open'')::boolean, true) and")
  expect(s).toContain("<> '66bec9501b0e239053d8e0364913235b'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
