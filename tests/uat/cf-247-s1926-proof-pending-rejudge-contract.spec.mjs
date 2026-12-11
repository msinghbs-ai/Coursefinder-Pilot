// Guards: job-fields left at PROOF_CHECKPOINT_PENDING are judged again on their own schedule, proof complete first and oldest first, through the D74 ticks' own steps, without moving the D74 build key (Platform Admin approvals 11 Dec 2026 23:06/23:07 item 2; COORD-S1 12 Dec 07:05)
// CF-247 s1926. supabase/migrations/20261216120000_cf247_s1926_proof_pending_rejudge.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216120000_cf247_s1926_proof_pending_rejudge.sql', 'utf8')

test('pending job-fields judged again through the D74 steps, ready first then oldest', () => {
  expect(s).toContain("j.outcome = 'busy' and j.reason = 'PROOF_CHECKPOINT_PENDING'")
  expect(s).toContain('security.d74_proof_ready_v1(j.provider_id, j.job_id, j.field, j.reporting_year) ready')
  expect(s).toContain('order by 5 desc, j.last_judged_at')
  expect(s).toContain('security.d74_job_batches_v1(w.provider_id, w.job_id, w.field, v_year,')
  expect(s).toContain('security.d74_job_judged_v1(w.provider_id, w.job_id, w.field, v_year, v_res, security.d74_job_inputs_key_v1(')
  expect(s).toContain("'VALIDATOR_QUALIFICATION_REQUIRED'")
  expect(s).toContain('security.engine_pick_ok_v1(j.provider_id)')
})

test('the D74 build key does not move: no security.d74_ function is created or replaced', () => {
  expect(s).not.toMatch(/create\s+or\s+replace\s+function\s+security\.d74_/i)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
