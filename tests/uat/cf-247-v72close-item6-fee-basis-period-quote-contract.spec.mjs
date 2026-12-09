// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 6: D74 (security.d74_fee_proofs_v2) proves an annual fee basis from the fee quote's basis words or from the reader's period quote when that quote carries the basis words (reader rule fees.basis_patterns) and is printed on the same stored page; every other fee proof is unchanged.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261214110300_cf247_v72close_fee_basis_period_quote.sql', 'utf8')

test('one exact edit of the annual basis proof, md5-checked; the period quote must be printed on the same stored page', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_fee_proofs_v2 \(pg_get_functiondef md5 935a361ebbb90541947b0ce9222107e6\): one exact edit\.$/m)
  expect(M).toContain("  if md5(v_def) <> '935a361ebbb90541947b0ce9222107e6' then")
  expect(M).toContain("      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)\n        and not coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote),false) then 'FEE_BASIS_UNPROVED'")
  // the period read must still be an allowed period, and the other families keep their own proof
  expect(M).not.toContain('allowed_periods')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|insert|update)\b/im)
})
