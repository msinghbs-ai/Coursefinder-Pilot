// Guards: CF-247 s1519 (SS-Programme-Control PC-20261201-2150 and 2200, DW-33.2): the worker ledger's gate_code, next_action and
// remediation_owner follow the row's final state (the trigger runs on insert and on the reporter's update), and every active integration
// issue has an owner and a next action.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210190000_cf247_s1519_outcome_codes_on_final_state.sql', 'utf8')

test('the trigger recomputes on the update that writes outcome and hold, and rows since s1516 are recomputed', () => {
  expect(SQL).toContain('create or replace trigger mode_outcome_classify before insert or update of status, outcome, failed, detail, hold_reason on pipeline.mode_outcome_ledger')
  expect(SQL).toContain('new.gate_code := c[1]; new.next_action := c[2]; new.remediation_owner := c[3];')
  expect(SQL).toContain("(t.tgtype & 16) = 16")
  expect(SQL).toContain("md5(d) <> 'c0ff92eb36e2a08ac3142e0b21c550de'")
})

test('an owner or next action already recorded is never replaced; nothing is dropped', () => {
  const fn = SQL.slice(SQL.indexOf('create or replace function security.integration_issue_owner_v1'), SQL.indexOf('comment on function security.integration_issue_owner_v1'))
  expect(fn).toContain('if new.remediation_owner is null then')
  expect(fn).toContain("if coalesce(new.remediation_evidence->>'next_action', '') = '' then")
  expect(fn).not.toMatch(/new\.(ops_state|next_action_at|diagnosis|remedy_code|remedy_attempts|status)\s*:=/)
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
})
