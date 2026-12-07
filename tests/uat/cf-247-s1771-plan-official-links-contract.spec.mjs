// Guards: CF-247 s1771 (engine defect 9, COORD-20261207-349): before the coverage check the plan stage plans every active official course link and bound course page of the university's active courses at its exact address on its own host (an existing plan is never changed except to take a missing course), then attaches stored crawl pages; the 0.9 gate is unchanged
// CF-247 s1771. supabase/migrations/20261213190000_cf247_s1771_plan_official_links.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213190000_cf247_s1771_plan_official_links.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1771/s1771-tests.sql', 'utf8')

test('plans official links and bound pages, own host, exact address; existing plans untouched', () => {
  expect(M).toContain("l.status = 'active' and l.link_type in ('official_course', 'official')")
  expect(M).toContain("g.status = 'bound'")
  expect(M).toContain("security.provider_page_host_v1(p_provider, x.url) = 'own'")
  expect(M).toContain("regexp_replace(l.url, '#.*$', '')")
  expect(M).toContain("where pipeline.university_fetch_plans.kind = 'course' and pipeline.university_fetch_plans.course_id is null")
  expect(M).toContain('v_attached := security.fetch_plan_attach_crawl_v1(p_provider);')
})

test('the gate plans before it counts; the minimum stays a setting; pre-checked; nothing dropped', () => {
  expect(M).toContain("not like '1da83eb7%'")
  expect(M).toContain('perform security.university_run_plan_links_v1(r.provider_id);')
  expect(M).not.toContain('min_plan_coverage')
  const code = M.replace(/\$(function|pre|p|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(CASES).toMatch(/^-- CF-247 s1771 executed cases\. Runs only inside a rolled-back rehearsal/)
  expect(CASES).toContain("display_name = 'Australian National University'")
})
