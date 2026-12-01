// Guards: CF-247 s1516 (Platform Admin 1 Dec 2026 20:59 AEDT, "No Silent Cron Success" and search_refresh_signals): every reported worker run
// that fails, times out, holds for budget or leases nothing while work is due carries a gate code, a next action and an owner; queued search
// refresh signals reach the scoped refresh queue, bounded, through the existing per-minute job.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210160000_cf247_s1516_outcome_gate_codes_and_search_signal_bridge.sql', 'utf8')

test('the ledger codes every failing run with a next action and an owner, from one shared rule', () => {
  for (const c of ['SQL_57014_TIMEOUT', 'SQL_55P03_LOCK_TIMEOUT', 'SQL_ERROR', 'WORKER_FAILED', 'BUDGET_HELD', 'PARTIAL_FAILURE', 'ZERO_WORK_ERROR']) expect(SQL).toContain(`'${c}'`)
  expect(SQL).toContain('alter table pipeline.mode_outcome_ledger add column if not exists gate_code text;')
  expect(SQL).toContain('create or replace trigger mode_outcome_classify before insert on pipeline.mode_outcome_ledger')
  expect(SQL).toContain('security.mode_outcome_code_v1(new.status, new.outcome, new.failed, new.detail->>\'error\', new.hold_reason)')
  expect(SQL).toContain("status >= 500 and gate_code is null) > 0 then raise exception 'post-check: a failed run has no gate code'")
})

test('signals are handed to the scoped refresh queue in bounded batches by the existing job, never by a new one', () => {
  expect(SQL).toContain("security.pipeline_num_v1('search.signal_bridge_max_open', 2000)")
  expect(SQL).toContain("'batch.search_signal_bridge'")
  expect(SQL).toContain('search.course_refresh_request_v1(v_courses')
  expect(SQL).toContain("set status = 'completed', completed_at = now() where id = any (v_ids) and status = 'queued'")
  expect(SQL).toContain("select cron.alter_job((select j.jobid from cron.job j where j.jobname = 'search-course-refresh')")
  expect(SQL).not.toMatch(/cron\.schedule\(|cron\.unschedule/)
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b/i)
  expect(SQL).toMatch(/^-- Replaces: /m)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
})
