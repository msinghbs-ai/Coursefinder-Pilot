// Guards: CF-247 s2077 Engine-RunFailsOnAllMissingReceipts (Platform Admin approval by name, 20 Dec 2026 about 12:25 AEDT; COORD-S1 releases 63 and 66):
// a controller cycle whose reads returned no ok result (every item missing, failed or refused, or cohort keys with no job) is held as
// HELD:NO_READ_RESULT with C23 not passed, and the run's admit stage answers held so the run closes failed; guarded edits; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190900_cf247_s2077_engine_run_fails_on_all_missing_receipts.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2077_engine_run_fails_on_all_missing_receipts.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('the live bodies are edited where they were read, each edit point once', () => {
  expect(MIG).toContain("pg_temp.cf_edit_def('security.mdg_cycle_admit_v1(uuid)'::regprocedure, '2fbf13c9ef2743f5f9afb511749af873'")
  expect(MIG).toContain("pg_temp.cf_edit_def('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure, '18ab9ae4ae692582d9dd18e584611efe'")
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('a cycle with no ok result is held, C23 does not pass and nothing is admitted', () => {
  expect(code).toContain("if coalesce((v_rc->>'results_ok')::int, 0) = 0 and (coalesce((v_rc->>'items')::int, 0) > 0 or v_keys > 0) then")
  expect(code).toContain("v_stop := 'HELD:NO_READ_RESULT (")
  expect(code).toContain("'passed', false, 'failed', 'NO_READ_RESULT'")
  expect(code).toContain("update pipeline.mdg_cycles set state = 'held', report = report || jsonb_build_object('c23', v_c23, 'stop', v_stop) where id = p_cycle;")
})

test('the admit stage answers held for that cycle, so the run closes failed', () => {
  expect(code).toContain("elsif v_state = 'held' and (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle) like 'HELD:NO_READ_RESULT%' then")
  expect(code).toContain("return jsonb_build_object('status', 'held', 'reason', (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle),")
})

test('the rolled-back proof plants an all-missing receipt set and a control', () => {
  expect(DBT).toContain("'failed', 'missing' from generate_series(1, 3)")
  expect(DBT).toContain("raise exception '(2) admit stage answered %")
  expect(DBT).toContain("raise exception '(3) a cycle with an ok result was held as a failed read'")
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2077")
  expect(code).not.toMatch(/https?:\/\//)
})
