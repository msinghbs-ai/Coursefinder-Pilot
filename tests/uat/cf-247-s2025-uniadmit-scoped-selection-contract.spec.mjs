// Guards: CF-247 s2025 UniAdmit scoped selection (Engine-ReaderGateMaintenance / Engine-AuthorisedKeyScope, Admin #3592; PC #3610): jobs holding a blank key of an active authorised scope are selected first inside the unchanged per-tick limit
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182300_cf247_s2025_uniadmit_scoped_selection.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
test('s2025: guarded edit of the live selector; scoped jobs first; limit unchanged', () => {
  expect(MIG).toContain("'18778c0f0037c011fcaa7ff19aed1593'")
  expect(MIG).toContain("cross join lateral security.d74_authorised_scope_v1(u.provider_id, 'deadline') a")
  expect(MIG).toContain('order by x.pri, x.last_batch_at nulls first')
  expect(code).not.toMatch(/extra_jobs_per_tick', [0-9]+\)::integer\)\)\s*$/m)
  expect(code).not.toMatch(/delete from|drop |cron\.schedule|https?:\/\/|update pipeline\.platform_toolset_settings/i)
})
