// Guards: COORD-282 and D18 isolate provider.small and bind classified pages to their provider and retained evidence.
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
const sql = readFileSync(new URL('../../supabase/migrations/20261213141000_cf247_s1713_small_provider_workflow.sql', import.meta.url),'utf8')
test('scope and owned page evidence are checked at collection', () => {
  expect(sql).toContain("not in ('university','university_college')")
  expect(sql).toContain("r.template_key is distinct from 'provider.small'")
  expect(sql).toContain("security.provider_page_host_v1(p_provider,x.url)='own'")
  expect(sql).toContain('pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=p_provider')
})
