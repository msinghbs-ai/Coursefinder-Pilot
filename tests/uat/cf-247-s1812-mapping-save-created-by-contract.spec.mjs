// Guards: CF-247 s1812 (COORD-20261208-427 item 15): a mapping save records its real writer in created_by (cf.actor set in the transaction, else the signed-in email, else service_role, else the database role and client), never the column default 'S1-Build'.
// CF-247 s1812. supabase/migrations/20261213246300_cf247_s1812_mapping_save_created_by.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213246300_cf247_s1812_mapping_save_created_by.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: one guarded in-place edit, nothing dropped or deleted, register row', () => {
  expect(M).toMatch(/^-- Replaces: security\.uni_adapter_mapping_save_v1 as live on 8 Dec 2026 \(body md5 c2cbdddadc2481ac135b910425b43e49\)\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> 'c2cbdddadc2481ac135b910425b43e49' then")
  expect(body).toContain("raise exception 'post-check: the s1812 edit is not in the live body';")
  expect(body).toContain("('function', 'security.session_actor_v1', 'Platform', 'Enrichment',")
})

test('the writer is named in order: cf.actor, signed-in email, service_role, database role and client; never a lane it cannot know', () => {
  expect(body).toContain("nullif(left(btrim(current_setting('cf.actor', true)), 80), '')")
  expect(body).toContain('(select u.email::text from auth.users u where u.id = auth.uid())')
  expect(body).toContain("case when coalesce(auth.role(), '') = 'service_role' then 'service_role' end")
  expect(body).toContain("session_user::text || coalesce(' (' || nullif(current_setting('application_name', true), '') || ')', '')")
  expect(body).toContain("reason, source_ref, qualified_at, created_by)")
  expect(body).toContain("case when p_state = 'qualified' then now() end, security.session_actor_v1());")
  expect(body).not.toMatch(/'S1-Build'/)
  expect(body).toContain('revoke all on function security.session_actor_v1() from public, anon;')
})
