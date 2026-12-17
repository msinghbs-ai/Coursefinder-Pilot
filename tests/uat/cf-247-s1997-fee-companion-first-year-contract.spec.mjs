// Guards: CF-247 s1997 Engine-FeeCompanionFirstYear (Platform Admin approval, PC-MEL-FEE-COMPANION-20261217, admin #3475): an exact international fee page configured as a course's fee companion binds when the stored copy proves the one course and the course keeps its active official link; such a row is proved first-year from its own wording and written first_year, never annual, or held; every other fee row is judged as before (no general first-year switch)
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180300_cf247_s1997_fee_companion_first_year.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1997: guarded edits; companion binding by configuration and the identity helper; first-year by the university\'s own wording; nothing global', () => {
  expect(MIG).toContain("<> '76495913cf02c854e6365bc276e150a5' then")
  expect(MIG).toContain("<> '9d344bb895e99d3d29d015857b5d4a77' then")
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb)")
  expect(CODE).toContain("exists (select from security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id)")
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'fees', 'companion_first_year_patterns', null)")
  expect(CODE).toContain("when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'")
  expect(CODE).toContain("when not f.companion and (f.ck->>'basis_proved')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'")
  expect(CODE).not.toMatch(/period_patterns'|https?:\/\/|\b\d{6}[A-Z]\b|first year fee|delete from|drop |cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1997/fee-companion-first-year-sql-test.sql', 'utf8')
  for (let n = 1; n <= 6; n++) expect(fx).toContain(`'PASS ${n} `)
})
