// Guards: CF-247 s2016 fix of s2014 (Engine-ReaderGateMaintenance): the central key dates page lookup reads the university's own provider-level evidence first (no full evidence scan), guarded on the exact s2014 body
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217181500_cf247_s2016_central_term_page_scope.sql', 'utf8')
test('s2016: provider-scoped central page lookup, guarded edit', () => {
  expect(MIG).toContain("'81b21f89e7db93e3432094def8823ecf'")
  expect(MIG).toContain("'where e.entity_id = p_provider and security.provider_page_host_v1(p_provider, e.source_url) = ''own''")
  expect(MIG).not.toMatch(/delete from|drop |cron\.schedule|https?:\/\//i)
})
