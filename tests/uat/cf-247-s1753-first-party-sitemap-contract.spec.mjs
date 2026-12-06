// Guards: CF-247 s1753 (COORD-20261207-324, -327 item 4): a university's own sitemap is read by plain HTTP (Tier 1, $0): robots.txt first, an index followed only on the provider's hosts within sitemap.child_max and sitemap.url_max, each file stored with its sha256 and address before the plan is filled; no Firecrawl, no spend reservation, a challenge never bypassed
// CF-247 s1753. supabase/migrations/20261213153000_cf247_s1753_first_party_sitemap.sql; supabase/functions/ondemand-crawl/index.ts v1.9.0
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213153000_cf247_s1753_first_party_sitemap.sql', 'utf8')
const E = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1753/s1753-tests.sql', 'utf8')

test('the database side: own hosts only, $0 window, no reservation, sources recorded, limits are settings', () => {
  expect(M).toContain("'{}'::text[]);")
  expect(M).toContain("values (v_id, p_provider, v_root, '{}'::text[], (v_req->>'id')::uuid, null, 'starting', btrim(p_reason), 'first_party_sitemap');")
  expect(M).toContain('create table if not exists pipeline.site_map_sources (')
  expect(M).toContain("comment on table pipeline.site_map_sources is")
  for (const k of ['sitemap.child_max', 'sitemap.url_max']) expect(M).toContain(`('pipeline', '${k}', `)
  const code = M.replace(/\$(function|pre)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the edge side: plain HTTP after robots.txt, own hosts, stored with sha256, no Firecrawl', () => {
  expect(E).toMatch(/const VERSION = "ondemand-crawl-v1\.(9|[1-9][0-9])\.[0-9]+";/)
  const f = E.slice(E.indexOf('async function sitemapSite'), E.indexOf('async function mapSite'))
  expect(f).toContain('robotsAllows(robots, u.pathname + u.search)')
  expect(f).toContain('if (!ownHost(at, hosts)')
  expect(f).toContain('svc_site_map_sources_v1')
  expect(f).toContain('p_credits: 0')
  expect(f).not.toContain('fcClient')
  expect(f).not.toContain('svc_coverage_firecrawl')
  expect(f).toContain('"CHALLENGE"')
  expect(E).toContain('if (b.action === "sitemap") { const out = await sitemapSite(c, b);')
  expect(CASES).toMatch(/^-- CF-247 s1753 executed cases\. Runs only inside a rolled-back rehearsal/)
})
