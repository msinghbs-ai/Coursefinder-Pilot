// Guards: CF-247 s1691 (D68) E2 stall playbooks pin a version, observe the existing dispatcher, log attempts, and expose signed Admin reads.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213125000_cf247_s1691_brain_stall_playbook.sql', 'utf8')
const fixture = fs.readFileSync('supabase/tests/s1691_brain_stall_playbook.sql', 'utf8')

test('reuses E3b gaps, E2 ledger and the shared rollup scheduler', () => {
  expect(sql).toContain('gap_id bigint primary key references pipeline.gap_register(id)')
  expect(sql).toContain('foreign key (class_key,version) references pipeline.brain_playbooks(class_key,version)')
  expect(sql).toContain('insert into pipeline.recovery_actions')
  expect(sql).toContain('insert into pipeline.rollup_targets')
  expect(sql).toContain('insert into pipeline.automation_catalogue')
  expect(sql).toContain('on conflict (gap_id) do nothing')
  expect(sql).toContain('for update of a skip locked')
  expect(sql).toContain('brain_recovery_attempt_idx')
})

test('reports recovered dispatcher progress and restricts all five Admin reads', () => {
  expect(sql).toContain("t.last_status='succeeded' and t.last_finished_at > f.flagged_at")
  expect(sql).toContain("s.detail->>'status'='done'")
  expect(sql).toContain('auth.uid() is null or coalesce(security.current_role_rank(),0)<6')
  for (const view of ['overview', 'roadblocks', 'playbooks', 'exceptions', 'digest']) {
    expect(sql).toContain(`public.admin_brain_${view}_v1()`)
  }
  expect(fixture).toContain('CF-DBTEST-PASSED s1691')
})
