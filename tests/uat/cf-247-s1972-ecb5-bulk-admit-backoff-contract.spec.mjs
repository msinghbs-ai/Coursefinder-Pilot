// Guards: CF-247 s1972 Engine-ContainerExecutionBoundary slice ECB-5 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 14:37 correction; COORD-S1 #3304: "re-check backoff ONLY"): a parked proved row is re-checked every bulk_admit.recheck_minutes for its first bulk_admit.backoff_after_checks checks, then the wait doubles up to bulk_admit.recheck_max_minutes; nothing is re-proved, withdrawn or written differently
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217172100_cf247_s1972_ecb5_bulk_admit_recheck_backoff.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('ECB-5: re-check backoff only, guarded on the reviewed body, settings for every number; no re-proof, no write path, no cron', () => {
  expect(MIG).toContain("<> 'd3445a007e0beb5ec85fed088efb2344' then raise exception")
  expect(MIG).toContain("security.pipeline_num_v1('bulk_admit.recheck_minutes', 30) * power(2, least(20, greatest(0, (s.checks - 1) / greatest(security.pipeline_num_v1('bulk_admit.backoff_after_checks', 10)::integer, 1))))::numeric)::integer))")
  expect(MIG).toContain("least(security.pipeline_num_v1('bulk_admit.recheck_max_minutes', 1440),")
  expect(MIG).toMatch(/'bulk_admit\.backoff_after_checks', [\s\S]*'number', to_jsonb\(10\), 1, 1000, 'checks'/)
  expect(MIG).toMatch(/'bulk_admit\.recheck_max_minutes', [\s\S]*'number', to_jsonb\(1440\), 30, 10080, 'minutes'/)
  expect(CODE).not.toMatch(/reprove|re_prove|d74_proof_prove|delete |drop |cron\.schedule|insert into pipeline\.(d74|bulk_admit_skipped)/i)
})
