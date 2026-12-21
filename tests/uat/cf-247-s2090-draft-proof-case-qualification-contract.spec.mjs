// Guards: COORD-S1 release 85 (P0, 20 Dec 2026; Engine-ReaderGateMaintenance, D74 check machinery): a draft container test is proved with
// the rules of the mapping it ran (the active pipeline unchanged), and a version can qualify against submitted test cases (every case matches
// and every proof check passes).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192300_cf247_s2090_draft_proof_and_case_qualification.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2090_draft_proof_cases.sql', 'utf8')

test('the draft snapshot is generated from v1 with the mapping-aware rule read and calendar; the active path still calls v1', () => {
  expect(code).toContain("'59bbe60243fc515c66aa561799fb37b2'")
  expect(code).toContain("v_def := replace(v_def, 'security.reader_rule_v1(p_provider, ', 'security.reader_rule_in_mapping_v1(p_provider, p_mapping, ');")
  expect(code).toContain("coalesce(p_mapping -> 'calendar', security.d74_active_mapping_v1(p_provider, 'intakes') -> 'calendar')")
  expect(code).toContain("'fffcaf7533d245e35985b744a5f3a23d'")
  expect(code).toContain('select x.pid, case when p_mapping is null')
  expect(code).toContain('then security.d74_proof_snapshot_v1(x.pid, v_year,')
  expect(code).toContain('else security.d74_proof_snapshot_v2(x.pid, v_year,')
  expect(code).toContain("(security.d74_proof_snapshot_v2(p, 2027, null, null) - 'registrations') is distinct from (security.d74_proof_snapshot_v1(p, 2027, null) - 'registrations')")
})

test('the cases baseline: cases table and setter, typed matching, proof checks, logged and saved like the other baselines', () => {
  expect(code).toContain('create table if not exists pipeline.mapping_qualify_cases (')
  expect(code).toContain('comment on table pipeline.mapping_qualify_cases is')
  expect(code).toContain("if p_baseline = 'cases' then return security.uni_adapter_mapping_qualify_cases_v1(p_provider, p_version, p_job, p_reason); end if;")
  expect(code).toContain("v_bad_when_true text[] := array['domestic_view', 'excluded', 'bands_differ', 'block_incomplete', 'year_disclaimer'];")
  expect(code).toContain("elsif (o -> 'fee' ->> 'amount')::numeric is distinct from (c.expected ->> 'amount')::numeric then why := 'amount differs';")
  expect(code).toContain("where got @> ex)) then")
  expect(code).toContain("values ('engine', 'mapping_qualify_cases',")
  expect(code).toContain("select p_provider, p_version, x, 'cases', p_job, j.reader_build, j.settings_sha256, r,")
  expect(code).toContain("perform security.d74_build_declare_v1('s2090 Engine-ReaderGateMaintenance (release 85): draft-aware proof snapshot; key kept', false);")
})

test('the rolled-back database test covers both parts', () => {
  for (const k of ["'v2 without a mapping differs from v1'", "'matching intake case: %'", "'wrong intake case: %'", "'negative case passed: %'", "'matching fee case: %'", "'wrong fee case: %'", 'CF-DBTEST-PASSED s2090']) expect(DBT).toContain(k)
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
