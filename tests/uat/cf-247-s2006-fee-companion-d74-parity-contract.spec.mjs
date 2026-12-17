// Guards: CF-247 s2006 (completes #3475 fee companion and Engine-FeeFirstYearBasisIntegrity for D74's own proof; PC-V743-AU53-10 E1): D74's own fee proof binds a course's own configured companion fee page only when the stored copy proves that one course and the course has an active official page; a companion amount is proved only by first-year wording, otherwise held; first-year wording proves a first-year basis and the period is first_year, never annual; an official-page row is judged as before
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180800_cf247_s2006_fee_companion_d74_parity.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2006: guarded edit; companion binding is s1997 rule; first-year wording required and proves basis; no catalogue value', () => {
  expect(MIG).toContain("<> '36666a31147ec5200dd61abf4cd38d16' then")
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'fees', 'companion_pages', '[]'::jsonb)")
  expect(CODE).toContain('exists (select from security.stored_copy_identity_v1(p_provider, p_evidence) s where s.course_id = p_course)')
  expect(CODE).toContain("l.status = 'active' and l.link_type in ('official_course', 'official')")
  expect(CODE).toContain("when f.bound is distinct from true and not f.companion then 'OFFICIAL_COURSE_BINDING_MISSING'")
  expect(CODE).toContain("when f.companion and not security.d74_fee_first_year_v1(p_provider, f.quote) then 'FEE_BASIS_UNPROVED'")
  expect(CODE).toContain("then 'first_year' else f.fee_period_read end")
  expect(CODE).toContain('raise exception \'s2006: anchor % not found once\', i;')
  expect(CODE).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|first year fee|delete from|drop |cron\.schedule/i)
})
