// Guards: CF-247 s1678 (COORD-20261206-216): a university API source is read by plain GET with one Cookie header (name=value pairs, direct read only, never to Firecrawl or another host); requests are captured once in batches set by ondemand.api_capture_batch; Carleton registered as 131 programs x 12 international backgrounds
// CF-247 s1678. supabase/migrations/20261213108500_cf247_s1678_api_source_cookie_capture.sql; supabase/functions/ondemand-crawl/index.ts v1.6.0
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213108500_cf247_s1678_api_source_cookie_capture.sql', 'utf8')
const E = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1678/s1678-tests.sql', 'utf8')

test('v2 is built from the live v1 by exact replacements; v1 calls v2 with no cookie; cookies are checked and direct only', () => {
  expect(M).toContain("not like 'e0314efe%'")
  expect(M).toContain("raise exception 's1678: v2 anchor % not found once'")
  expect(M).toContain("select security.ondemand_page_capture_v2(p_provider, p_url, p_reason, p_via, p_read, null)")
  expect(M).toContain("if p_read <> 'direct_first' then raise exception 'INVALID_INPUT: a cookie capture is a direct read only'")
  expect(M).toContain('c.request_cookie is not distinct from p_cookie')
  expect(M).toContain("revoke all on function security.ondemand_page_capture_v2(uuid, text, text, text, text, text) from public, anon, authenticated, service_role;")
  const code = M.replace(/\$(function|o|n|t|pre|v2|cj|cb)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('requests are captured once, in batches from the setting (G2); the setting is registered', () => {
  expect(M).toContain("security.pipeline_num_v1('ondemand.api_capture_batch', 5)")
  expect(M).toMatch(/values \('pipeline', 'ondemand\.api_capture_batch', 'University API sources: captures started per call'/)
  expect(M).toContain("(q.crawl_id is null or (c.state = 'refused' and (c.refused like 'HELD:%' or c.refused like 'spend %')))")
  expect(M).toContain("comment on table pipeline.university_api_sources is")
  expect(M).toContain("comment on table pipeline.university_api_requests is")
})

test('Carleton: 131 programs x 12 backgrounds, every address on its own host', () => {
  const progs = JSON.parse(M.match(/\$cj\$([\s\S]*?)\$cj\$/)[1])
  expect(progs.length).toBe(131)
  expect(new Set(progs.map((p) => p.key)).size).toBe(131)
  const bgs = JSON.parse(M.match(/\$cb\$([\s\S]*?)\$cb\$/)[1])
  expect(bgs.length).toBe(12)
  for (const b of bgs) {
    expect(b.url).toMatch(/^https:\/\/admissions\.carleton\.ca\/applicant-type\/[a-z-]+\/$/)
    expect(b.cookie.replace('{program}', '431')).toMatch(/^[A-Za-z0-9_]+=[^;\s]*(; [A-Za-z0-9_]+=[^;\s]*)*$/)
  }
})

test('edge v1.6.0: the cookie goes on the direct read only, redirects by hand on the provider hosts, no Firecrawl fallback', () => {
  expect(Number(E.match(/const VERSION = "ondemand-crawl-v1\.(\d+)\./)?.[1])).toBeGreaterThanOrEqual(6)
  const rc = E.slice(E.indexOf('async function readWithCookie'), E.indexOf('async function readPage'))
  expect(rc).toContain('redirect: "manual"')
  expect(rc).toContain('if (!ownHost(at, hosts)) return')
  expect(rc).toContain('robotsAllows(robots, u.pathname + u.search)')
  expect(rc).not.toContain('fcx')
  expect(rc).not.toContain('svc_coverage_firecrawl')
  expect(E).toContain('if (cookie) return await readWithCookie(url, cookie, hosts);  // s1678')
  expect(E).toContain('const COOKIE_MAX_HOPS = 5;  // fixed:')
  expect(CASES).toMatch(/^-- CF-247 s1678 executed cases\. Runs only inside a rolled-back rehearsal/)
})
