// Guards: CF-247 s1695 (D68) draft playbooks preserve required action order and remain inactive.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213133000_cf247_s1695_brain_playbook_seeds.sql', 'utf8')

test('seeds draft playbooks and resolves step toolsets from approved action routes', () => {
  expect(sql).toContain('select class_key,1,false')
  expect(sql).toContain('end,s.success_test,s.max_attempts,false')
  expect(sql).toContain('join pipeline.brain_action_routes r using (action_kind)')
  expect(sql).toContain("'registration_row','exact_schedule_source_qualified'")
  expect(sql).toContain("'spend_cap_reached',1,'budget_window_read','next_budget_window_available'")
})

test('requires C77 agreement before fee registration and uses official alternatives after a challenge', () => {
  expect(sql).toContain("'fee_schedule_source_missing',1,'schedule_preview'")
  expect(sql).toContain("'fee_schedule_source_missing',2,'schedule_basis_check','basis_aware_agreement_at_least_095'")
  expect(sql).toContain("'fee_schedule_source_missing',3,'registration_row'")
  expect(sql).toContain("'fee_schedule_source_missing',4,'schedule_apply'")
  expect([...sql.matchAll(/\('challenge_page',\d,'([^']+)'/g)].map(match => match[1])).toEqual([
    'stored_read', 'official_source_lookup', 'official_structured_read',
  ])
})
