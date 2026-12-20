// Guards: COORD-S1 release 95 §3 (Engine-ReaderGateMaintenance; MANDATE-ONDEMAND-V743 §3.5-3.6): an unchanged-evidence fees key whose signed
// value differs from the canonical value, or whose course holds a fee slot with more than one active row, is read again from its stored page in a
// fees reader job and handed to the governed writer, which keeps one row per slot with the old value in its receipt.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196200_cf247_s2112_admit_now_differing_value.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2112_admit_now_differing_value.sql', 'utf8')

test('the live cycle start is edited where it was read', () => {
  expect(code).toContain("'security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure, 'e15a0f7ef6e3ab6064b1f30530cd06f7',")
})

test('a duplicate slot or a signed fee that matches no active amount needs the writer', () => {
  expect(code).toContain('create or replace function security.fee_canonical_differs_v1(p_course uuid, p_evidence uuid)')
  expect(code).toContain('group by x.audience, x.fee_type, x.fee_year, x.campus_id, x.basis having count(*) > 1)')
  expect(code).toContain("x->>'field' = 'fees' and x->'checks'->'quote_on_page' = 'true'::jsonb")
  expect(code).toContain("security.fee_annualise_v1((x->>'amount')::numeric, coalesce(x->>'period', 'year'), null, null)->>'amount'")
  expect(code).toContain('revoke all on function security.fee_canonical_differs_v1(uuid, uuid) from public, anon, authenticated;')
})

test('the cycle start keeps the true source outcome and reads the stored page in a fees-only job', () => {
  expect(code).toContain("if v_route = 'UNCHANGED_EVIDENCE' and k.domain = 'fees' and k.evidence_id is not null and k.provider_id is not null")
  expect(code).toContain("v_route := 'UNCHANGED_EVIDENCE_CANONICAL_DIFFERS';")
  // a settled key of such a course enters the cohort through the completeness path
  expect(code).toContain("perform security.mdg_completeness_mark_v1(e.entity_type, e.entity_id, e.domain, e.scope_payload, e.country_id, e.target_mask, e.target_mask, 's2112:canonical_differs')")
  expect(code).toContain("where e.entity_type = 'course' and e.domain = 'fees' and e.ready_mask = 0 and e.dirty_mask = 0 and e.country_id is not distinct from v_country")
  expect(code).toContain("jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', 'fees', 'o', true)")
  expect(code).toContain("where case when r ? 'o' then r->>'d' when v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes' then 'both' else r->>'d' end = g;")
  // the source outcome itself is still recorded by security.mdg_source_outcome_v1 unchanged; only the count and the job differ
  expect(code).not.toContain('create or replace function security.mdg_source_outcome_v1')
})

test('the rolled-back database test covers the helper, the cycle start, its control and the writer', () => {
  for (const k of ["'(1) the duplicate slot was not reported'", "'(1) an equal value in a one-row slot was reported'",
    "'(1) a canonical amount that differs from the signed fee was not reported'", "'(2) the differing key was not counted (% of % keys): %'",
    "'(2) no fees reader job of the cycle reads the stored page: %'", "'(2) an equal one-row slot was counted differing (expected %): %'",
    "'(3) the slot does not hold one active row at the signed amount: % rows; %'", "'(3) the receipt does not keep the superseded value: %'",
    "'(3) the equal one-row value was not unchanged: %'", 'CF-DBTEST-PASSED s2112']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
