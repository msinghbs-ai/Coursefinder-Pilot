// Guards: the course page cycle's due count and stall alarm count only courses the capture step can take now (view open, proven binding) (fix to s1914 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1919. supabase/migrations/20261216050000_cf247_s1919_cycle_due_counts_capturable.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216050000_cf247_s1919_cycle_due_counts_capturable.sql', 'utf8')

test('due counts view-open, bound courses only; live body md5-checked; nothing dropped', () => {
  expect(s).toContain("where o.view_open  -- CF-247 s1919")
  expect(s).toContain("b.status = ''bound''")
  expect(s).toContain("<> 'ab1b9be3ed48381b22474621f286ddfa'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
