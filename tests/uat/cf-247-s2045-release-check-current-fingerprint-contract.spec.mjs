// Guards: CF-247 s2045 MAINT-05 release check (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC-V743-ACCEPT-2020): per-field equivalence counts only comparisons made under the fingerprint accepted for the field now (security.d74_current_shas_v1), reports the others as stale_jobs, and counts a NULL equality as unequal
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184200_cf247_s2045_release_check_current_fingerprint.sql', 'utf8')
test('s2045: current fingerprint only; NULL is unequal; stale reported', () => {
  for (const s of ["if md <> 'e5475ed649943dbb9e07652c2d14d53a'", "security.d74_current_shas_v1(k.provider_id, k.reporting_year)", "x.equal is distinct from true",
                   "'stale_jobs', e.stale", "coalesce(c.shas -> q.field ? q.rules_sha, false) current_sha"]) expect(M).toContain(s)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
