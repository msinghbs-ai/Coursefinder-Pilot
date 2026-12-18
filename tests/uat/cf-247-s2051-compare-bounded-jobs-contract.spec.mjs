// Guards: CF-247 s2051 MAINT-04 / MAINT-06 comparison work bounded (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC-V743-ACCEPT-0022): both proof comparison ticks compare only jobs of at most d74.proof_chunk_pages pages (the existing D74 chunk size), so a large job no longer times out the scheduler group on every tick; no setting, threshold, timeout or comparison function changes
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184800_cf247_s2051_compare_bounded_jobs.sql', 'utf8')
test('s2051: both ticks bounded by the existing chunk size', () => {
  expect(M.match(/jj\.items_total <= security\.pipeline_num_v1\('d74\.proof_chunk_pages', 25\)::int/g)).toHaveLength(2)
  expect(M).toContain("if md5(d) <> '2a1d687193ac00e9c30c4109265c4c38'")
  expect(M).not.toMatch(/update pipeline\.platform_toolset_settings|statement_timeout|cron\.schedule/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
