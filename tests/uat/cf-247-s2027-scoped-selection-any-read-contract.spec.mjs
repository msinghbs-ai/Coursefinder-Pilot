// Guards: CF-247 s2027 UniAdmit scoped selection fix (Engine-ReaderGateMaintenance / Engine-AuthorisedKeyScope, Admin #3592; PC-V743-AU53-17 #3626): scoped jobs are selected from all open mapping-qualified jobs, not only jobs with a container closing date
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182500_cf247_s2027_scoped_selection_any_read.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
test('s2027: guarded edit; scoped jobs from open_pairs with the mapping check', () => {
  expect(MIG).toContain("'a1cc281de7fd64a81c63bec1ad46532c'")
  expect(MIG).toContain('from open_pairs e  /* CF-247 s2027')
  expect(MIG).toContain("security.d74_job_mapping_qualified_v1(e.provider_id, e.job_id)")
  expect(code).not.toMatch(/delete from|drop |cron\.schedule|https?:\/\//i)
})
