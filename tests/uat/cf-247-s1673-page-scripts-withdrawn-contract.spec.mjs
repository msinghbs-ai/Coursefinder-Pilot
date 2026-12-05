// Guards: CF-247 s1673 (AER-049; COORD-204, -206; C86, D58): security.page_scripts_read_v1 asks edge ondemand-crawl (action scripts) to list a stored page's script src values and inline-script URL strings from storage with no fetch, kept in pipeline.page_script_reads with the sha256 check; a proposer's course_lifecycle_proposal_withdrawn closes a lifecycle proposal
// CF-247 s1673. supabase/migrations/20261213106500_cf247_s1673_page_scripts_withdrawn.sql; supabase/functions/ondemand-crawl/index.ts v1.4.0, scripts.ts
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213106500_cf247_s1673_page_scripts_withdrawn.sql', 'utf8')
const E = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const S = fs.readFileSync('supabase/functions/ondemand-crawl/scripts.ts', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1673/page-scripts-tests.sql', 'utf8')

test('governance: commented table, service-only grants, pre-check, nothing dropped', () => {
  expect(M).toContain('create table if not exists pipeline.page_script_reads (')
  expect(M).toContain('comment on table pipeline.page_script_reads is ')
  for (const f of ['security.page_scripts_read_v1(uuid, text, text)', 'public.svc_page_scripts_store_v1(uuid, jsonb, text)']) expect(M).toContain(`grant execute on function ${f} to service_role;`)
  expect(M).toContain("not like 'c1af61f7%'")
  const code = M.replace(/\$(function|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the read: stored HTML only, from storage, no fetch; the edge action and its parser', () => {
  expect(M).toContain("if coalesce(e.mime_type, '') <> 'text/html' then raise exception 'INVALID_INPUT: the stored page is not HTML'")
  expect(M).toContain("perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'scripts',")
  expect(E).toMatch(/const VERSION = "ondemand-crawl-v1\.([4-9]|[1-9][0-9])\.[0-9]+";/)  // s1675: v1.5.0 keeps the s1673 scripts action
  expect(E).toContain('if (b.action === "scripts") { const out = await readScripts(c, b);')
  expect(E).toContain('const { data: blob, error } = await c.storage.from(String(b.bucket || "evidence")).download(String(b.storage_path || ""));')
  expect(S).toContain('export const SCRIPTS_MAX = 500;  // fixed: the most addresses one page returns (a safety bound on the answer)')
  expect(S).not.toMatch(/\bfetch\(/)
})

test('a withdrawal closes a proposal', () => {
  expect(M).toContain("d.action in ('course_lifecycle_decided', 'course_lifecycle_proposal_withdrawn')")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1673 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'375ba05d-341e-45b6-94a7-565ff7bc024a'", "'course_lifecycle_proposal_withdrawn'"]) expect(CASES).toContain(s)
})
