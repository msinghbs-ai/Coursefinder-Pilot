// Guards: CF-247 s1680 (D62 resilient; COORD-20261206-226, -229; DEVC-20261206-063): engine release E2: one reconciler (rollup target) applies recovery rules (stale consumer refresh, dead-man flags for jobs, runs and stages, release-record verifier) inside a time budget, keeps every action, and retires mdg-daily-cycle once the set number of universities have run end to end
// CF-247 s1680. supabase/migrations/20261213112000_cf247_s1680_engine_e2_reconciler.sql
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213112000_cf247_s1680_engine_e2_reconciler.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1680/e2-tests.sql', 'utf8')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')

test('five recovery rules as rows, the DEVC-063 rule first, with its two settings (G2)', () => {
  for (const k of ['validator_consumer_stale_refresh', 'rollup_target_overdue', 'workflow_run_overdue', 'workflow_stage_too_old', 'release_record_mismatch']) expect(M).toContain(`('${k}', `)
  for (const k of ['reconciler.consumer_refresh_max_per_tick', 'reconciler.consumer_refresh_min_age_minutes', 'reconciler.tick_seconds_max', 'reconciler.run_overdue_minutes', 'workflow.retire_daily_cycle_after_universities']) expect(M).toContain(`('pipeline', '${k}', `)
  expect(M).toContain("perform search.course_refresh_request_v1(v_ids, 'reconciler:validator_consumer_stale_refresh');")
  expect(M).toContain("'consumer_not_rebuilt_after_refresh'")
})

test('one reconciler as a rollup target (no cron job), time-budgeted, every action kept', () => {
  expect(M).toContain(`'select security.reconciler_tick_v1()', '${md5('select security.reconciler_tick_v1()')}', '3-59/5 * * * *'`)
  expect(M).not.toMatch(/cron\.schedule/)
  expect(M).toContain("exit when extract(epoch from clock_timestamp() - t0) >= v_max;")
  expect(M).toContain('create table if not exists pipeline.recovery_actions (')
  expect(M).toContain('create table if not exists pipeline.release_records (')
  expect(M).toContain("alter table pipeline.rollup_targets add column if not exists max_age interval;")
})

test('mdg-daily-cycle retires by condition, with its reason and a retiring register row; nothing dropped', () => {
  expect(M).toContain("update pipeline.platform_toolset_settings set value = to_jsonb(0), updated_at = now(),")
  expect(M).toContain("'retiring', 'workflow-dispatch', 's1644'")
  expect(M).toContain("not like '66de614c%'")
  const code = M.replace(/\$(function|pre)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(CASES).toMatch(/^-- CF-247 s1680 executed cases\. Runs only inside a rolled-back rehearsal/)
})
