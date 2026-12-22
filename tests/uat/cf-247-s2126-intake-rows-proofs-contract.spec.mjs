// Guards: S3-Build QA HOLDs on #2461 (21 Dec 2026 18:27) taken as faults, COORD-S1 release 113 §2, release 97 §1 and release 113 addendum §3
// (Engine-ReaderGateMaintenance): Admit now inserts rows for a course with none only from a read fenced by its own job, current (read_due_v1)
// and international (JSON true only, no intakes-only exemption); a month-only row needs the proved audience and the month printed with exactly
// the target year; each month-only row gets one receipt on the writer's shared insert path.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readFileSync('supabase/migrations/20261217197700_cf247_s2126_intake_rows_proofs.sql', 'utf8')
// the s2126 section (the file's second section, s2127, has its own spec)
const MIG = FILE.indexOf('-- CF-247 s2127 Engine-ReaderGateMaintenance') > 0 ? FILE.slice(0, FILE.indexOf('-- CF-247 s2127 Engine-ReaderGateMaintenance')) : FILE
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2126_intake_rows_proofs.sql', 'utf8')
const DBT23 = fs.readFileSync('supabase/tests/s2123_admit_now_intake_rows.sql', 'utf8')

test('no intakes-only audience exemption: JSON true only on both paths (release 115 and 116 §1(c))', () => {
  expect(MIG).not.toContain('intakes_audience_neutral_v1')
  expect(code).toContain("and z.output->'international_view' = 'true'::jsonb")
  expect(code).toContain("and r.iv is distinct from 'true'::jsonb then")
})

test('Admit now takes only a signed, current, international read for a course with no row (edited against the definition read)', () => {
  expect(code).toContain("'c405a7f8ad5a12d29f3ea9d6616cf2c7'")
  expect(code).toContain("join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash")
  expect(code).toContain('and i.result_reader_version = r.reader_version and i.fenced) signed')
  expect(code).toContain("where z.signed and z.output->>'intake_status' = 'read'")
  expect(code).toContain("not in ('build_unconfirmed', 'build_superseded', 'module_switched_on', 'rules_changed')")
})

test('the writer proves a month-only row: audience, the month with exactly the target year, one receipt on the shared path', () => {
  expect(code).toContain("'b22a94f7d28fe64a3e56461a079426d3'")
  expect(code).toContain("res.output->'intakes' facts, res.output->'international_view' iv,")
  expect(code).toContain("v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');")
  expect(code).toContain("or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then")
  expect(code).toContain("v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');")
  expect(code).toContain("values ('intakes', 'month_only_insert', v_id::text,")
  expect(code).toContain("v_receipts := v_receipts + 1; v := security.admit_now_hold_v1(v, 'MONTH_ONLY_NO_DAY');")
})

test('the rolled-back tests cover every HOLD case and fail on a missing prerequisite', () => {
  for (const k of ["array['signed', 'unsigned', 'stale', 'iv_absent', 'iv_null', 'iv_string', 'iv_false', 'neutral', 'year_other', 'month_only', 'cycle_first']",
    "'(%) a receipt was written for a refused read'", "'(6) the other-year month was not held month_only_year_not_proved: %'",
    "'(%) the month-only row has % month_only_insert receipts, not one'", "'(%) the month-only check passed a row with a day'", "'s2126-setup: ", 'CF-DBTEST-PASSED s2126'])
    expect(DBT).toContain(k)
  expect(DBT23).toContain("a.action = 'month_only_insert'")
  expect(DBT23).toContain("cand.output->'international_view' is distinct from 'true'::jsonb")
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
