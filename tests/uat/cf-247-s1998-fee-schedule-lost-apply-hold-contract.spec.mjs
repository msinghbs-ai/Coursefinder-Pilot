// Guards: CF-247 s1998 correction of s1995 Engine-FeeScheduleLostResponseRetry (SS-Programme-Control #3480 "Never duplicate an apply operation"; within the Platform Admin's approval by name 17 Dec 2026 21:25): a lost reply of the fee-schedule apply step is never re-requested; the gap holds for a person
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180200_cf247_s1998_fee_schedule_lost_apply_hold.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1998: guarded edit of the s1995 body; a lost apply reply holds; nothing else changes', () => {
  expect(MIG).toContain("<> '47fb6d2110dce74fa70b043655427839' then")
  expect(CODE).toContain("if p_action='schedule_apply' then")
  expect(CODE).toContain("'RETAINED_SCHEDULE_APPLY_REPLY_LOST'")
  expect(CODE).not.toMatch(/svc_pilot_submit_nonce|https?:\/\/|delete from|drop |cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1998/fee-schedule-lost-apply-hold-sql-test.sql', 'utf8')
  for (let n = 1; n <= 6; n++) expect(fx).toContain(`'PASS ${n} `)
})
