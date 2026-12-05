// Guards: CF-247 s1656 (COORD-189, -192; C44, C77): qualify_v2 judges fees and intakes on their own (modules_passed; a draft is saved when either passes) with the basis-aware fee compare (total = annual x full-time years; below one year, annual and total are the whole-course fee); the service activation refuses MODULE_NOT_PASSED; security.provider_extra_domain_service_v1 approves a university's own extra domain for Coordination and refuses third-party hosts; a refused daily start is not the day's run
// CF-247 s1656. supabase/migrations/20261213101000_cf247_s1656_per_module_qualify.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213101000_cf247_s1656_per_module_qualify.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1656/per-module-tests.sql', 'utf8')

test('governance: pre-checks, exact replacements, service-only grants, nothing dropped', () => {
  for (const h of ["not like '87062d59%'", "not like '220c2576%'", "not like '789bed67%'"]) expect(M).toContain(h)
  expect(M).toContain('grant execute on function security.provider_extra_domain_service_v1(uuid, text, text) to service_role;')
  expect(M).toMatch(/^-- Replaces: security\.uni_adapter_mapping_qualify_v2/m); expect(M).toMatch(/^-- Retires: the all-modules-or-nothing qualification save/m)
  const code = M.replace(/\$(function|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('per-module pass and the basis-aware fee compare', () => {
  expect(M).toContain("v_pass := coalesce(v_fee_pass, false) or coalesce(v_int_pass, false);")
  expect(M).toContain("'modules_passed', to_jsonb(array_remove(array[case when v_fee_pass then 'fees' end, case when v_int_pass then 'intakes' end], null)),")
  expect(M).toContain("when 'weeks' then co.duration_value / 52 when 'months' then co.duration_value / 12")
  expect(M).toContain("or (pb = 'total' and cp = 'year' and fy is not null and abs(pa - ca * fy) <= greatest(fy, 1))")
  expect(M).toContain("and not (fy is not null and fy < 1 and pb in ('year', 'total') and cp in ('year', 'total'))")
  expect(M).toContain("'fee_basis_agree', ")
})

test('the service, the extra domain path and the daily retry', () => {
  expect(M).toContain("when r ? 'modules_passed' and not (r->'modules_passed' ? p_module) then 'MODULE_NOT_PASSED'")
  expect(M).toContain("if security.third_party_host_v1('https://' || v_d) then")
  expect(M).toContain("jsonb_build_object('actor', 'coordination', 'provider_id', p_provider, 'domain', v_d, 'reason', btrim(p_reason))")
  expect(M).toContain("and coalesce(y.report->>'stop', '') not like 'START_REFUSED%'")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1656 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'MODULE_NOT_PASSED'", "'THIRD_PARTY_HOST'", "'START_REFUSED: s1656 test'", "r->'modules_passed'"]) expect(CASES).toContain(s)
})
