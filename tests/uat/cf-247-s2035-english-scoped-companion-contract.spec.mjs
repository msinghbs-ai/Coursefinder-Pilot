// Guards: CF-247 s2035 Engine-EnglishScopedCompanion (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-23, Admin #3664): an English requirement may be read from a university's own companion page only when its english.companion_pages rule names the address, the course is a key of the current authorised English scope (independently qualified, unexpired, same configuration), the stored copy proves that one course (a partial title proves nothing) (its edition proved by the existing English year checks; the database scans no page text); every later English proof gate is unchanged (no band inferred, no value overwritten); intakes and fees unchanged; default off; no catalogue value in code
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261217183200_cf247_s2035_english_scoped_companion.sql', 'utf8')
const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2035: the English companion binding needs every proof at once', () => {
  const branch = M.slice(M.indexOf("or (p_field = 'english' and identity.course_id is not null"), M.indexOf(') bound,$n$'))
  for (const s of ["security.d74_authorised_scope_v1(p_provider, 'english')", "l3.status = 'active' and l3.link_type in ('official_course', 'official')",
                   "security.reader_rule_v1(p_provider, 'english', 'companion_pages', '[]'::jsonb)",
                   "security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id"]) expect(branch).toContain(s)
  expect(M).toContain("if md5(d) <> 'bdefcdb57a5212b7511ffc65cc367295'")
  expect(M).toContain("'english', 'companion_pages'")
  expect(M).toContain("when p_field in ('english', 'delivery') and p_operation = 'd74' then 'course'")
  expect(M).toContain("if md5(d) <> 'eeff21539d91a2f3a8729441fd5c7a50'")
  expect(branch).not.toMatch(/output->>'text'|~\*|regexp_/)  // no page text is scanned in the database
})

test('s2035: no catalogue value, drop or schedule', () => {
  expect(code).not.toMatch(/https?:\/\/|drop |delete from|cron\.schedule|ielts|\b\d\.\d\b/i)
  expect(fs.readFileSync('supabase/tests/s2035_english_companion.sql', 'utf8')).toContain('CF-DBTEST-PASSED s2035')
})
