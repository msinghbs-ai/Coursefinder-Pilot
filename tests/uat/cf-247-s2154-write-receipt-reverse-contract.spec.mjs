// Guards: COORD-S1 release 135 (a) and release 134 (a) (P0, 22 Dec 2026; Engine-ReaderGateMaintenance): a reversible page-write receipt
// (fee_slot_replace, admit_now_intake_fill) whose own signed read no longer proves the written value is reversed through one governed route:
// the written row withdrawn, exactly the prior rows the receipt names reactivated, the reversal receipted, both consumers read back; refused
// when locked, newer, changed, unproved or not a listed receipt.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200400_cf247_s2154_write_receipt_reverse.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2154_write_receipt_reverse.sql', 'utf8')

test('only a listed, reversible pilot_write_v1 receipt; the kinds are a setting, not code', () => {
  expect(code).toContain("security.pipeline_list_v1('receipt_reverse.actions', '[]'::jsonb)")
  expect(code).toContain("d ->> 'contract' is distinct from 'pilot_write_v1' or (d ->> 'reversible') is distinct from 'true'")
  expect(code).toContain("'receipt_reverse.actions', 'Receipt reverse: receipt kinds'")
  expect(code).toContain("v_why := 'restore_not_supported'")
})

test('refusals: locked, newer row, prior row changed, prior evidence gone, no signed read, identity, no fault proved', () => {
  for (const k of ["v_why := 'locked'", "v_why := 'newer_row'", "v_why := 'prior_row_changed'", "v_why := 'prior_evidence_gone'",
    "v_why := 'no_signed_read'", "v_why := 'identity_not_proved'", "v_why := 'no_fault_proved'", "'write_receipt_reverse_refused'"]) expect(code).toContain(k)
  // the fault comes from the newest fenced read of the written row's own stored bytes
  expect(code).toContain('r.evidence_sha256 = a.content_hash')
  expect(code).toContain('it.result_reader_version = r.reader_version and it.fenced')
})

test('the write: fenced, written row withdrawn, prior rows reactivated, the reversal receipted, idempotent, published and read back', () => {
  expect(code).toContain("security.mdg_governed_begin_v1('receipt_reverse:' || p_receipt, array[v_course], array[v_field], null)")
  expect(code).toContain("where id = any (v_prior) and status = 'superseded'")
  expect(code).toContain("'write_receipt_reverse', v_row::text")
  expect(code).toContain("return jsonb_build_object('reversed', true, 'already', true")
  expect(code).toContain("security.gdam_publish_v1(array[v_course], 'courses', v_field)")
  expect(code).toContain("public.website_v3_course(c.course_code, 'IN')")
  expect(code).toContain('public.zoho_v3_course(c.course_code)')
})

test('no catalogue value, nothing dropped or deleted, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/flinders|rmit|102682J|058615A|https?:\/\//i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the rolled-back test proves the refusals, the eight reversals, idempotence and the intake reversed under release 141', () => {
  for (const k of ["'(1) an unrelated receipt was not refused: %'", "'(2) a slot with a newer row was not refused: %'", "'(3) a locked course was not refused: %'",
    "'(4) receipt % was not reversed: %'", "'(4) % consumers not ok: %'", "'(4) receipt % still proved by its newest read was not refused: %'", "'(5) the second call did not answer already: %'",
    "'(6) the reversed intake fill did not answer already: %'", "raise exception 'CF-DBTEST-PASSED s2154"]) expect(DBT).toContain(k)
})
