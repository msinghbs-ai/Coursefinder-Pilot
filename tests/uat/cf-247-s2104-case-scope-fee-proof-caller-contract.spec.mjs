// Guards: COORD-S1 release 93 §1 (P0) and §3 fix-now part (Engine-ReaderGateMaintenance): case qualification accepts exactly the evidence the read
// path uses for one course and the field at the university; fee positives hold every required proof key as JSON true; the first-year exception
// needs a consistent first year; the qualifier, the on-demand scope route and fee registration test the caller by request identity.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193900_cf247_s2104_case_scope_fee_proof_caller.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2104_case_scope_fee_proof_caller.sql', 'utf8')

test('the live bodies are edited where they were read', () => {
  for (const s of ["'security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, '2451e5319141372a478e001440e93b05',",
    "'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure, 'e4bcb03afceae9963c7e9735f5ef0776',",
    "'security.on_demand_scope_v1(uuid,text[])'::regprocedure, '0a802641e6361252a51ccd76320105e4',",
    "'security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)'::regprocedure, '440e80e61161e0138a131ae7f35d20b0',"]) expect(code).toContain(s)
})

test('the case scope is the read path evidence: own page, bound or tied to exactly one active course; another field companion alone is refused', () => {
  expect(code).toContain('create or replace function security.case_evidence_in_scope_v1(p_provider uuid, p_field text, p_evidence uuid)')
  expect(code).toContain("security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return false;")
  expect(code).toContain('from security.stored_copy_identity_v1(p_provider, p_evidence) s')
  expect(code).toContain("security.d74_same_course_page_v1(p_provider, l.url, v_url)")
  expect(code).toContain('if cardinality(v_ident) > 1 then return false; end if;')
  expect(code).toContain('if cardinality(v_ident) = 1 then return cardinality(v_tied) = 0 or v_ident[1] = any (v_tied); end if;')
  expect(code).toContain('return cardinality(v_tied) = 1;')
  expect(code).toContain("elsif not security.case_evidence_in_scope_v1(p_provider, m, c.evidence_id) then")
  expect(code).toContain('revoke all on function security.case_evidence_in_scope_v1(uuid, text, uuid) from public, anon, authenticated;')
})

test('fee proof keys are required as JSON true; the first-year exception needs a consistent first year; periods agree', () => {
  expect(code).toContain("array['quote_on_page', 'aud_value']")
  expect(code).toContain("case when v_need_year then array['target_year'] else '{}'::text[] end")
  expect(code).toContain("case when v_need_period and not v_first_year then array['period_allowed', 'basis_proved'] else '{}'::text[] end")
  expect(code).toContain("where (pr -> 'checks' -> k) is distinct from 'true'::jsonb")
  expect(code).toContain("v_first_year := coalesce(m = 'fees' and pr ->> 'period' = 'first_year' and coalesce(o -> 'fee' ->> 'period', o ->> 'fee_period') = 'first_year'")
  expect(code).toContain("why := 'conflicting periods in the output';")
  const n6 = code.slice(code.indexOf('$n6$'), code.lastIndexOf('$n6$'))
  expect(n6).not.toContain('jsonb_each_text')
})

test('the caller is tested by request identity, never current_user', () => {
  expect(code.split('if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) <').length - 1).toBe(4)
})

test('the rolled-back database test covers scope, proof keys and ranks', () => {
  for (const k of ["'(1) another university''s page is in scope'", "'(2) job % still fails on scope: %'", "'(2) job % fees did not pass: %'",
    "'(3) another university''s page: %'", "'(3) a page that is not a job item: %'", "'(3) a string true passed: %'", "'(3) a missing aud_value passed: %'",
    "'(3) two periods passed: %'", "'(3) a false basis_proved on a year proof passed: %'", "'(3) a refusal saved a successor or a qualification'",
    "'(4) rank 2 reached the scope route: % %'", "'(4) rank 2 reached the fee registration route: % %'", "'(4) rank 2 reached the case qualifier: % %'",
    'CF-DBTEST-PASSED s2104']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
