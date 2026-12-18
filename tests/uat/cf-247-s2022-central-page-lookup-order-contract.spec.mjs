// Guards: CF-247 s2022 fix of s2016/s2018 (Engine-ReaderGateMaintenance): the central key dates page lookup takes the configured addresses first (materialized) and host-checks only those pages; guarded on the live body
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182000_cf247_s2022_central_page_lookup_order.sql', 'utf8')
test('s2022: addresses before the host check, guarded edit', () => {
  expect(MIG).toContain("'c137934c79c75d65c36ccbafdd117a70'")
  expect(MIG).toContain('with cand as materialized (')
  expect(MIG).toContain("where security.provider_page_host_v1(p_provider, c.source_url) = 'own' and nullif(t.output->>'text', '') is not null")
  expect(MIG).not.toMatch(/delete from|drop |cron\.schedule|https?:\/\//i)
})
