// Guards: CF-247 s1380 (S1-Build; PC-20261129-PARALLEL-RESET, Platform Admin 29 Nov 2026 "New settle function"): a scholarship AI queue item whose lease expired on its last attempt is closed as failed by the existing job scholarship-ai-extract, never left leased; no paid call is repeated and no job, table or setting is added.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261201180000_cf247_s1380_scholarship_ai_lease_settle.sql', 'utf8')

test('s1380: an expired lease on its last attempt is closed as failed with its reason', () => {
  expect(sql).toContain('create or replace function security.scholarship_ai_lease_settle_v1() returns integer')
  expect(sql).toContain("set state = 'failed', done_at = now(), leased_until = null, skip_reason = 'lease expired after the last attempt'")
  expect(sql).toContain("where q.state = 'leased' and q.leased_until < now()")
  expect(sql).toMatch(/and q\.attempts >= 3;\s+-- fixed: /)
  expect(sql).toContain("'ai_lease_settle'")
  expect(sql).toContain('revoke all on function security.scholarship_ai_lease_settle_v1() from public, anon, authenticated;')
})

test('s1380: the existing job calls it before it fires; the claim and the fire function are not changed', () => {
  expect(sql).toContain("$c$select security.scholarship_ai_lease_settle_v1(), security.scholarship_ai_fire_v1() where security.quiet_hours_open_v1('scholarship-ai-extract')$c$")
  expect(sql).toContain('perform cron.alter_job(v_id, command => v_new);')
  expect(sql).toContain("is not the expected one")
  expect(sql).toContain('already applied')
  expect(sql).not.toMatch(/function public\.svc_scholarship_ai_next|function security\.scholarship_ai_fire_v1/i)
})

test('s1380: guarded; no table, new job, setting or data deletion', () => {
  expect(sql).toContain('security.consumer_api_check_v1()')
  expect(sql).toContain('manual locks changed')
  expect(sql).toContain('active job count changed')
  expect(sql).toMatch(/^-- Replaces: /m)
  expect(sql).toMatch(/^-- Retires: nothing\./m)
  expect(sql).not.toMatch(/create table|alter table|cron\.schedule|platform_toolset_settings/i)
  expect(sql).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
