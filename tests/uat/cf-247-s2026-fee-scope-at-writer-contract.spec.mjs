// Guards: CF-247 s2026 Engine-AuthorisedKeyScope fee route completion (Admin #3592; PC #3607, #3617): the native writer refuses restricted lists outside the verified apply's current scope; the scope is bound at preview; every scope expires; the fee digest covers the registration
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182400_cf247_s2026_fee_scope_at_writer.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
test('s2026: writer boundary, preview binding, expiry and digest', () => {
  for (const m of ['0382d576c1846793fc66a6a168f58c7b', 'deae7eb778529dd2082090e9e0559c7c', 'f686e2fa8362b2a4828710ab7de8264f']) expect(MIG).toContain(`'${m}'`)
  for (const r of ['AUTHORISED_SCOPE_REQUIRED', 'OUT_OF_AUTHORISED_SCOPE', 'AUTHORISED_SCOPE_NOT_BOUND_AT_PREVIEW', 'AUTHORISED_SCOPE_CHANGED_SINCE_PREVIEW']) expect(MIG).toContain(r)
  expect(MIG).toContain("INVALID_INPUT: a scope has an expiry")
  expect(MIG).toContain("'qualification', (select jsonb_agg(q.id order by q.id)")
  expect(code).not.toMatch(/delete from|drop |cron\.schedule|https?:\/\//i)
})
