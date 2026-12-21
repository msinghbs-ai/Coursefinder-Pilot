// Guards: COORD-S1 release 99 §3 (Engine-ReaderGateMaintenance): a cycle held only for an incomplete receipt is checked again within the bounded wait
// mdg.held_cycle_close_hours and admitted through the normal path when its receipts complete; past the wait the admit stage is held with the cycle's
// reason, so the run and its on-demand request end held, never running for ever. Other holds are unchanged.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196500_cf247_s2115_held_receipt_recheck.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2115_held_receipt_recheck.sql', 'utf8')

test('both live definitions are edited where they were read', () => {
  expect(code).toContain("'security.mdg_cycle_admit_v1(uuid)'::regprocedure, 'f3fa8e7d37b089f26008a6551f864bb1',")
  expect(code).toContain("'security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure, '5e02db62748dc766731fdc950f46880e',")
})

test('the cycle admit re-checks only an incomplete-receipt hold, within the setting, and records when the wait starts', () => {
  expect(code).toContain("if cy.state = 'held' and cy.admitted_at is null and coalesce(cy.report->>'stop', '') like 'HELD:INCOMPLETE_RECEIPT%' then")
  expect(code).toContain("security.pipeline_num_v1('mdg.held_cycle_close_hours', 1)")
  expect(code).toContain("'recheck', 'wait_expired'")
  expect(code).toContain("'receipt_rechecks', coalesce((cy.report->>'receipt_rechecks')::int, 0) + 1")
  expect(code).toContain("elsif cy.state <> 'reading' then return jsonb_build_object('cycle', p_cycle, 'state', cy.state, 'note', 'already admitted'); end if;")
  expect(code).toContain("jsonb_build_object('receipt_held_at', coalesce(cy.report->>'receipt_held_at', now()::text),")
  // the wait is a setting (G2): no hour count in the code
  expect(code).not.toMatch(/interval '\d+ hours?'/)
})

test('the admit stage re-checks each tick and is held with the cycle\'s reason when the wait ends', () => {
  expect(code).toContain("elsif v_state = 'held' and (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle) like 'HELD:INCOMPLETE_RECEIPT%' then")
  expect(code).toContain("return jsonb_build_object('status', 'held', 'reason', (a->>'stop') || ' (receipt wait ended)', 'detail', a);")
  expect(code).toContain("return jsonb_build_object('status', 'wait', 'reason', 'receipt re-check', 'detail', a);")
  expect(code).toMatch(/set used_by = used_by \|\| '; security\.mdg_cycle_admit_v1 and security\.workflow_stage_v1 admit: the wait for an incomplete receipt \(s2115\)'/)
})

test('the rolled-back database test covers a receipt that never completes, the wait ending, a receipt completed later and another hold', () => {
  for (const k of ["'(1) an incomplete receipt was not held again: % %'", "'(1) the first re-check did not start the wait: %'",
    "'(1) the admit stage did not re-check: %'", "'(2) an expired wait was not reported held: % %'", "'(2) the admit stage was not held: %'",
    "'(3) a completed receipt was not admitted through the normal path: % % %'", "'(4) another hold was re-checked: % %'",
    "'(4) the admit stage changed for another hold: %'", 'CF-DBTEST-PASSED s2115'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
