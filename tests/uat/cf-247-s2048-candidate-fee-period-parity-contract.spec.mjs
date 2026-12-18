// Guards: CF-247 s2048 Engine-CandidateFeePeriodParity (Platform Admin approval by name, Admin #3721 PC-V743-AU53-29): the container-candidate fee proof applies the protected D74 proof's configured period checks (fees.allowed_periods; annual reading printing another period's wording; non-annual period proved by fees.period_patterns) to every row, after the companion check, without annualising or changing the period returned
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184500_cf247_s2048_candidate_fee_period_parity.sql', 'utf8')
test('s2048: D74 period checks in the candidate path, in D74 order', () => {
  for (const s of ["if md <> '11ca52c4db72fc6abd4662db5fb6dd31'", "when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'",
                   "security.d74_fee_other_period_v1(p_provider, f.quote, null) then 'FEE_BASIS_UNPROVED'",
                   "not security.d74_fee_period_proved_v1(p_provider, f.fee_period_read, f.quote, null) then 'FEE_BASIS_UNPROVED'",
                   "security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null)"]) expect(M).toContain(s)
  const companion = M.lastIndexOf("when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'")
  expect(M.indexOf("when not (f.fee_period_read = any (cfg.periods))")).toBeGreaterThan(companion)
  expect(M).not.toMatch(/update pipeline\.(reader_rules|platform_toolset_settings)/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
