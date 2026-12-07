// Guards: CF-247 s1765 (COORD-20261207-348, engine defect 8): a workflow run whose stage is held (time limit, budget, stage error or any other hold) and that is still open after the park step closes itself as failed, keeps the stage and reason on its report, and opens one typed stall gap (with flag and brain progress) per university, template, stage and reason; a run already closed is untouched; the next run is never blocked; nothing dropped or deleted
// CF-247 s1765. supabase/migrations/20261213180200_cf247_s1765_held_stage_closes_run.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213180200_cf247_s1765_held_stage_closes_run.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/d74_s1765_held_stage_closes_run.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: Replaces and Retires lines; nothing dropped or deleted; no job, schedule or setting', () => {
  expect(M).toMatch(/^-- Replaces: the held branch of security\.workflow_advance_v1/m)
  expect(M).toMatch(/^-- Retires: workflow runs left open with no next step after a held stage/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings/i)
})

test('the close step: only open runs; failed with the cause kept; one typed gap per cause with flag and brain progress', () => {
  expect(body).toContain("if run.id is null or run.state in ('done', 'failed', 'refused') then return null; end if;")
  expect(body).toContain("update pipeline.university_runs u set state = 'failed', ended_at = coalesce(u.ended_at, now()), next_at = null, lease_until = null,")
  expect(body).toContain("v_key := 'workflow-stall:' || encode(sha256(convert_to(jsonb_build_array(run.provider_id, run.template_key, run.template_version, p_seq, p_stage,")
  expect(body).toContain("security.engine_gap_open_v1('unresolved_hold', 'university', run.provider_id::text, run.provider_id, v_module,")
  expect(body).toContain('insert into pipeline.brain_gap_progress (gap_id, flag_id, class_key, version, state, finished_at)')
})

test('advance calls the close step after the park step, by one exact replacement', () => {
  expect(body).toContain("'closed_held',security.workflow_close_held_v1(p_run,s.seq,coalesce(s.engine_kind,s.stage_kind),a->>'reason')));")
  expect(body).toContain("raise exception 's1765: the held branch of workflow_advance_v1 is not the expected one'")
})

test('the integration fixture proves closing, one gap per cause, closed runs untouched and advance wiring', () => {
  expect(T).toContain('T1.2 no stall gap')
  expect(T).toContain('T2 a second gap was opened')
  expect(T).toContain('T3 a closed run was changed')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1765/)
})
