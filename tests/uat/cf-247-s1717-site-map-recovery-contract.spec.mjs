// Guards: Stream B retains a paid map before classification, retries against its original URLs and checks ownership once per distinct host.
import fs from 'node:fs'
import {test,expect} from '@playwright/test'
const sql = fs.readFileSync('supabase/migrations/20261213143500_cf247_s1717_map_storage_recovery.sql','utf8')
const edge = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts','utf8')
const cases = fs.readFileSync('tests/fixtures/s1717/run-tests.sql','utf8')
test('paid responses are recorded before the first classification and cannot be replaced', () => {
  const capture = edge.slice(edge.indexOf('const urls = (m.raw'),edge.indexOf('Deno.serve',edge.indexOf('const urls = (m.raw')))
  expect(capture.indexOf('svc_site_map_return_v1')).toBeGreaterThanOrEqual(0)
  expect(capture.indexOf('svc_ondemand_site_map_store_v1')).toBeGreaterThan(capture.indexOf('svc_site_map_return_v1'))
  expect(sql).toContain('urls=p_urls and credits=p_credits')
  expect(sql).toContain('saved.map_id,saved.urls,saved.credits,null')
  expect(cases).toContain('replacement of retained response allowed')
})
test('the large map preserves first-party ownership and paid settlement idempotence', () => {
  expect(sql).toContain('from (select distinct host from urls) h')
  expect(sql).toContain("security.provider_page_host_v1(m.provider_id,'https://'||h.host||'/')='own'")
  expect(cases).toContain('first-party policy membership changed')
  expect(cases).toContain('completed map processed twice')
})
