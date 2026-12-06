// Guards: CF-247 s1684 (D62 E3, COORD-237) only a signed Platform Admin can approve a batch and route an evidenced fix into governed configuration.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213116000_cf247_s1684_rule_batch_approval.sql', 'utf8')
test('batch decisions recheck evidence and use the existing setting, recovery and D56 contracts', () => {
  expect(migration).toContain('auth.uid() is null or coalesce(security.current_role_rank(),0) < 6')
  expect(migration).toContain("where job_id=p_job and id=(choice->>'id')::bigint for update")
  expect(migration).toContain('candidate no longer qualifies')
  expect(migration).toContain('security.mapping_module_activate_service_v1(subject,')
  expect(migration).toContain("public.admin_toolsets_write('setting',")
  expect(migration).toContain("rr.action_kind is distinct from spec->>'action_kind'")
  expect(migration).not.toMatch(/(?:insert into|update) catalogue\./i)
})
test('Task manager offers explicit decisions and displays the receipt evidence', () => {
  const page = fs.readFileSync('src/LessonRuleBatch.jsx','utf8')
  expect(page).toContain("p_decisions: decisions, p_reason: reason.trim()")
  expect(page).toContain('Leave pending')
  expect(page).toContain('receipt')
  expect(fs.readFileSync('src/AdminTasks.jsx','utf8')).toContain('rank>=6 && <LessonRuleBatch')
})
