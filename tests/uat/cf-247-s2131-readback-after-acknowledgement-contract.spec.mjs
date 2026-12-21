// Guards: COORD-S1 release 117 item 3 and release 118 §3 (Engine-ReaderGateMaintenance; Western Sydney Admit now 59852608, S3-FieldConfig ANU
// 21:06; MARATHON-PLAN-22-23-DEC §4 item 3): a consumer read-back taken before the publisher acknowledged is a revision wait, not a wrong write;
// once every revision is acknowledged the read-back is taken again (admitted when the consumers show every value, HELD:WRONG_WRITE when they
// do not); the run's admit stage re-checks such a cycle each tick and ends held on a wrong write instead of waiting for ever.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217197800_cf247_s2131_readback_after_acknowledgement.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2131_readback_after_acknowledgement.sql', 'utf8')

test('one predicate names a held cycle that waits on its publisher', () => {
  expect(code).toContain('create or replace function security.mdg_cycle_revision_pending_v1(p_report jsonb)')
  expect(code).toContain("select coalesce(p_report->>'stop', '') like 'HELD:REVISION_UNACKNOWLEDGED%'")
  expect(code).toContain("or (coalesce(p_report->>'stop', '') like 'HELD:WRONG_WRITE%'")
  expect(code).toContain("and (p_report #>> '{c23,revisions,acknowledged}')::int < (p_report #>> '{c23,revisions,courses}')::int)")
  expect(code).toContain('revoke all on function security.mdg_cycle_revision_pending_v1(jsonb) from public, anon, authenticated;')
})

test('the admit judges a read-back miss as a wrong write only after every revision is acknowledged (edited against the definition read)', () => {
  expect(code).toContain("'security.mdg_cycle_admit_v1(uuid)'::regprocedure, '7056ae5f2bc0acdac5e6800d785efeba'")
  expect(code).toContain("$oa$  v_stop := case when v_wrong > 0 then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)'$oa$")
  expect(code).toContain("v_stop := case when v_wrong > 0 and v_puba >= v_pubc then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)'$na$")
  expect(code).toContain("'refused_keys', v_refkeys, 'passed', v_stop is null, 'readback_pending', (v_wrong > 0 and v_puba < v_pubc));$nb$")
})

test('the re-check takes the read-back again once every course is acknowledged; a miss then is a terminal wrong write', () => {
  expect(code).toContain("'security.mdg_cycle_revision_recheck_v1(uuid)'::regprocedure, 'a95ab467e5ffe121a6a24fad8a127561'")
  expect(code).toContain("if cy.id is null or cy.state <> 'held' or not security.mdg_cycle_revision_pending_v1(cy.report) then")
  expect(code).toContain("select count(*) into v_nshow from security.mdg_cycle_c23_readback_v1(p_cycle) b where b.read_back like 'not_showing%';")
  expect(code).toContain("'HELD:WRONG_WRITE (an admitted value the consumers do not show after the publisher acknowledged)'")
  expect(code).toContain("'revisions', jsonb_build_object('courses', v_tot, 'acknowledged', v_ack), 'passed', false,")
  expect(code).toContain("return jsonb_build_object('cycle', p_cycle, 'recheck', 'wrong_write', 'courses', v_tot, 'acknowledged', v_ack, 'not_showing', v_nshow);")
  expect(code).toContain("'readback_rechecked', v_rb);")
  // the 24-hour bound and the republish are not touched
  expect(code).not.toMatch(/mdg\.revision_recheck_hours/)
})

test('the step, the sweep and the run admit stage re-check every cycle waiting on its publisher; a wrong write ends the stage held', () => {
  expect(code).toContain("'security.mdg_cycle_step_v1(uuid)'::regprocedure, '7868419c2ae038cdd8fd6ff508e962c3'")
  expect(code).toContain("if cy.state = 'held' and security.mdg_cycle_revision_pending_v1(cy.report) then")
  expect(code).toContain("'security.reader_job_silent_sweep_v1()'::regprocedure, '1bec084465bc3a4a7d36ea0fdc3b9cda'")
  expect(code).toContain("where y.state = 'held' and security.mdg_cycle_revision_pending_v1(y.report) order by y.admitted_at loop")
  expect(code).toContain("'security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure, 'dd9d96a65c155a37c3dc57b3855a0a77'")
  expect(code).toContain("elsif v_state = 'held' and security.mdg_cycle_revision_pending_v1((select y.report from pipeline.mdg_cycles y where y.id = v_cycle)) then")
  expect(code).toContain("if a->>'recheck' in ('failed', 'wrong_write') then")
  expect(code).toContain("elsif v_state = 'held' and (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle) like 'HELD:WRONG_WRITE%' then")
})

test('the rolled-back test covers every case and fails on a missing prerequisite', () => {
  for (const k of ["array['pre_ack_showing', 'pre_ack_missing', 'pending_flag', 'control_no_readback', 'acknowledged_wrong_write']",
    "'(1) the predicate does not tell a cycle waiting on its publisher from a wrong write'",
    "'(2) a read-back taken before the acknowledgement was not taken again and admitted: % / % / %'",
    "'(3) a value the consumers do not show after the acknowledgement was not held as a wrong write: % / % / %'",
    "'(3) a wrong write after the acknowledgement was re-checked again: %'",
    "'(4) a pending read-back was not taken again: % / % / %'",
    "'(5) a revision wait with no read-back pending changed: % / %'",
    "'(6) a wrong write after every acknowledgement was re-checked: % / %'",
    "'s2131-setup: ", 'CF-DBTEST-PASSED s2131'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(code).not.toMatch(/update pipeline\.mdg_cycles set state = 'held'/)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
