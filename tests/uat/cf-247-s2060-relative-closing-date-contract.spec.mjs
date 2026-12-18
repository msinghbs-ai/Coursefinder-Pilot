// Guards: CF-247 s2060 Engine-RelativeClosingDate (Platform Admin approval by name, COORD-S1 release 37, admin #3762): relative international closing dates are configuration (audience line, closing and start labels, phrases with year offsets, the dated start heading, course levels); the engine resolves day and month against the printed start year only with one dated start and one closing row in the audience block; the central proof keeps the course's own section proof, own-host binding, start equality, exclude titles, locks and leaves past dates blank; a level not configured is refused
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217185500_cf247_s2060_relative_closing_date.sql', 'utf8')
test('s2060: generic relative closing layout, protected checks kept, no catalogue values', () => {
  for (const s of ['create or replace function security.central_term_relative_dates_v1(', "'relative_term' then 'relative_terms'", "'include_level' then 'include_levels'",
                   "if p_layout ? 'relative_terms' then", "'CENTRAL_LEVEL_NOT_CONFIGURED'", "extract(year from s)::int <> p_year",
                   "if md5(d) <> '78802788030b9d87d301b5232dc67e83'", "if md5(d) <> '7ba1511aff4cc95a96ce69220044ba54'", "if md5(d) <> '644dc8ca29f4694f03289206bd13516c'"]) expect(M).toContain(s)
  const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
  expect(code).not.toMatch(/Semester|commenc|International students|Sydney|January|February|December|https?:\/\//i)
  expect(code).not.toMatch(/insert into pipeline\.|update pipeline\.|^\s*(drop|delete|truncate)\b/im)
})
