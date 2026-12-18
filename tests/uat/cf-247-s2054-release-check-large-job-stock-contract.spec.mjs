// Guards: CF-247 s2054 MAINT-05 release check large-job stock (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC-V743-ACCEPT-0023): the release check lists, per field and build, the jobs larger than d74.proof_chunk_pages that carry candidate proofs and are never compared, so a passing minimum is never read as coverage of them; read-only, no blocker or threshold change
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217185000_cf247_s2054_release_check_large_job_stock.sql', 'utf8')
test('s2054: large_jobs_not_compared reported', () => {
  for (const s of ["if md <> '65b2f6ad0ac1c82beed72c35ffec7f77'", "'large_jobs_not_compared'", "j.items_total > security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int"]) expect(M).toContain(s)
  expect(M).not.toMatch(/update pipeline\.platform_toolset_settings|v_blockers := v_blockers/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
