// Guards: CF-247 s1394 (PC-20261130-0804-S1-REVIEW): course page search stops a provider with search.misses_in_row_stop title searches and no page found in the window, and the picker probes a provider with no page found yet one search at a time (search.unproven_per_run, none in flight); a search a person asked for is never held by the pacing
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261201234500_cf247_s1394_search_probe_first.sql'), 'utf8')

test('the three live definitions are guarded; the two thresholds are settings', () => {
  for (const m of ['620794dc018e8fa4fd0774bce3930722', 'fc25958e9b39ba4cb6ab6790e0d287dc', '62aa37549014a73aec51ba45545bfddb']) expect(mig).toContain(`'${m}'`)
  expect(mig).toMatch(/'search\.misses_in_row_stop'[\s\S]{0,600}to_jsonb\(5\), 2, 50, 'searches'/)
  expect(mig).toMatch(/'search\.unproven_per_run'[\s\S]{0,600}to_jsonb\(1\), 1, 20, 'searches'/)
  expect(mig).toMatch(/does not occur exactly once/)
})

test('the misses stop is in both stop functions and never stops a provider that found pages', () => {
  expect((mig.match(/security\.pipeline_num_v1\('search\.misses_in_row_stop', 5\)/g) || []).length).toBeGreaterThanOrEqual(2)
  expect(mig).toMatch(/count\(\*\) filter \(where s\.state in \('found', 'verified'\)\) = 0/)
  expect(mig).toMatch(/count\(\*\) filter \(where m\.state in \('found', 'verified'\)\) = 0/)
})

test('the picker probes an unproven provider one search at a time; a person\'s search is not held', () => {
  expect(mig).toMatch(/if v_r\.requested_at is null and coalesce\(\(v_pv -> v_k ->> 'unproven'\)::boolean, false\)/)
  expect(mig).toMatch(/s3\.state = 'sent'\s+and s3\.sent_at > now\(\) - interval '30 minutes'\),\s+-- fixed:/)
  expect(mig).toContain("security.pipeline_num_v1('search.unproven_per_run', 1)")
})
