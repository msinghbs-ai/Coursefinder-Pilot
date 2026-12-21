// Guards: COORD-S1 release 96 item 1 (P0) as decided by release 97 §1 (Engine-ReaderGateMaintenance; S3-Build QA-10 07:12): an intake's
// commencement year is proved only by the container's signed match for the course's commencement block and term (on the confirmed intended
// build); the matched wording only refuses; Admit now re-proves only eligible ids on a current, newer binding with the calendar day equal.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196100_cf247_s2111_intake_year_signed_match_reproof.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
// the function bodies only (the read-back block names the old text it must not find)
const body = MIG.split('\n-- read-back')[0].replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2111_intake_year_signed_match.sql', 'utf8')

test('the live bodies are replaced only as they were read', () => {
  expect(code).toContain("'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure), chr(13), '')) <> 'd7fe39ef9fa4857d20c973153ce8440a'")
  expect(code).toContain("'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure), chr(13), '')) <> '25a16a09815a57f239fe1046ab6e6926'")
})

test('the year is proved only by a signed match on the intended build; the wording only refuses; no whole-page inference', () => {
  expect(code).toContain('create or replace function security.intake_commencement_year_proof_v1(p_facts jsonb, p_wording text, p_periods text[], p_year integer)')
  expect(code).toContain("v_y := security.intake_commencement_years_v1(f->>'quote', v_terms);")
  expect(body).not.toContain("f->>'year_quote'")
  expect(code).toContain("'TARGET_YEAR_AMBIGUOUS'")
  expect(code).toContain("'TARGET_YEAR_NOT_COMMENCEMENT'")
  expect(code).toContain("where rw->'checks'->'quote_on_page' = 'true'::jsonb and jsonb_typeof(rw->'fact') = 'object';")
  expect(code).toContain("and r.reader_build = (select b->>'build' from (select security.reader_build_intended_v1() b) z where b->>'state' = 'confirmed')")
  expect(code).toContain('v_proof := security.intake_commencement_year_proof_v1(v_facts, p_page_text, p_periods, v_year);')
  expect(body).not.toContain('v_block := security.intake_commencement_years_v1(v_text, p_periods);')
})

test('re-proof: eligible ids, a current valid newer binding, the calendar day, then the gates', () => {
  expect(code).toContain('where i.id = any (v_rp_ids) and i.status = \'active\' and i.start_date is not null')
  expect(body).not.toContain('coalesce(rp.bound_ev, rp.evidence_id)')
  expect(code).toContain("if rp.bound_ev is null or nullif(btrim(coalesce(rp.bound_url, '')), '') is null or not coalesce(rp.bound_valid, false) then")
  expect(code).toContain('(rp.bound_at is null or (rp.evidence_id is not null and (rp.own_at is null or rp.bound_at <= rp.own_at)))')
  expect(code).toContain('cardinality(v_cal) <> 1 or v_cal[1] is null or v_cal[1] is distinct from rp.start_date')
  expect(code).toContain("'calendar', jsonb_build_object('periods', to_jsonb(rp.periods), 'start_date', v_cal[1]),")
})

test('the rolled-back database test covers QA-10\'s cases', () => {
  for (const k of ["'(1) the two fee sentences proved 2027: %'", "'(1) the deadline distractor proved 2027: %'", "'(1) a fee-heading year proved a dated term: %'",
    "'(2) the older copy was not held on the commencement year: %'", "'(2) the two fee sentences passed the gate: %'", "'(2) the deadline distractor passed the gate: %'",
    "'(3) the re-proof receipt does not keep the previous evidence, receipt and calendar result: %'", "'(4) a changed day was not held: %'",
    "'(5) an unbound value was not held: %'", "'(6) an older replacement was not held: %'", "'(7) the row this unit just wrote was re-proved'",
    "'(7) the existing eligible row was not re-proved'", "'(8) a locked row was re-proved'", 'CF-DBTEST-PASSED s2111']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
