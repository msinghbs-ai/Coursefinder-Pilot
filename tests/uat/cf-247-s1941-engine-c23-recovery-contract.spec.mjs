// Guards: Engine-C23-Recovery (Platform Admin APPROVAL 2 by name, 13 Dec 2026): C2 timeout-aware scheduling; C23 read-back checks bounded by time, rows and batches, checkpointed per row, resumable, rotating, idempotent, one consumer read per course, no batch receipt before every row is checked, counts and clearance; no D74 build-key move
// CF-247 s1941. supabase/migrations/20261216232000_cf247_s1941_engine_c23_recovery.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216232000_cf247_s1941_engine_c23_recovery.sql', 'utf8')
const outside = s.replace(/\$f\$[\s\S]*?\$f\$/g, '').replace(/\$e\$[\s\S]*?\$e\$/g, '').replace(/\$edit\$[\s\S]*?\$edit\$/g, '').replace(/\$guard\$[\s\S]*?\$guard\$/g, '').replace(/\$t\$[\s\S]*?\$t\$/g, '')

test('every live body it edits or reads is md5-checked first', () => {
  for (const md of ['fa1fbdb68dc5b823adfdf131382848eb', '3bc794a3fb8a4ac3cb4080fc8dec98c4', '4873bfcf1a7eb44daae3f70634a28716', '1f42255bd794a69c5e7cc2d4af83985f',
    'b240ba6d157257b535ebd448ac9ffa78', '43b51bbbbc774483b0e305416ffc98ad', '09044fb7a009118ff70cd126b5848771']) expect(s).toContain(`'${md}'`)
  expect(s).toContain("not found exactly once")
})

test('C2: the scheduler defers a target that does not fit what the statement limit leaves', () => {
  expect(s).toContain('create or replace function security.run_remaining_seconds_v1()')
  expect(s).toContain("extract(epoch from clock_timestamp() - statement_timestamp())")
  expect(s).toContain('or (v_left is not null and v_left - v_guard < v_r.exp_ms / 1000.0)) then')
  expect(s).toContain("security.rollup_tick_v1()")
  expect(s).toContain("security.rollup_tick_group_v1(text)")
  expect(s).toContain("'rollup.timeout_margin_seconds'")
})

test('the run is bounded by time, rows and batches, with limits as settings (G2)', () => {
  expect(s).toContain("'d74.c23_budget_seconds'")
  expect(s).toContain("'d74.c23_rows_per_run'")
  expect(s).toContain("security.pipeline_num_v1('d74.c23_batches_per_run', 50)")
  expect(s).toContain("least(v_budget, coalesce(v_left - v_margin, v_budget))")
  expect(s).not.toMatch(/'d74\.c23_batches_per_run',\s*'[^']*',[^)]*to_jsonb/)  // the Platform Admin's existing setting is not changed
})

test('rows are checkpointed, a batch passes only when every row has a current check, rows run in their own subtransaction', () => {
  expect(s).toContain('create table if not exists pipeline.c23_row_checks')
  expect(s).toContain('primary key (batch_id, receipt_id)')
  expect(s).toContain('on conflict (batch_id, receipt_id) do update')
  expect(s).toContain('if v_done = v_total then')
  expect(s).toContain('exception when query_canceled then')
  expect(s).toContain("pg_try_advisory_xact_lock(hashtext('d74-c23-record'))")
  expect(s).toContain('(p.last_progress_at is null) desc, p.last_progress_at')
  expect(s).toContain('exit when v_halt;')
})

test('one consumer read per course; the read-back rules are the originals\'', () => {
  expect(s).toContain("public.website_v3_course(p_code, 'IN')")
  expect(s).toContain('public.zoho_v3_course(p_code)')
  expect(s).toContain("not (v_cache ? v_code)")
  expect(s).toContain("when not v_web then 'website_v3_missing' else 'zoho_v3_missing' end")
})

test('no D74 function is created or changed, nothing is dropped, governance lines present', () => {
  expect(s).not.toMatch(/create\s+or\s+replace\s+function\s+security\.d74_/i)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
  expect(outside).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  for (const t of ['c23_row_checks', 'c23_batch_progress', 'c23_runs']) expect(s).toContain(`comment on table pipeline.${t} `)
  expect(s).toContain("call_sql = 'select security.c23_record_v2()'")
  expect(s).toContain("('function', 'security.d74_c23_record_v1'")
})
