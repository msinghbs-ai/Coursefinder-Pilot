// Guards: CF-247 s1995 Engine-FeeScheduleLostResponseRetry (Platform Admin approval by name, 17 Dec 2026 21:25 AEDT): a fee-schedule step whose container reply was lost re-requests it once from the same stored copy (attempt 2, retry_of in edge_invocations); a second loss holds; an older gap of the same schedule holds as superseded; no new fetch, spend, proof rule, identity or limit
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180000_cf247_s1995_fee_schedule_lost_response_retry.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1995: guarded edit of the fee step; one re-request of the same copy; the wait is a setting; nothing else changes', () => {
  expect(MIG).toContain("<> '32bda80defb914c151dbebd057024f76' then")
  expect(CODE).toContain("security.pipeline_num_v1('fee_schedule.lost_reply_after_minutes',30)")
  expect(CODE).toContain("'storage_path',artifact.storage_path,'expected_sha256',artifact.content_hash")
  expect(CODE).toContain("set_config('edge.retry_of',work.request_id::text,true)")
  for (const r of ['RETAINED_SCHEDULE_REREQUESTED', 'RETAINED_SCHEDULE_WORKER_LOST', 'RETAINED_SCHEDULE_SUPERSEDED']) expect(CODE).toContain(r)
  expect(CODE.match(/svc_pilot_submit_nonce\(/g).length).toBe(1)
  expect(CODE).not.toMatch(/https?:\/\/|delete from|drop |cron\.schedule|rollup_targets|update catalogue|firecrawl/i)
  const fx = fs.readFileSync('tests/fixtures/s1995/fee-schedule-lost-response-retry-sql-test.sql', 'utf8')
  for (let n = 1; n <= 5; n++) expect(fx).toContain(`'PASS ${n} `)
})
