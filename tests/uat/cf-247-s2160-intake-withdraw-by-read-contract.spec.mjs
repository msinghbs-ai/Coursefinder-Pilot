// Guards: COORD-S1 release 141 §2 (P0, 22 Dec 2026; Engine-ReaderGateMaintenance): an active intake row with no reversible receipt (legacy or
// D74 writes, undated month rows) that the newest signed read of the course's own page, under the switched-on intakes mapping, no longer proves is
// withdrawn through one governed route: receipted, reversible, published and read back on both consumers; refused when locked, a receipt route
// applies, the read is not under the switched-on mapping, not the course's page, not the international view, unplaced, or still proves the row.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200800_cf247_s2160_intake_withdraw_by_read.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2160_intake_withdraw_by_read.sql', 'utf8')

test('the proof: newest fenced read of the row or bound copy, under the switched-on mapping, own code, international view, every entry placed', () => {
  for (const k of ["where r.evidence_id in (ir.evidence_id, v_bound) and r.route = 'fields_v1' and r.status = 'ok'",
    'it.result_reader_version = r.reader_version and it.fenced',
    "not (v_mp ->> 'mapping_version' = v_act::text or v_mp ->> 'mapping_sha256' = v_act_sha)",
    "v_out -> 'international_view' is distinct from 'true'::jsonb",
    "coalesce(v_out ->> 'intake_status', '') not in ('read', 'no_match')",
    "count(*) filter (where q.m is null)",
    'q.d = ir.start_date or (q.m = v_month and (v_year is null or q.y is null or q.y = v_year))',
    'api.website_v2_label_month(']) expect(code).toContain(k)
})

test('refusals are named and recorded; the receipt route is used where it applies', () => {
  for (const k of ["v_why := 'locked'", "v_why := 'use_receipt_reverse'", "v_why := 'row_month_unknown'", "v_why := 'no_signed_read'",
    "v_why := 'read_not_under_active_mapping'", "v_why := 'identity_not_proved'", "v_why := 'not_international_view'",
    "v_why := 'read_status_unusable'", "v_why := 'read_entry_unplaced'", "v_why := 'no_fault_proved'", "'intake_withdraw_by_read_refused'"])
    expect(code).toContain(k)
  expect(code).toContain("security.pipeline_list_v1('receipt_reverse.actions', '[]'::jsonb)")
})

test('the write: fenced, one row withdrawn, a reversible receipt keeping the old row, idempotent, published and read back', () => {
  expect(code).toContain("security.mdg_governed_begin_v1('intake_withdraw_by_read:' || p_row, array[c.id], array['intakes'], null)")
  expect(code).toContain("update catalogue.course_intakes set status = 'withdrawn' where id = p_row and status = 'active'")
  expect(code).toContain("'before', to_jsonb(ir), 'after', jsonb_build_object('status', 'withdrawn'), 'reversible', true")
  expect(code).toContain("return jsonb_build_object('withdrawn', true, 'already', true")
  expect(code).toContain("security.gdam_publish_v1(array[c.id], 'courses', 'intakes')")
  expect(code).toContain("public.website_v3_course(c.course_code, 'IN')")
  expect(code).toContain('public.zoho_v3_course(c.course_code)')
})

test('the rolled-back test covers the refusals, a proved row, the eleven rows and the second call', () => {
  for (const k of ["unnest(array['locked', 'read_not_under_active_mapping', 'not_international_view', 'read_entry_unplaced', 'no_fault_proved'])",
    '(2) the undated row with its month on the read was not refused', '(3) a proved row was withdrawn', 'no reversible receipt keeping the old row',
    '(5) the second call did not answer already', 'CF-DBTEST-PASSED s2160']) expect(DBT).toContain(k)
})

test('no catalogue value, nothing dropped or deleted, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/rmit|103217D|107036K|https?:\/\/|january|february|july|semester|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate|alter)\b/im)
  expect(code).not.toMatch(/create or replace function (public|api)\.|website_v2_(?!label_month)|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(code).not.toMatch(/temporary table|temp table/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
