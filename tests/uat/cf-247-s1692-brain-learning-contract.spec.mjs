// Guards: CF-247 s1692 (D68) weekly playbook ranking uses settled attempts and preserves active versions, and learning reads the E3 evidence cohort.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213127000_cf247_s1692_brain_learning.sql', 'utf8')

test('ranks only measured steps and keeps playbook adoption separate', () => {
  expect(sql).toContain("a.at>=period_start and a.at<period_end")
  expect(sql).toContain("having count(*)>=min_attempts")
  expect(sql).toContain('greatest(m.actual_usd/m.n,cost_floor)')
  expect(sql).toContain('s.scored_positions[')
  expect(sql).toContain('on conflict (week_start,class_key,version,position) do nothing')
  expect(sql).not.toMatch(/update pipeline\.brain_playbooks\b/i)
})

test('keeps roadblock evidence in the governed E3 learning path', () => {
  expect(sql).toContain('from pipeline.lesson_rule_proposals p')
  expect(sql).toContain('p.reason_code=any(c.lesson_reason_codes)')
  expect(sql).toContain('fee_schedule_source_missing')
  expect(sql).toContain('qualification_dispatch_blocked')
  expect(sql).toContain('auth.uid() is null or coalesce(security.current_role_rank(),0)<6')
})
