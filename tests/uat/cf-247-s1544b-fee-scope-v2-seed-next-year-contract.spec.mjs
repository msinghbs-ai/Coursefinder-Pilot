// Guards: overnight build Track W F7 step 3: the provider's own next-year tuition (international) is a seeded scope v2 for every active course open to international students without it; rolling Melbourne year, no canonical fee change, no deletion
// CF-247 S1544b. supabase/migrations/20261212070500_cf247_s1544b_fee_scope_v2_seed_next_year.sql (split from s1544 to fit the 60 s dry-run limit)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212070500_cf247_s1544b_fee_scope_v2_seed_next_year.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the next-year provider tuition scope is seeded from the rolling Melbourne year, never a written year', () => {
  expect(code).toContain("security.mdg_fee_scope_v2('provider_current_tuition', 'international', extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1, null, null) scope,")
  expect(code).toContain("where c.lifecycle_status = 'active' and coalesce(c.open_to_international, false)")
  expect(code).toContain("on conflict do nothing;")
  expect(code).not.toMatch(/\b20[2-9][0-9]\b(?![0-9])/)
})

test('it needs scope v2 live, changes no canonical fee and deletes nothing; locks and G3 are checked', () => {
  expect(code).toContain("raise exception 's1544b pre-check: scope v2 (s1544) is not live';")
  expect(code).toContain("raise exception 's1544b post-check: a canonical fee row changed';")
  expect(code).toContain("raise exception 's1544b post-check: a manual lock was lost';")
  expect(code).toContain("raise exception 's1544b post-check: consumer API changed';")
  expect(code).not.toMatch(/(update|insert into|delete from)\s+catalogue\.course_fees/i)
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
