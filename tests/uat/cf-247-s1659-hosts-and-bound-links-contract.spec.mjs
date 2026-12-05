// Guards: CF-247 s1659 (COORD-20261206-197 fault, -198; D58): page capture, discovery crawl and site map test the host against security.provider_hosts_v1 (website, host aliases, approved extra domains) with the subdomain rule, so an added host is accepted (read-back); a run's plan includes each linked course's own bound address on the provider's hosts and inside the mapping pattern; the plan gate reports the remainder by reason
// CF-247 s1659. supabase/migrations/20261213103000_cf247_s1659_hosts_and_bound_links.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213103000_cf247_s1659_hosts_and_bound_links.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1659/hosts-bound-tests.sql', 'utf8')

test('governance: pre-checks of the five functions, exact replacements, nothing dropped', () => {
  for (const h of ["not like 'c36eb457%'", "not like 'e9b9aba8%'", "not like '86304e07%'", "not like '29e70df4%'", "not like 'd7f2e6d3%'"]) expect(M).toContain(h)
  expect(M).toMatch(/^-- Retires: the website-only host test in capture, crawl and map\./m)
  const code = M.replace(/\$(function|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('every host test reads provider_hosts_v1', () => {
  expect(M).toContain("if not exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where v_host = h or v_host like '%.' || h) then")
  expect(M).toContain("raise exception 'INVALID_INPUT: the crawl root % is not one of the provider''s hosts (%)'")
  expect(M).toContain("or (exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where v_host = h or v_host like '%.' || h)")
})

test('bound links in the plan; the gate reports the remainder by reason', () => {
  expect(M).toContain("select distinct on (ok.url) p_provider, ok.url, 'course', ok.course_id, null, ok.evidence_id, ok.content_hash, 'stored' from ok order by ok.url, ok.course_id")
  for (const k of ["'bound_link_off_host'", "'bound_link_outside_url_pattern'", "'on_host_in_pattern_not_planned'", "'active_courses_without_bound_link'"]) expect(M).toContain(k)
})

test('executed cases kept for the rolled-back rehearsal, with the read-back of an added host', () => {
  expect(CASES).toMatch(/^-- CF-247 s1659 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'https://delivery-cqucontenthub.stylelabs.cloud/api/public/content/english-requirements'", "'https://www.topuniversities.com/x'", "unplanned_by_reason"]) expect(CASES).toContain(s)
})
