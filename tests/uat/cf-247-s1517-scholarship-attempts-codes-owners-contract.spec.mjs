// Guards: CF-247 s1517 (Platform Admin 1 Dec 2026 21:27 AEDT, DW-33 items 1 and 6): scholarship candidates whose attempts the s1500 fault used up
// are due again (outage window only); spend holds (waiting_scraper, credits_refused) carry their own codes and the Platform Admin as owner;
// every integration issue in needs_release or needs_decision has a remediation owner and a next action.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210170000_cf247_s1517_scholarship_attempts_spend_hold_codes_issue_owners.sql', 'utf8')

test('only candidates leased inside the outage get their attempts back, and the change is logged', () => {
  expect(SQL).toContain("leased_until >= '2026-12-01 00:10:00+00' and leased_until < '2026-12-01 10:00:00+00';  -- fixed: the s1500 outage window")
  expect(SQL).toContain("set attempts = 0, leased_until = null, next_read_at = now()")
  expect(SQL).toContain("'scholarships', 'attempts_restored'")
})

test('spend holds are coded apart from stalled lanes; active issues get an owner without touching controller fields', () => {
  expect(SQL).toContain("array['WAITING_SCRAPER'")
  expect(SQL).toContain("array['CREDITS_REFUSED'")
  expect(SQL).toContain("new.remediation_owner := 'engineering';")
  expect(SQL).toContain("new.remediation_owner := 'platform_admin';")
  expect(SQL).toContain('create or replace trigger integration_issue_owner before insert or update on pipeline.integration_issues')
  const trg = SQL.slice(SQL.indexOf('create or replace function security.integration_issue_owner_v1'), SQL.indexOf('comment on function security.integration_issue_owner_v1'))
  expect(trg).not.toMatch(/new\.(ops_state|next_action_at|diagnosis|remedy_code|remedy_attempts|status)\s*:=/)
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
})
