// Guards: CF-247 s1992 Engine-ProofGateDiagnostics (Platform Admin approval by name, SS-Programme-Control #3454; #3453; #3455): a stored copy refused at the binding gate is held with its reason and the exact failed comparison, cause, retry trigger and gates not reached; no_page only without a stored copy; the original decision kept
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175700_cf247_s1992_proof_gate_diagnostics.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1992: guarded trigger edit; held with reason and diagnostic; existing rows re-marked with prior outcome kept; diagnostics only', () => {
  expect(MIG).toContain("<> 'f8aa3695ecc8ea4ed9fba5d25f911ee9' then")
  expect(CODE).toContain("'gates_not_reached', jsonb_build_array(")
  expect(CODE).toContain("'retry_trigger', jsonb_build_array(")
  expect(CODE).toContain("'s1992_prior_outcome', g.outcome")
  expect(CODE).toContain("security.d74_binding_diagnostic_v1(b.provider_id, n.course_id, n.evidence_id, b.field)")
  expect(CODE).not.toMatch(/delete from|drop table|drop function|cron\.schedule|insert into catalogue|update catalogue/i)
  const fx = fs.readFileSync('tests/fixtures/s1992/proof-gate-diagnostics-sql-test.sql', 'utf8')
  for (let n = 1; n <= 4; n++) expect(fx).toContain(`'PASS ${n} `)
})
