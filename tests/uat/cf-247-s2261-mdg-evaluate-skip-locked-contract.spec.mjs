// Guards: CF-247 s2261 MDG-EvaluateSkipLocked (COORD-S1 release 430 §2): the evaluate tick takes admitted cycles "for update skip locked", so it never waits on a cycle the workflow dispatcher holds; nothing else in it changes.
// Source contract on the migration (no database). Database proof: supabase/tests/s2261_mdg_evaluate_skip_locked.sql (rolled back) and tests/fixtures/s2261/two-sessions.sh (local, two sessions).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const sql = fs.readFileSync('supabase/migrations/20261217229859_cf247_s2261_mdg_evaluate_skip_locked.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const fn = sql.match(/CREATE OR REPLACE FUNCTION security\.mdg_evaluate_tick_v1\(\)[\s\S]*?AS \$function\$([\s\S]*?)\$function\$/)[1]
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')

test('housekeeping: one function replaced after its live md5 is checked; nothing dropped, deleted or temporary; no schedule or setting; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: the waiting read of admitted cycles inside security\.mdg_evaluate_tick_v1$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body.match(/create or replace function/gi)).toHaveLength(1)
  expect(body).not.toMatch(/create\s+(temp|table|index|view|trigger)|alter\s+table|\bdelete\s+from\b|\bdrop\s+|\btruncate\b/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.(schedule|unschedule|alter_job)|platform_toolset_settings/)
})

test('the admitted cycles are taken with skip locked, oldest first; with that put back the body is the live definition', () => {
  const LOOP = "for r in select y.id from pipeline.mdg_cycles y where y.state = 'admitted' order by y.started_at for update skip locked loop"
  expect(fn.split(LOOP)).toHaveLength(2)
  const live = fn.replace(/  -- CF-247 s2261 [^\n]*\n/, '').replace(' for update skip locked loop', ' loop')
  expect(body.slice(body.indexOf('$pre$'), body.lastIndexOf('$pre$'))).toContain(md5(live))
  expect(body.slice(body.indexOf('$post$'))).toContain(md5(fn))
})

test('both proofs are held: one session on live data, rolled back; two sessions locally', () => {
  const dbt = fs.readFileSync('supabase/tests/s2261_mdg_evaluate_skip_locked.sql', 'utf8')
  expect(dbt).toMatch(/raise exception 'CF-DBTEST-PASSED s2261/)
  expect(dbt).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
  const two = fs.readFileSync('tests/fixtures/s2261/two-sessions.sh', 'utf8')
  expect(two).toContain('for update; select pg_sleep')
  expect(two).not.toMatch(/supabase\.co|SUPABASE_/)
})
