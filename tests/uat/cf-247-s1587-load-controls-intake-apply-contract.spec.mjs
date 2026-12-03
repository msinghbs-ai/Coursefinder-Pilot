// Guards: Platform Admin 3 Dec 2026 11:05 (P0 INCIDENT 20261203-1014): the re-capture is capped per run, its reads are staggered (from 30 a minute), every run skips while the database load gate is red, no rehearsal runs during bulk work, the pages due at once are re-spread, and intake-dates-apply is registered with its one-statement command
// CF-247 s1587 (combines #1892 s1560 and #1893 s1561, consolidated handover 3 Dec 21:10). supabase/migrations/20261213050000_cf247_s1587_load_controls_intake_apply.sql, scripts/ci/load-gate.sh, .github/workflows/db-migration-dry-run.yml
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213050000_cf247_s1587_load_controls_intake_apply.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')
const W = fs.readFileSync('.github/workflows/db-migration-dry-run.yml', 'utf8')
const G = fs.readFileSync('scripts/ci/load-gate.sh', 'utf8')

test('cap per run, staggered reads and queue limit are settings with labels and ranges', () => {
  expect(code).toContain("('pipeline', 'reread.pages_per_run', 'Re-capture: pages marked a run',")
  expect(code).toContain("'number', to_jsonb(30), 'pages a minute', 1, 300")
  expect(code).toContain("('pipeline', 'reread.max_queue_minutes',")
  expect(code).toContain("next_read_at = v_slot + make_interval(secs => ((n.rn - 1) * 60.0 / v_rate)::double precision)")
  expect(code).toContain("return jsonb_build_object('request_id', r.id, 'held', 'queue_full', 'next_slot_at', v_slot);")
})

test('a red load gate holds the re-capture and the page reads, and is recorded', () => {
  expect(code).toContain("create or replace function security.load_gate_v1(p_for text default 'job') returns jsonb")
  for (const k of ['load_gate.on', 'load_gate.max_connection_share', 'load_gate.max_lock_waits', 'load_gate.long_statement_seconds', 'load_gate.max_long_statements']) expect(code).toContain(`'${k}'`)
  expect(code).toContain("insert into pipeline.load_gate_holds(job, gate) values ('university-reread-requests', v_gate);")
  expect(code).toContain("insert into pipeline.load_gate_holds(job, gate) values ('course-page-read', v);")
  expect(code).toContain('comment on table pipeline.load_gate_holds is')
})

test('no rehearsal during bulk work; pull request dry runs check the load', () => {
  expect(code).toContain("if p_for = 'rehearsal' then")
  expect(code).toContain("where q.status in ('waiting', 'sending')")
  expect(code).toContain("c.jobname = 'university-reread-requests' and c.active")
  expect(W).toContain('if scripts/ci/load-gate.sh rehearsal; then echo "go=1"')
  expect(W).toContain("if: steps.turn.outputs.go == '1' && steps.gate.outputs.go == '1'")
  expect(W).toContain('if ! scripts/ci/load-gate.sh job; then')
  expect(G).toContain("select security.load_gate_v1('$FOR') as g")
})

test('replaced definitions are md5-guarded and kept for rollback; the due pages are re-spread; the apply command is registered with its md5', () => {
  expect(code).toContain("if md5(d) <> 'cc2dd5b727916db4cef99e3d0146b63c' then")
  expect(code).toContain("if md5(e) <> '2ac1114dd4a5da99d8ddb742f7d0c1be' then")
  expect(code).toContain("insert into pipeline.function_rollbacks(change, fn, md5, definition) values ('s1587', 'security.university_reread_process_v1()', md5(d), d);")
  expect(code).toContain("row_number() over (order by d.recap, d.upos nulls first, d.course_id) rn from due d")
  expect(code).toContain("set call_md5 = md5($c$select security.intake_dates_apply_run_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int)$c$),")
  expect(M).toMatch(/^-- Rollback \(in order\):/m)
})

test('nothing dropped or deleted; no new cron', () => {
  expect(code).not.toMatch(/\bdrop\b|delete from|truncate|cron\.schedule/i)
})
