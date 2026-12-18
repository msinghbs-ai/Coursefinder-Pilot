// Guards: CF-247 s2029 UniAdmit tick budget (Engine-ReaderGateMaintenance bounded continuation; PC-V743-AU53-17 #3626): the work cut-off starts at the first candidate; the scoped selector reads only universities holding a scope
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182700_cf247_s2029_uniadmit_tick_budget.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
test('s2029: guarded edits, no limit change', () => {
  expect(MIG).toContain("'d0f55a7d2f83e707aa2ee0af1c7062ea'")
  expect(MIG).toContain("'4b18e8e5377a53108d0fbdb2268326b8'")
  expect(MIG).toContain("if admissions = '[]'::jsonb then cutoff := clock_timestamp() + interval '15 seconds'; end if;")
  expect(code).not.toMatch(/delete from|drop |cron\.schedule|platform_toolset_settings/i)
})
