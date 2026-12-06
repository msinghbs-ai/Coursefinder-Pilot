// Guards: COORD-285 reads the C23 result set and recovers paused validate runs through the normal workflow dispatcher.
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
const migration = readFileSync(new URL('../../supabase/migrations/20261213134500_cf247_s1712_workflow_validate_recovery.sql', import.meta.url), 'utf8')
test('C23 aggregates every verdict and preserves cycle provenance', () => {
  expect(migration).toContain('from security.mdg_cycle_c23_readback_v1(v_cycle) x group by x.domain,x.read_back')
  expect(migration).not.toContain('a := security.mdg_cycle_c23_readback_v1')
  expect(migration).toContain("'by_domain_and_readback'")
})
test('held stage errors open a scoped hard flag and a pinned D68 stall roadblock', () => {
  for (const expected of ['workflow.stage_error_minutes', 'for update of u skip locked', 'security.flag_raise_v1', 'security.engine_gap_open_v1', 'pipeline.brain_gap_progress', 'perform security.workflow_stage_error_watch_v1()']) expect(migration).toContain(expected)
  expect(migration).toContain("c.report#>'{c23,passed}'='true'::jsonb")
})
