// Guards: COORD-S1 release 89 item 3 (Engine-ReaderGateMaintenance; SS-Programme-Control 00:21 P0 hold on s2090): case qualification is bound
// to the exact provider, module, mapping version, module digest, evidence, reader build and finished job; positives alone, an empty proof map,
// cross-scope and stale cases never pass; a draft qualifies as a successor without an existing module row and the active mapping is kept.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193000_cf247_s2097_case_qualification_binding.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2097_case_qualification_binding.sql', 'utf8')

test('the job is the draft\'s own: this version in its manifest, on the intended confirmed reader build (definition pinned)', () => {
  expect(code).toContain("'cdccd306e122c3c2addea968078736a6'")
  expect(code).toContain("where mf.job_id = p_job and mm->>'provider_id' = p_provider::text and mm->>'mapping_version' = p_version::text limit 1;")
  expect(code).toContain("v_build := security.reader_build_intended_v1()->>'build';")
  expect(code).toContain("if v_build is null or j.reader_build is distinct from v_build then")
})

test('each case is in scope and current; positives alone and empty proof maps never pass; declared period and year are checked', () => {
  expect(code).toContain("why := 'cross-scope: the case evidence is not an item of this job';")
  expect(code).toContain("why := 'cross-scope: the case evidence is not a bound page of this university';")
  expect(code).toContain("why := 'stale: the case was set for another module digest';")
  expect(code).toContain("why := 'empty proof checks (no vacuous pass)';")
  expect(code).toContain("'passed', v_pos > 0 and v_neg > 0 and not exists")
  expect(code).toContain("why := 'the case does not state the period and year the draft declares';")
})

test('a case records its module digest; a passing draft is saved as a qualified successor with its module result', () => {
  expect(code).toContain("'07a4a45b2d23a6578e98740c2d009bcc'")
  expect(code).toContain('alter table pipeline.mapping_qualify_cases add column if not exists mapping_module_sha256 text;')
  expect(code).toContain('security.mapping_module_digest_v1(p_provider, p_version, p_module))')
  expect(code).toContain("v_target := (v_save ->> 'version')::int;")
  expect(code).toContain("'binding', jsonb_build_object('provider_id', p_provider, 'module', m, 'version', p_version, 'module_digest', v_dig, 'job', p_job,")
})

test('the rolled-back database test covers every refusal and the bound pass', () => {
  for (const k of ["'a job that did not read the version was accepted'", "'a job on another reader build was accepted'", "'positives alone passed: %'",
    "'cross-scope or stale cases matched: %'", "'an empty proof map passed: %'", "'a case without the declared period and year matched: %'",
    "'a bound draft did not qualify: %'", "'the active mapping changed before activation'", 'CF-DBTEST-PASSED s2097']) expect(DBT).toContain(k)
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
