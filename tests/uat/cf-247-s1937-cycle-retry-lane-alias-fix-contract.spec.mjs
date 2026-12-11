// Guards: the course page cycle's capture-lane line (s1930, Engine-Screenshots) names its table with an alias that is not one of the tick's own record variables, so the tick runs (fix of the 09:51 AEDT failure, Platform Admin approval by name 12 Dec 2026 07:38 and 07:59)
// CF-247 s1937. supabase/migrations/20261216205000_cf247_s1937_cycle_retry_lane_alias_fix.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216205000_cf247_s1937_cycle_retry_lane_alias_fix.sql', 'utf8')

test('the alias is cs, the live body is md5-checked, nothing else changes', () => {
  expect(s).toContain('select cs.vet_failures from pipeline.course_page_cycle_state cs where cs.course_id = c.course_id')
  expect(s).toContain("<> '22c898c914a8ec4001f83e92c2254ba2'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
