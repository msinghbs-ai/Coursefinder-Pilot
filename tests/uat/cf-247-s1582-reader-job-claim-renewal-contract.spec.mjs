// Guards: CF-247 s1582 (DR-1 finding, 3 Dec 2026): a live reader container job hands its slot to a fresh claim before the claim's maximum lifetime
// instead of being stopped at 30 minutes; a lapsed lease (heartbeats stopped) and the kill switch still stop it.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213046000_cf247_s1582_reader_job_claim_renewal.sql', 'utf8')

test('a capped lease is renewed by a fresh claim; a stale claim and the kill switch still stop the job', () => {
  expect(M).toContain("'e791f478d707c35e6410b6ee357f3327'")
  expect(M).toContain("if not coalesce((h->>'ok')::boolean, false) then v_stop := true;")
  expect(M).toContain("(h->>'lease_until')::timestamptz < clock_timestamp() + make_interval(secs => v_lease - 1)")
  expect(M).toContain("security.mdg_resource_settle_v1(v_key, (j.claim->>'claim_id')::uuid, (j.claim->>'generation')::bigint, 'done', false)")
  expect(M).toContain("claim_renewals = claim_renewals + 1")
  expect(M).toContain("v_stop := security.pipeline_num_v1('cloudflare_reader.on', 0) < 1;")
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
