// Guards: CF-247 s1675 (COORD-208, -209; ENG-012): the run gate counts a shared bound address for every course bound to it; a page capture follows a redirect to an https address on the provider's hosts (recorded in ondemand_crawls.redirected_to, stored at the final address) and otherwise names the target; a sample_only pass needs at least the smaller of mapping.qualify_sample_pages and the pattern's listed pages (sample_too_small)
// CF-247 s1675. supabase/migrations/20261213108000_cf247_s1675_shared_redirect_sample.sql; supabase/functions/ondemand-crawl/index.ts v1.5.0
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213108000_cf247_s1675_shared_redirect_sample.sql', 'utf8')
const E = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1675/s1675-tests.sql', 'utf8')

test('governance: pre-checks, one column, service-only grant, nothing dropped', () => {
  for (const h of ["not like '2c0cc8c5%'", "not like 'a19c81aa%'", "not like '221f9e75%'", "not like '9b0b2c62%'"]) expect(M).toContain(h)
  expect(M).toContain('alter table pipeline.ondemand_crawls add column if not exists redirected_to text;')
  expect(M).toContain('grant execute on function public.svc_ondemand_crawl_redirect_v1(uuid, text) to service_role;')
  const code = M.replace(/\$(function|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('shared addresses; redirect on own hosts; sample size', () => {
  expect(M).toContain("and (f.course_id = l.course_id or lower(f.url) = lower(l.url))) planned,")
  expect(M).toContain("return jsonb_build_object('ok', false, 'code', 'NOT_A_PROVIDER_HOST');")
  expect(M).toContain("and p_url is distinct from r.redirected_to then")
  expect(M).toContain("'hosts', to_jsonb(security.provider_hosts_v1(p_provider)))")
  expect(M).toContain("r := r || jsonb_build_object('sample_too_small', jsonb_build_object(")
  expect(E).toMatch(/const VERSION = "ondemand-crawl-v1\.([5-9]|[1-9][0-9])\.[0-9]+";/)  // s1678: v1.6.0 keeps the s1675 redirect handling
  expect(E).toContain('if (!ownHost(target, hosts)) return await fail(`REDIRECTED: ${target}`.slice(0, 200));')  // s1678: the host test is shared with the cookie read
  expect(E).toContain('const { data: rd } = await c.rpc("svc_ondemand_crawl_redirect_v1", { p_crawl: crawl, p_target: target });')
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1675 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'NOT_A_PROVIDER_HOST'", "'sample_too_small'", "'on_host_in_pattern_not_planned'"]) expect(CASES).toContain(s)
})
