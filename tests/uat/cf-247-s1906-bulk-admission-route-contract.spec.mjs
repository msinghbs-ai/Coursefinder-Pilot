// Guards: the bulk admission route (Platform Admin approval by name 11 Dec 2026 23:06/23:07, COORD-S1 brief item 1 with the 23:10 container direction): containers prepare GOLD2-proven rows, the database does one set-based final check (proof checks as configuration rows, field contract, binding to the course's own bound page, lock, one value a course) and saves new values only through the existing writers; same is recorded, a different value is held for the D74 path; a receipt and a ledger outcome per row
// CF-247 s1906. supabase/migrations/20261215160000_cf247_s1906_bulk_admission_route.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215160000_cf247_s1906_bulk_admission_route.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const fn = (name) => { const s = sql(); const i = s.indexOf(`create or replace function ${name}(`); return s.slice(i, s.indexOf('\n$$;', i)) }

test('approval quoted, housekeeping lines, nothing dropped, no address, no cron job, no consumer object, no D74 function', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 23:06 and 23:07 AEDT')
  expect(s).toContain('prepare in container and make it ready for bulk import')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).not.toMatch(/cron\.schedule|website_v2_|website_edge_|zoho_edge_|website_api_v2_/)
  expect(s).not.toMatch(/function security\.d74_/)
  for (const t of ['pipeline.bulk_admit_proof_rules', 'pipeline.bulk_admission_receipts', 'pipeline.bulk_admit_state']) expect(s).toContain(`comment on table ${t} is '`)
})

test('one set-based check: proof rules are rows, contract, binding to the bound official page, lock, one value a course', () => {
  const f = fn('security.bulk_admit_v1')
  expect(f).toContain('from pipeline.bulk_admit_proof_rules pr')
  expect(f).toContain('security.field_contract_check_v1(m.field')
  expect(f).toContain("'BULK_IDENTITY_NOT_THIS_COURSE'")
  expect(f).toContain("'BULK_NOT_BOUND_OFFICIAL_PAGE'")
  expect(f).toContain("'BULK_MANUAL_LOCK'")
  expect(f).toContain("'BULK_CONFLICTING_VALUES'")
  expect(f).toContain("'BULK_DIFFERENT_VALUE'")
  expect(f).not.toMatch(/'AUD'|'IELTS'/)                                     // the currency and the test come from reference data and a setting
})

test('saves only through the existing writers, with receipts and the field check ledger', () => {
  const f = fn('security.bulk_admit_v1')
  expect(f).toContain('security.native_fee_admit_v1(v_reqs, v_fence, v_key)')
  expect(f).toContain("security.mdg_governed_begin_v1(v_key, v_fee_courses, array['fees'], null)")
  expect(f).toContain('security.elr_det_record_v1(v_en_rows, v_key)')
  expect(f).toContain("'pilot_write_v1'")
  expect(f).toContain("security.gdam_publish_v1(v_admitted_en, 'courses', 'english')")
  expect(f).toContain('insert into pipeline.bulk_admission_receipts')
  expect(f).toContain('security.field_check_apply_v1(')
  expect(f).not.toMatch(/insert into catalogue\.|update catalogue\./)
})

test('the feeder uses only container proofs D74 itself would use, on the existing scheduler, catalogued', () => {
  const t = fn('security.bulk_admit_tick_v1')
  expect(t).toContain("security.d74_proof_source_v1(x.provider_id, x.stored_by_job, x.field, v_year) s")
  expect(t).toContain("s.s = 'candidates'")
  expect(t).toContain("'bulk_admit.rows_per_tick'")
  expect(t).toContain("'bulk_admit.enabled'")
  const s = sql()
  expect(s).toContain("('bulk-admit', null, 'select security.bulk_admit_tick_v1()'")
  expect(s).toContain("insert into pipeline.automation_catalogue (jobname")
})
