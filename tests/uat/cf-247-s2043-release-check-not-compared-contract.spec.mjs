// Guards: CF-247 s2043 MAINT-05 release check (Engine/UI-ReaderGateMaintenance, admin #3498, #3664): a field the intended build never compares in the window is listed under not_compared and does not block; a compared field below d74.equivalence_min_jobs or unequal on the candidate still blocks
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184100_cf247_s2043_release_check_not_compared.sql', 'utf8')
test('s2043: not_compared reported, compared fields still gate', () => {
  for (const s of ["if md <> 'c23e821209fa12989750251bf449d473'", "'not_compared'", "v_intended) ->> 'jobs')::int, 0) > 0"]) expect(M).toContain(s)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
