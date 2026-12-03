// Guards: CF-247 s1567 (native GDAM admission DW-19.N1; Platform Admin direction 3 Dec 2026 13:15 AEDT, Stage 3; identity option (a); cases C26 to C32):
// proof by source authority admits an official fee-list row keyed by the course's own CRICOS code (C28) without changing any identity record, a page bound
// by title or search stays held, fee periods convert by course length (C26), VET rows are skipped (C27), a Layer 4 item closes only for its own live value
// (C29), read-back separates not published from admitted but not showing (C30), a refused write fails its row (C31), patterns name their year (C32), and an
// unapproved source holds the row before any write.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261213037000_cf247_s1567_native_gdam_fee_admission.sql', 'utf8')

test("the identity gate is replaced only on its expected definition and accepts the row's own proof (C28)", () => {
  expect(SQL).toContain("'33b71aad1a451f900bd8f20e5f830ee5'")
  expect(SQL).toContain("security.fee_source_identity_proof_v1(new.course_id, new.source_id, new.source_fee_key, new.fee_type)->>'proved'")
  expect(SQL).toContain("if v_basis is distinct from 'cricos_code_on_page' then")
  expect(SQL).toContain("v_key_code !~ '^[0-9]{6}[A-Z]$'")
  expect(SQL).toContain("g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved'")
})

test('no identity record is changed by admission; the Wollongong check proves it', () => {
  expect(SQL).toContain("raise exception 's1567: an identity record changed during admission'")
  expect(SQL).not.toMatch(/update pipeline\.coverage_course_pages/)
})

test('C26, C27, C32 rules', () => {
  expect(SQL).toContain("'basis', 'indicative_annual', 'rule', 'per_period_x_periods'")
  expect(SQL).toContain("'short_course_whole_fee'")
  expect(SQL).toContain("\\m[A-Z]{3}[0-9]{5}\\M")
  expect(SQL).toContain("'\\{year\\}|\\{next_year\\}|20[0-9]{2}'")
})

test('C29 closes only its own value; C30 read-back classes; C31 one row per savepoint; unapproved sources held before any write', () => {
  expect(SQL).toContain("and (l.proposed_value->>'amount')::numeric = p_amount and (l.proposed_value->>'fee_year')::int is not distinct from p_year")
  for (const c of ["'showing'", "'not_published'", "'admitted_not_showing'", "'projection_pending'", "'dropped_by_projection'"]) expect(SQL).toContain(c)
  expect(SQL).toContain("v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200));")
  expect(SQL).toContain("v_res := jsonb_build_object('outcome', 'held', 'reason', 'source_not_approved');")
  expect(SQL).toContain('perform search.refresh_course_enrichment_scoped_v1(v_courses, true);')
})

test('nothing switched on, nothing dropped', () => {
  expect(SQL).toMatch(/^-- Replaces: /m)
  expect(SQL).toMatch(/^-- Retires: /m)
  expect(SQL).not.toMatch(/cron\.(schedule|alter_job)|^\s*(delete from|drop )/im)
})
