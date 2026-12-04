// Guards: CF-247 s1604 (Platform Admin 4 Dec 2026 14:17 item 3, D40): a cycle never overwrites a value a pilot wrote after the cycle's mapping read
// the page; the newer value is kept, the reading counts as unchanged (newer_value_kept) and is reported.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213067000_cf247_s1604_cycle_keeps_newer_values.sql', 'utf8')

test('each reading carries its read time and a newer live fee is kept, not overwritten', () => {
  expect(M).toContain("'read_at', r.recorded_at,")
  expect(M).toContain("greatest(x.created_at, coalesce(x.updated_at, x.created_at)) > (r->>'read_at')::timestamptz")
  expect(M).toContain("v_res := jsonb_build_object('outcome', 'unchanged', 'reason', 'newer_value_kept', 'fee_id', v_newer)")
  const keep = M.indexOf("if v_newer is not null then"), insert = M.indexOf('insert into catalogue.course_fees')
  expect(keep).toBeGreaterThan(0)
  expect(keep).toBeLessThan(insert)
})

test('pre-checks, housekeeping lines, nothing dropped', () => {
  expect(M).toContain("<> '1683e2c7b0909bec409cb1d0b32266ac'")
  expect(M).toContain("<> 'e08e3c7d3ed408e064487c1ac38fc4f3'")
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: /m)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
