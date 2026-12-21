// Guards: COORD-S1 release 94 §1 (P0) and S3-Build QA-9 21 Dec 2026 (Engine-ReaderGateMaintenance): a passed cases qualification of an exact
// version and module is switched on by its case results, re-checked against its own job with today's rules; fee positives hold audience and
// year disclaimer as JSON booleans; the case scope resolves active course identity before a binding counts.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217194100_cf247_s2106_case_switch_on.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2106_case_switch_on.sql', 'utf8')

test('the live bodies are replaced only where they were read', () => {
  for (const s of ["('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, '00422f5a97ffb4b058859def55ba98b3')",
    "('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure, 'a1ebfa2734063cd003c47bd125a828af')",
    "('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure, '92a86f19aa0edea68abfb5eaeb74ce43')"]) expect(code).toContain(s)
})

test('the switch-on reads the case results of a cases qualification, never agreement figures', () => {
  expect(code).toContain("r_case := case when p_module in ('fees', 'intakes') then security.mapping_case_switch_v1(p_provider, p_module, p_version, v_build, v_conf.confirmed_at) end;")
  expect(code).toContain("elsif coalesce((r_case ->> 'applies')::boolean, false) then")
  expect(code).toContain("when r_case ->> 'why' is not null then r_case ->> 'why'")
  for (const why of ["'MODULE_NOT_PASSED'", "'CASES_DID_NOT_PASS'", "'BOUND_TO_OTHER_BUILD: '", "'QUALIFIED_BEFORE_BUILD_CONFIRMATION'", "'CASE_BINDING_MISMATCH'",
    "'DIGEST_NOT_THE_VERSIONS_OWN'", "'CASES_BELOW_MINIMUM: '", "'CASE_NOT_MATCHED'", "'CASE_SET_CHANGED'", "'CASE_RECHECK_FAILED: '"]) expect(code).toContain(why)
  expect(code).toContain("security.pipeline_num_v1('mapping.case_min_positives', 1)")
  expect(code).toContain("security.pipeline_num_v1('mapping.case_min_must_be_empty', 1)")
  expect(code).toContain('security.mapping_case_verdict_v1(p_provider, v_src, p_module, q.job_id, e::uuid)')
})

test('one verdict for the qualifier and the re-check; fee audience and disclaimer are required JSON booleans', () => {
  expect(code).toContain('vd := security.mapping_case_verdict_v1(p_provider, p_version, m, p_job, c.evidence_id);')
  expect(code).toContain("v_true := array['quote_on_page', 'aud_value', 'international_view']")
  expect(code).toContain("v_false := array['domestic_view', 'year_disclaimer'];")
  expect(code).toContain("where (pr -> 'checks' -> k) is distinct from 'false'::jsonb")
  expect(code).not.toContain('jsonb_each_text')
  for (const f of ['security.mapping_case_verdict_v1(uuid, integer, text, uuid, uuid)', 'security.mapping_case_switch_v1(uuid, text, integer, text, timestamptz)',
    'security.case_evidence_in_scope_v1(uuid, text, uuid)']) expect(code).toContain(`revoke all on function ${f} from public, anon, authenticated;`)
})

test('the case scope counts only active bindings and the stored identity must agree', () => {
  expect(code).toContain("join catalogue.courses co on co.id = g.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'\n                    where g.evidence_id = p_evidence and g.status = 'bound');")
  expect(code).toContain('if cardinality(v_ident) = 1 then return v_ident[1] = any (v_bound); end if;')
  expect(code).toContain('return cardinality(v_bound) = 1;')
})

test('the settings are labelled, ranged and named for their user (G2)', () => {
  for (const k of ["'mapping.case_min_positives'", "'mapping.case_min_must_be_empty'"]) expect(code).toContain(k)
  expect(code.match(/'security\.mapping_case_switch_v1 \(s2106\)'/g).length).toBe(2)
})

test('the rolled-back database test covers the switch-on, each refusal, every flag mutation, scope and the UTS controls', () => {
  for (const k of ["'(1) the case check refused: %'", "'(1) the switch-on refused: %'", "'(2) % was not refused as expected: %'", "'(2) % changed the active version'",
    "'failed_set', 'one_unmatched', 'other_build', 'intakes_only', 'other_job', 'digest', 'before_confirmation'", "'min_positives', 'min_must_be_empty', 'case_set_changed', 'recheck'",
    "array['international_view', 'target_year', 'quote_on_page', 'aud_value', 'period_allowed', 'basis_proved', 'domestic_view', 'year_disclaimer']",
    "array['remove', 'null', 'string', 'reverse']", "'(3) % of 32 flag mutations checked'", "'(4) a page bound to one course that prints another is in scope'",
    "'(4) an inactive binding is counted (% with it, % without it)'", "'(5) UTS intakes did not pass: %'", "'(5) a UTS non-job fees case was not refused as a non-job item'",
    'CF-DBTEST-PASSED s2106']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
