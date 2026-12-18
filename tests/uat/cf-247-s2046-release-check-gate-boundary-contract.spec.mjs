// Guards: CF-247 s2046 MAINT-05 release check gate boundary (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC-V743-ACCEPT-2120): a candidate current unequal always blocks; a field compared at all (current or stale, either build) needs the current-fingerprint minimum on the candidate; only a field with no comparison at all is not_compared, and it is never accepted as passed
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184300_cf247_s2046_release_check_gate_boundary.sql', 'utf8')
test('s2046: unequal always blocks; stale-only stays applicable; never-compared reported only', () => {
  for (const s of ["if md <> 'ec24e9cdef66657ad3171469b90c81aa'", "and (coalesce((v->>'unequal_jobs')::int, 0) > 0",
                   "coalesce((w->>'jobs')::int, 0) + coalesce((w->>'stale_jobs')::int, 0)"]) expect(M).toContain(s)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
