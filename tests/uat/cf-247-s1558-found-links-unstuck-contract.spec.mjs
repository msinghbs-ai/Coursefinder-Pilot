// Guards: Platform Admin 3 Dec 2026 09:57 (AU-ADMISSION-MAP-20261203 item 3): a course link candidate found by search is not left unverified because another route's page sits on the course; a page that reads with confirmed identity settles the search, and a page that never read gives way to the candidate (refusal checks unchanged)
// CF-247 S1558. supabase/migrations/20261212096000_cf247_s1558_found_links_unstuck.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212096000_cf247_s1558_found_links_unstuck.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the bind gives way only for a page that never read successfully, behind an md5 guard', () => {
  expect(code).toContain("if md5(d) <> '000a3c2813aa05928815d206a919c8c6' then")
  expect(code).toContain('or (pipeline.coverage_course_pages.evidence_id is null')
  expect(code).toContain("and pipeline.coverage_course_pages.read_status in ('fetch_failed', 'blocked', 'robots_disallowed', 'not_html', 'too_thin'));")
})

test('stale searches settle on the page that reads with confirmed identity; stuck ones are rebound through the same bind and logged', () => {
  expect(code).toContain("set state = 'verified', bound_url = pick.url, done_at = now()")
  expect(code).toContain('and g.identity_basis is not null and g.evidence_id is not null')
  expect(code).toContain('and not security.page_refused_v1(x.course_id, x.bound_url)')
  expect(code).toContain('for update of g skip locked;')
  expect(code).toContain("select security.course_link_bind_v1(r.course_id, r.provider_id, r.new_url, r.stage || '_search') from s1558_rebind r;")
  expect(code).toContain('insert into pipeline.page_link_repairs(course_id, provider_id, old_url, new_url, reason)')
})

test('nothing dropped or deleted; no new cron', () => {
  expect(code).not.toMatch(/\bdrop\b|delete from|truncate/i)
  expect(code).not.toMatch(/cron\.schedule/)
})
