// Guards: CF-247 s2042 Engine-FieldScopedFingerprint (Platform Admin approval by name, 17 Dec 2026 23:13; PC Field Profile parity): the fee-schedule Acceptance Rules (fees.schedule_*, fees.period_patterns) are digested when the ETL reads them, the digest rides on every verified row, the verified apply refuses a missing or changed digest before any write and writes it on every receipt
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184000_cf247_s2042_fee_schedule_rules_digest.sql', 'utf8')
const E = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
test('s2042: digest read with the rules, compared at apply, written on the receipt', () => {
  for (const s of ["r.rule_key like 'schedule\\_%' or r.rule_key = 'period_patterns'", "'FEE_RULES_DIGEST_MISSING'", "'FEE_RULES_CHANGED_SINCE_READ'",
                   "'rules_digest',v_rules_digest", "if md <> 'a3f78a896e4ed846b36199b9667f3501'"]) expect(M).toContain(s)
  expect(E).toContain('svc_fee_schedule_rules_digest_v1')
  expect(E).toContain('.map((x) => ({ ...x, rules_digest: rulesDigest?.digest ?? null }))')
  expect(E.indexOf('svc_fee_schedule_rules_digest_v1')).toBeLessThan(E.indexOf('const readRules = await scheduleReadRules'))
  expect(E).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(29|3[0-9]|4[0-9])"/)
})
