// Guards: COORD-S1 release 97 §4 (Engine-ReaderGateMaintenance; PC 07:16 on s2106): a case switch-on requires exactly one saved, matched result
// for every bound evidence id, each with the saved case's must-be-empty designation as a JSON boolean.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217196300_cf247_s2113_switch_on_results_one_to_one.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2113_switch_on_results_one_to_one.sql', 'utf8')

test('the live switch-on check is edited where it was read', () => {
  expect(code).toContain("'security.mapping_case_switch_v1(uuid,text,integer,text,timestamptz)'::regprocedure, '7b1c4d9b063bce889f16bcb2853ba130',")
})

test('results one to one with the bound ids, and the saved designation', () => {
  expect(code).toContain('when cardinality(v_bound) = 0 or cardinality(v_bound) <> (select count(distinct e) from unnest(v_bound) e)')
  expect(code).toContain("or jsonb_array_length(mr -> 'results') <> cardinality(v_bound)")
  expect(code).toContain("or array(select x ->> 'evidence_id' from jsonb_array_elements(mr -> 'results') x order by 1) is distinct from v_bound")
  expect(code).toContain("then 'CASE_RESULTS_NOT_ONE_TO_ONE'")
  expect(code).toContain('pipeline.mapping_qualify_cases_all_v1 c')
  expect(code).toContain("and c.must_be_empty = (case when jsonb_typeof(x -> 'must_be_empty') = 'boolean' then (x ->> 'must_be_empty')::boolean end)))")
  expect(code).toContain("then 'CASE_DESIGNATION_DIFFERS'")
})

test('the rolled-back database test covers the control and every refusal', () => {
  for (const k of ["'(1) a live qualification is refused by the new checks: % %'", "'(2) results = [] switched on: %'",
    "'(3) a missing and duplicate result switched on: %'", "'(4) a duplicate result switched on: %'", "'(5) a swapped result switched on: %'",
    "'(6) a differing designation switched on: %'", "'(6) a designation that is not a JSON boolean switched on: %'", 'CF-DBTEST-PASSED s2113'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
