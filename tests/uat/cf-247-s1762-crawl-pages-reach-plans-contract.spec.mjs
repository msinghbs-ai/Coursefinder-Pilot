// Guards: CF-247 s1762 (engine defect 5, COORD-20261207-336): a planned fetch row takes the stored crawl page of its own address (trailing slash set aside, own host, sha256) and binds no course; the mapping build attaches first, reads text for stored course pages ($0, at most mapping.build_text_reads_max) and samples fetched plans; a university run attaches before it captures
// CF-247 s1762. supabase/migrations/20261213170000_cf247_s1762_crawl_pages_reach_plans.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213170000_cf247_s1762_crawl_pages_reach_plans.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1762/s1762-tests.sql', 'utf8')

test('attach takes only the same address, own host, hashed crawl page of the same provider, and binds no course', () => {
  expect(M).toContain("on e.source_url in (f.url, rtrim(f.url, '/'), rtrim(f.url, '/') || '/')")
  expect(M).toContain("e.metadata->>'kind' = 'ondemand_crawl_page' and e.metadata->>'provider_id' = p_provider::text")
  expect(M).toContain("security.provider_page_host_v1(p_provider, f.url) = 'own'")
  expect(M).toContain("e.content_hash ~ '^[0-9a-f]{64}$'")
  expect(M).toContain("where f.id = pick.plan_id and f.state = 'planned' and f.evidence_id is null")
  expect(M.match(/create or replace function security\.fetch_plan_attach_crawl_v1[\s\S]*?\$function\$;/)[0]).not.toMatch(/course_id\s*=/)
})

test('the build attaches, reads text within its setting, samples fetched plans; the run attaches before capture', () => {
  expect(M).toContain('perform security.fetch_plan_attach_crawl_v1(b.provider_id);')
  expect(M).toContain("limit security.pipeline_num_v1('mapping.build_text_reads_max',300)::int) union")
  expect(M).toContain("f.state in ('stored','fetched') and f.kind='course'")
  expect(M).toContain('perform security.fetch_plan_attach_crawl_v1(r.provider_id);')
  expect(M).toContain("'mapping.build_text_reads_max', 'Mapping build: stored course pages read for text'")
})

test('exact insertions, pre-checked; nothing dropped', () => {
  for (const m of ["not like 'b1026637%'", "not like 'bb67fafa%'", "not like 'a0992daa%'"]) expect(M).toContain(m)
  const code = M.replace(/\$(function|pre|p|o|n|o1|n1|o2|n2)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(CASES).toMatch(/^-- CF-247 s1762 executed cases\. Runs only inside a rolled-back rehearsal/)
})
