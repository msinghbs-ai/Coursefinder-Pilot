// Guards: CF-247 s1754 (COORD-20261207-330): D74's official-link test treats two addresses as the same course page only when the path is identical after scheme, www, trailing slash, fragment, case and query order are set aside, and after the query pair the provider's own mapping declares as its international view is removed from the evidence address; a different path stays a relink job
// CF-247 s1754. supabase/migrations/20261213160200_cf247_s1754_d74_same_course_page.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213160200_cf247_s1754_d74_same_course_page.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1754/s1754-tests.sql', 'utf8')

test('only the declared international-view query is removed; the path is never loosened', () => {
  expect(M).toContain("v.mapping#>>'{page_view,type}' = 'query'")
  expect(M).toContain("(x.which = 'link' or lower(q) <> all (select x from drops, unnest(drops.d) x))")
  expect(M).toContain("(select path from canon where which = 'link') = (select path from canon where which = 'source')")
  expect(M).toContain("(select query from canon where which = 'link') = (select query from canon where which = 'source')")
})

test('one exact replacement of the binding test, pre-checked; nothing dropped', () => {
  expect(M).toContain("not like '073a3b4d%'")
  expect(M).toContain("and security.d74_same_course_page_v1(p_provider,l.url,e.source_url))) bound")
  const code = M.replace(/\$(function|pre|p|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(CASES).toMatch(/^-- CF-247 s1754 executed cases\. Runs only inside a rolled-back rehearsal/)
  expect(CASES).toContain("'https://www.scu.edu.au/study/courses/bachelor-of-physiotherapy-3007320/2027/'")
})
