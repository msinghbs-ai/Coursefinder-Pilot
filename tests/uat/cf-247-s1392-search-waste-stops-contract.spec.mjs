// Guards: CF-247 s1392 (PC-20261130-0804-S1-REVIEW): course page search stops a provider after search.zero_results_in_row_stop title searches with no result, or after search.unreadable_in_row_stop unreadable title-search pages, in both the picker's stop and the reports' stop list; the existing stops are unchanged
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261201231500_cf247_s1392_search_waste_stops.sql'), 'utf8')
const forFn = mig.slice(mig.indexOf('FUNCTION security.fc_search_stopped_for_v1'), mig.indexOf('FUNCTION security.fc_search_stopped_v1()'))
const listFn = mig.slice(mig.indexOf('FUNCTION security.fc_search_stopped_v1()'))

test('both live definitions are guarded; the two thresholds are settings', () => {
  expect(mig).toContain("'ac23aea3ccab05fc62069dfb02fc26f6'")
  expect(mig).toContain("'16dbaa394f9e566f24009b61c365b7f6'")
  expect(mig).toMatch(/'search\.zero_results_in_row_stop'[\s\S]{0,700}to_jsonb\(3\), 2, 50, 'searches'/)
  expect(mig).toMatch(/'search\.unreadable_in_row_stop'[\s\S]{0,700}to_jsonb\(5\), 2, 50, 'pages'/)
})

test('the picker and the report apply the same two new stops and keep the existing ones', () => {
  for (const f of [forFn, listFn]) {
    expect(f).toContain("security.pipeline_num_v1('search.zero_results_in_row_stop', 3)")
    expect(f).toContain("security.pipeline_num_v1('search.unreadable_in_row_stop', 5)")
    expect(f).toContain("read_status in ('blocked', 'fetch_failed') or (y.read_status = 'needs_render' and coalesce(y.read_attempts, 0) >= 1)")
    expect(f).toContain("security.pipeline_num_v1('search.wrong_in_row_stop', 20)")
    expect(f).toContain('firecrawl_search_holds')
    expect(f).toContain('firecrawl_search_resumes')
  }
  expect(forFn).toContain("security.fc_setting_num_v1('search_stop_after', 30)")
})
