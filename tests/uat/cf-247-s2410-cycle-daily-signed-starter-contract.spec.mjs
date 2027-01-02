// Guards: CF-247 s2410 CycleDaily-SignedStarter (PA-2027-01-02-2216; DELIVERY-CONTRACT.md section 5, engine test 3): the daily start signs as the account its setting names; without one of the right role nothing starts and the fault is named; the reading's own rank rule stays.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2410_cycle_daily_signed_starter.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2410_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')

test('the run carries the account of the setting, and only one with the role', () => {
  expect(code).toContain('a := security.cycle_look_start_v1(x.id, null, null, v_actor, c_reason);$b$')
  expect(code).toContain('coalesce(q.access_rank, q.rank) >= 4'); expect(code).toContain('ur.expires_at is null or ur.expires_at > now()')
  expect(code.indexOf('NO_SIGNED_STARTER')).toBeLessThan(code.indexOf('security.cycle_look_start_v1(x.id, null, null, v_actor'))
})

test('ships empty and names no account', () => {
  expect(code).toMatch(/'cycle\.daily_actor'[\s\S]{0,700}'""'::jsonb/)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
})

test('only the daily start changes; nothing goes, no job', () => {
  expect(sql).toContain('is not found exactly once'); expect(sql).toContain('is not the version this file stands on')
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger|column)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)|admin_ondemand_run_v1\(/i)
  expect(sql).toMatch(/^-- Replaces: security\.cycle_daily_tick_v1/m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('the database proof covers every part', () => {
  const t = fs.readFileSync('supabase/tests/s2410_cycle_daily_signed_starter.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', 'CF-DBTEST-PASSED s2410']) expect(t).toContain(k)
})
