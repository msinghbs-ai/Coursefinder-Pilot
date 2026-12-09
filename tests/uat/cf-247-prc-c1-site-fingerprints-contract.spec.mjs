// Guards: CF-247 PR-C C1 (COORD-20261209-023; PR-C approved by name 9 Dec 2026 17:45; closes C4 and P7): site fingerprints are kept per provider from every verified script read of its own pages, the site software markers are reader rules, and the recipe trial matches source universities by provider fingerprint; a match only drafts a mapping for qualification.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214030100_cf247_prc_c1_site_fingerprints.sql', 'utf8')
const v2 = m.slice(m.indexOf('create or replace function security.page_site_fingerprint_v2'), m.indexOf('revoke all on function security.page_site_fingerprint_v2'))

test('the markers come from all.site_fingerprint_markers; no platform path is written in code', () => {
  expect(v2).toContain("'site_fingerprint_markers'")
  expect(v2).toContain("'site_fingerprint_ignored_templates'")
  expect(v2).not.toMatch(/wp-content|themes\/custom|_next\/static|'_app'|wordpress|drupal/)
  expect(m).toContain("('all', 'site_fingerprint_markers'")
  expect(m).not.toMatch(/insert into pipeline\.reader_rules\b/i)
})

test('fingerprints are kept per provider, only from verified reads of its own pages, by trigger and on demand', () => {
  expect(m).toContain('create table if not exists pipeline.provider_site_fingerprints')
  expect(m).toContain("comment on table pipeline.provider_site_fingerprints is '")
  expect(m).toContain("security.provider_page_host_v1(v_provider, e.source_url) is distinct from 'own' then return null")
  expect(m).toContain("r.state <> 'done' or r.sha256_matches is not true then return null")
  expect(m).toContain('create trigger provider_site_fingerprint_tg after insert or update of state, sha256_matches on pipeline.page_script_reads')
  expect(m).toContain('create or replace function security.site_fingerprint_refresh_v1')
})

test('the recipe trial uses the new fingerprint and provider fingerprints; the old function is marked retiring', () => {
  expect(m).toContain("'b46dab3710e1d56ada171d4078afbc8b'")
  expect(m).toContain('fp:=security.page_site_fingerprint_v2(e.source_url,page.scripts,r.provider_id);')
  expect(m).toContain("where pf.provider_id=s.provider_id and (pf.platform,pf.template)=(fp->>'platform',fp->>'template')")
  expect(m).toContain("'retiring', 'security.page_site_fingerprint_v2(text,jsonb,uuid)'")
  expect(m).not.toMatch(/\bdrop\s+(function|table|trigger)\b/i)
})
