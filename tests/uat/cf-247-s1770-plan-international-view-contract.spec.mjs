// Guards: CF-247 s1770 (engine defect 7, COORD-20261207-345): the plan stage also plans each own-host course plan at the international view its mapping declares (page_view type query, original case, added once, same course; never changes an existing plan); the qualification page set still takes only the declared view
// CF-247 s1770. supabase/migrations/20261213200000_cf247_s1770_plan_international_view.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213200000_cf247_s1770_plan_international_view.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1770/s1770-tests.sql', 'utf8')

test('the declared view query is added once, in its own case, on own-host course plans with a course', () => {
  expect(M).toContain("v.mapping#>>'{page_view,type}' = 'query'")
  expect(M).toContain("select distinct btrim(ltrim(v.mapping#>>'{page_view,query}', '?')) q")
  expect(M).toContain("and position(lower(q.q) in lower(f.url)) = 0 and regexp_replace(f.url, '#.*$', '') ~* q.pat")
  expect(M).toContain("f.kind = 'course' and f.course_id is not null and q.q ~* '^[a-z0-9_.-]+=[a-z0-9_.-]+$'")
  expect(M).toContain('on conflict (provider_id, url) do nothing')
})

test('s1771 behaviour is kept; the qualification page set is not widened; pre-checked; nothing dropped', () => {
  expect(M).toContain("not like '49d116da%'")
  expect(M).toContain("not like '694ab54f%'")
  expect(M).toContain("lower(e.source_url) in (lower(f.url), lower(rtrim(f.url, '/')), lower(rtrim(f.url, '/')) || '/')")
  expect(M).toContain("l.status = 'active' and l.link_type in ('official_course', 'official')")
  expect(M).toContain('v_attached := security.fetch_plan_attach_crawl_v1(p_provider);')
  expect(M).not.toMatch(/create or replace function security\.mapping_qualify_pages_v2/)
  const code = M.replace(/\$(function|pre)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(CASES).toMatch(/^-- CF-247 s1770 executed cases\. Runs only inside a rolled-back rehearsal/)
})
