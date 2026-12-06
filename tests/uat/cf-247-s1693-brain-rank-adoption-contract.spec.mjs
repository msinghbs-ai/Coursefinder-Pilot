// Guards: CF-247 s1693 (D68) a weekly recommendation creates a new playbook version only through the existing signed, audited E3 decision.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213129000_cf247_s1693_brain_rank_adoption.sql', 'utf8')

test('keeps adoption behind the existing E3 evidence and audit', () => {
  expect(sql).toContain("pg_get_functiondef('public.admin_lesson_rule_batch_v1(uuid,jsonb,text)'::regprocedure)")
  expect(sql).toContain("when 'brain_playbook' then")
  expect(sql).toContain("item.candidate_key->>'reason_code'")
  expect(sql).toContain('p_candidate_reason=any(c.lesson_reason_codes)')
  expect(sql).toContain('from public,anon,authenticated,service_role')
})

test('retains older playbooks and refuses stale recommendations', () => {
  expect(sql).toContain('active_version is distinct from p_version')
  expect(sql).toContain('select max(w.week_start)')
  expect(sql).toContain('insert into pipeline.brain_playbook_steps')
  expect(sql).toContain('coalesce(w.recommended_position,s.position)')
  expect(sql).not.toMatch(/update pipeline\.brain_playbook_steps/i)
})
