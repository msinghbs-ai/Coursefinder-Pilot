// Guards: CF-247 PR-C C2 (COORD-20261209-023; PR-C approved by name 9 Dec 2026 17:45; closes P9; COORD-20261209-018 rule 2): both whole-site crawl routes refuse HELD:CRAWL_COOLDOWN while the provider has a whole-site crawl inside the setting firecrawl.central_refresh_days; single-page captures are not affected and 0 turns the check off.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214030000_cf247_prc_c2_crawl_cooldown.sql', 'utf8')
const h = m.slice(m.indexOf('create or replace function security.crawl_cooldown_refusal_v1'), m.indexOf('revoke all on function security.crawl_cooldown_refusal_v1'))

test('the cooldown reads the existing setting, counts whole-site crawls only, and 0 days is off', () => {
  expect(h).toContain("security.fc_setting_num_v1('central_refresh_days', 30)")
  expect(h).toContain('c.page_url is null')
  expect(h).toContain('s.d > 0')
  expect(h).toContain("(c.state in ('starting', 'running', 'done') or (c.state = 'failed' and c.pages_stored > 0))")
  expect(h).toContain("'HELD:CRAWL_COOLDOWN until '")
  expect(h).not.toMatch(/interval '\d+ days?'/)
})

test('both whole-site routes refuse inside the cooldown, after the crawl switch and before any spend', () => {
  for (const md of ['e70fc28d0211458ab772706a878c55cf', 'e4a1e2c2e719fc13f5b8e679b60a1af5']) expect(m).toContain(`'${md}'`)
  expect(m).toContain('security.ondemand_crawl_start_v1(uuid,text,text)')
  expect(m).toContain('security.ondemand_discovery_crawl_v2(uuid,text,text[],text,text,integer)')
  expect(m).toContain("when security.crawl_cooldown_refusal_v1(p_provider) is not null then security.crawl_cooldown_refusal_v1(p_provider)  -- PR-C C2")
  expect(m).toContain("where s.toolset_key = 'firecrawl' and s.key = 'central_refresh_days'")
  expect(m).not.toMatch(/create or replace function security\.ondemand_page_capture/)
})
