// Guards: CF-247 s2055 MAINT-05 release check on the current proof code (Engine/UI-ReaderGateMaintenance, admin #3498, #3664): a comparison counts only when made after the field's proof functions (or the shared page binding) last changed in a D74 build declaration; earlier ones are stale; proof_code_since is reported; nothing is forced
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217185100_cf247_s2055_release_check_current_proof_code.sql', 'utf8')
test('s2055: comparisons keyed to the current proof code', () => {
  for (const s of ["from pipeline.d74_build_identity x", "k ~ ('^d74_' || f.stem || '_proofs')", "q.compared_at >= coalesce((v_code_since ->> q.field)::timestamptz, '-infinity'::timestamptz) current_sha",
                   "'proof_code_since', v_code_since"]) expect(M).toContain(s)
  expect(M).not.toMatch(/update pipeline\.|d74_proof_compare_v1\(|v_min :=/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
