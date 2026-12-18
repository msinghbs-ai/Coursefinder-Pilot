// Guards: CF-247 s2028 validator contention (Engine-ReaderGateMaintenance; PC-V743-AU53-17 #3626 item 3): the D74 read-back shares the validator run lock and retakes validator errors; the qualified validator functions are untouched
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182600_cf247_s2028_validator_single_owner.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
test('s2028: one validator at a time; validator md5 unchanged', () => {
  expect(MIG).toContain("'7c88e61885159a2380c22726e9699bf8'")
  expect(MIG).toContain("pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run'))")
  expect(MIG).toContain("o.reason='validator_error'")
  expect(code).not.toMatch(/function security\.pilot_write_validate(_batch)?_v1|delete from|drop |cron\.schedule/i)
})
