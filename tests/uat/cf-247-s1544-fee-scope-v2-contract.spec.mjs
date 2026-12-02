// Guards: overnight build Track W F7: the fee completeness scope carries the fee type, so a regulatory total is its own scope and the provider's own next-year tuition is a separate, seeded scope; no canonical fee changes; v1 scopes leave the schedule without deletion
// CF-247 S1544. supabase/migrations/20261212070000_cf247_s1544_fee_scope_v2_fee_type.sql and 20261212070500_cf247_s1544b_fee_scope_v2_seed_next_year.sql (the seed, split to fit the 60 s dry-run limit)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212070000_cf247_s1544_fee_scope_v2_fee_type.sql', 'utf8')
const S = fs.readFileSync('supabase/migrations/20261212070500_cf247_s1544b_fee_scope_v2_seed_next_year.sql', 'utf8')
const strip = t => t.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')
const code = strip(M)
const seed = strip(S)

test('scope v2 carries the fee type and the capture trigger writes it; the replace is md5-guarded', () => {
  expect(code).toContain("select jsonb_build_object('v', 2, 'fee_type', p_fee_type, 'audience', p_audience, 'fee_year', p_year, 'currency', p_currency, 'basis', p_basis);")
  expect(code).toContain("v_scope := security.mdg_fee_scope_v2(new.fee_type, new.audience, new.fee_year, new.currency_code::text, new.basis);")
  expect(code).toContain("<> '1e4919373b09441f652da4a644139738' then")
})

test('the next-year provider tuition scope is seeded from the rolling Melbourne year, never a written year', () => {
  expect(seed).toContain("security.mdg_fee_scope_v2('provider_current_tuition', 'international', extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1, null, null) scope,")
  expect(seed).toContain("raise exception 's1544b post-check: no missing next-year provider tuition scope was seeded';")
  expect(code + seed).not.toMatch(/\b2027\b/)
})

test('no canonical fee change, no deletion, and the v1 rows only leave the schedule', () => {
  expect(code).toContain("raise exception 's1544 post-check: a canonical fee row changed';")
  expect(seed).toContain("raise exception 's1544b post-check: a canonical fee row changed';")
  expect(code + seed).not.toMatch(/(update|insert into|delete from)\s+catalogue\.course_fees/i)
  expect(code + seed).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
  expect(code).toContain("set dirty_mask = 0, ready_mask = 0, next_evaluate_at = null, next_freshness_at = null,")
})
