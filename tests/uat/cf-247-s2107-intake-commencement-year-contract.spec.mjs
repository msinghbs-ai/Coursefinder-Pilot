// Guards: COORD-S1 release 94 §2 (P0) (Engine-ReaderGateMaintenance): an intake's commencement year is proved only by the year printed with the
// planned term in the course page's matched wording (or its retained reading); Admit now re-proves a dated calendar fill from newer valid
// evidence with a receipt that keeps the old one, and holds a value no current evidence proves.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217194200_cf247_s2107_intake_commencement_year.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2107_intake_commencement_year.sql', 'utf8')

test('the live bodies are edited where they were read', () => {
  expect(code).toContain("'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure, '33dd6f98aad89ac31dac7759454329bf',")
  expect(code).toContain("'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '27b458c9d312313c859a0d0eec123152',")
})

test('the commencement year comes from the planned term in the wording, then the same page reading; years elsewhere never prove it', () => {
  expect(code).toContain('create or replace function security.intake_commencement_years_v1(p_text text, p_periods text[])')
  expect(code).toContain("'\\m' || l.lbl || '\\M[^0-9a-z]{0,6}(20[0-9]{2})\\M'")
  expect(code).toContain("'\\m(20[0-9]{2})[^0-9a-z]{0,6}' || l.lbl || '\\M'")
  expect(code).toContain('v_block := security.intake_commencement_years_v1(p_page_text, p_periods);')
  expect(code).toContain('v_block := security.intake_commencement_years_v1(v_text, p_periods);')
  expect(code).toContain("if not (v_year = any (v_block)) then return jsonb_build_object('hold', 'TARGET_YEAR_NOT_COMMENCEMENT'); end if;")
  expect(code).toContain("t.route = 'page_text_v1' and t.evidence_sha256 = v_hash")
})

test('Admit now re-proves from the current bound evidence, keeps the old receipt, and holds an unproved value', () => {
  expect(code).toContain("v_rp_fence := security.mdg_governed_begin_v1('admit_now_reproof:' || p_unit, v_rp_courses, array['intakes'], null);")
  expect(code).toContain("m.field in ('intakes', 'all')")
  expect(code).toContain("v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE');")
  expect(code).toContain("'admit_now_intake_reproof'")
  expect(code).toContain("select max(ev.id) into v_prev_receipt from pipeline.course_intake_date_events ev where ev.intake_id = rp.id;")
  expect(code).toContain("'before', jsonb_build_object('evidence_id', rp.evidence_id, 'intake_date_event', v_prev_receipt),")
  expect(code).toContain("perform security.mdg_governed_end_v1(v_rp_fence, 'admit_now_intakes_reproof');")
})

test('the rolled-back database test covers the helper, the gate, re-proof, the hold and the lock', () => {
  for (const k of ["'(1) a navigation year was read as the commencement year'", "'(1) an undated term was given a year'", "'(1) another term''s year was taken'",
    "'(2) the old copy was not held on the commencement year: %'", "'(2) the newer copy did not pass: %'", "'(3) the row did not take the newer evidence: %'",
    "'(3) the value changed'", "'(3) the re-proof receipt does not keep the previous evidence and receipt: %'", "'(4) the unproved value was not held: %'",
    "'(4) the unproved value was counted unchanged: %'", "'(5) a locked row was re-proved'", 'CF-DBTEST-PASSED s2107']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
