// Guards: COORD-S1 release 145 (P0, 23 Dec 2026; Engine-ReaderGateMaintenance): a dated intake row that the newest signed read of the course's own
// page, under the switched-on intakes mapping, proves superseded (its month and year printed only as entries with a printed day, none on the row's
// date, one for the row's campus) is withdrawn through the governed s2160 route; a month-only, period, session or calendar-derived entry in that
// month, an undated row, or another campus keeps the refusal.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217201300_cf247_s2165_intake_withdraw_superseded_dated.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2165_intake_withdraw_superseded_dated.sql', 'utf8')

test('the live body is replaced only from the s2160 body; every s2160 check is kept', () => {
  expect(code).toContain("is distinct from 'af850af50fbbea5892e499aa1b0a96a4'")
  for (const k of ["where r.evidence_id in (ir.evidence_id, v_bound) and r.route = 'fields_v1' and r.status = 'ok'",
    'it.result_reader_version = r.reader_version and it.fenced',
    "not (v_mp ->> 'mapping_version' = v_act::text or v_mp ->> 'mapping_sha256' = v_act_sha)",
    "v_out -> 'international_view' is distinct from 'true'::jsonb",
    "coalesce(v_out ->> 'intake_status', '') not in ('read', 'no_match')",
    "v_why := 'locked'", "v_why := 'use_receipt_reverse'", "v_why := 'identity_not_proved'", "v_why := 'read_entry_unplaced'",
    "'intake_withdraw_by_read_refused'"]) expect(code).toContain(k)
})

test('superseded: dated row, entries with a printed day only, none on the row date, one for the row campus', () => {
  for (const k of ['count(*) filter (where q.d = ir.start_date)',
    "x ->> 'kind' = 'dated' and dd.d is not null",
    "coalesce(x ->> 'quote', '') ~ ('(^|[^0-9])0?' || extract(day from dd.d)::int::text || '([^0-9]|$)')",
    'and not q.printed_day',
    "(ir.campus_id is null or lower(btrim(coalesce(q.campus, ''))) = lower(btrim(coalesce(v_campus, ''))))",
    'elsif ir.start_date is not null and v_nother = 0 and v_nsup > 0 then',
    "v_kind := 'superseded'", "v_kind := 'not_reproduced'", "v_why := 'no_fault_proved'",
    "'fault_kind', v_kind, 'superseded_by', v_sup"]) expect(code).toContain(k)
})

test('the write is unchanged: fenced, reversible receipt keeping the old row, idempotent, published and read back', () => {
  expect(code).toContain("security.mdg_governed_begin_v1('intake_withdraw_by_read:' || p_row, array[c.id], array['intakes'], null)")
  expect(code).toContain("update catalogue.course_intakes set status = 'withdrawn' where id = p_row and status = 'active'")
  expect(code).toContain("'before', to_jsonb(ir), 'after', jsonb_build_object('status', 'withdrawn'), 'reversible', true")
  expect(code).toContain("return jsonb_build_object('withdrawn', true, 'already', true")
  expect(code).toContain("security.gdam_publish_v1(array[c.id], 'courses', 'intakes')")
  expect(code).toContain("public.website_v3_course(c.course_code, 'IN')")
  expect(code).toContain('public.zoho_v3_course(c.course_code)')
})

test('the rolled-back test covers the refusals, the campus, the controls, the named row and the second call', () => {
  for (const k of ["unnest(array['own_date', 'month_only', 'day_not_printed', 'campus_not_named'])",
    '(2) the named campus row was not withdrawn', '(3) control row', '(4) the fault is not superseded',
    'no reversible receipt keeping the old row and naming the printed dates',
    '(4) a consumer no longer shows the printed date that supersedes the row', '(5) the second call did not answer already',
    'CF-DBTEST-PASSED s2165']) expect(DBT).toContain(k)
})

test('no catalogue value, nothing dropped or deleted, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/swinburne|hawthorn|wantirna|119574G|https?:\/\/|january|february|july|semester|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate|alter)\b/im)
  expect(code).not.toMatch(/create or replace function (public|api)\.|website_v2_(?!label_month)|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(code).not.toMatch(/temporary table|temp table/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
