// Guards: CF-247 s2047 MAINT-05 comparison selection by field share (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC P0.2): the d74-proof-compare tick takes each field's newest eligible pair in turn, so one field's volume never starves another's; same setting, eligibility and comparison functions
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184400_cf247_s2047_compare_tick_field_share.sql', 'utf8')
test('s2047: round robin by field, nothing else changed', () => {
  expect(M).toContain('row_number() over (partition by z.field order by z.at desc) field_rank')
  expect(M).toContain('order by w0.field_rank, w0.at desc limit lim')
  expect(M).toContain("if n <> 1 then raise exception 's2047: anchor found")
  expect(M).not.toMatch(/compare_jobs_per_tick'?\s*,\s*\d+\s*\)\s*::int\s*\+|update pipeline\.platform_toolset_settings/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
