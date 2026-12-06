// Guards: D74 D-3 requires two consecutive same-stage, same-reason refusals to park one workflow scope and open one typed brain gap.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213145000_cf247_s1732_workflow_refusal_parks.sql', 'utf8')

test('parks only the same scoped stage and refusal reason', () => {
  expect(migration).toContain('u.scope_id is not distinct from run.scope_id')
  expect(migration).toContain("s.detail->>'seq'=p_seq::text")
  expect(migration).toContain("(r.detail->>'reason') is not distinct from p_reason")
  expect(migration).toContain("security.pipeline_num_v1('workflow.same_refusal_attempts',2)")
  expect(migration).toContain("state='refused',ended_at=coalesce")
})

test('opens a governed gap once and skips only identical parked requalification inputs', () => {
  expect(migration).toContain('security.engine_gap_open_v1')
  expect(migration).toContain('on conflict(gap_id) do nothing')
  expect(migration).toContain("gap.state='open'")
  expect(migration).toContain('parked.input_sha256=security.workflow_requalify_input_sha_v1')
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
