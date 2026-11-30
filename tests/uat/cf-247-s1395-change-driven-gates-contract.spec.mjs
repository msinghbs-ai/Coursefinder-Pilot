// Guards: CF-247 s1395 (Platform Admin 30 Nov 2026 09:16, resource optimisation): the scoped search-document writer writes only rows that change, and the AI page-match preparation and the fee reader's course page scan skip runs through a change gate while their inputs are unchanged since a run that found no work, with a recheck setting as the safety net
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261202000000_cf247_s1395_change_driven_gates.sql'), 'utf8')

test('the three live definitions are guarded and the gate values are settings', () => {
  for (const m of ['5b45bbf1e39d9098d5f23de729418b2d', '23d433d2d730fc8d58ffb555a686ca44', '67b1b7db62dbd3c8e90053296f54a46a']) expect(mig).toContain(`'${m}'`)
  expect(mig).toMatch(/'change_gate\.on'[\s\S]{0,600}to_jsonb\(1\), 0, 1, 'on \(1\) or off \(0\)'/)
  expect(mig).toMatch(/'ai_match\.prepare_recheck_minutes'[\s\S]{0,600}to_jsonb\(30\), 2, 1440, 'minutes'/)
  expect(mig).toMatch(/'fees\.course_pages_recheck_minutes'[\s\S]{0,600}to_jsonb\(30\), 2, 1440, 'minutes'/)
  expect(mig).toMatch(/does not occur exactly once/)
  expect(mig).not.toMatch(/CF-RH/)
})

test('the scoped writer skips unchanged rows by the unscoped writer\'s rule plus the base search text', () => {
  expect(mig).toMatch(/where d\.course_id=s\.course_id\s+-- s1395[^\n]*\n\s+and \(d\.enrichment_content_hash is distinct from s\.enrichment_content_hash or d\.projection_version is distinct from 'course-v3' or d\.updated_at = now\(\)/)
  expect(mig).toMatch(/or d\.search_text is distinct from concat_ws\(/)
})

test('a gate skips only after a run that found no work, with an unchanged fingerprint, inside the recheck time', () => {
  expect(mig).toMatch(/g\.quiet_since is not null and g\.fingerprint = p_fingerprint\s+and g\.quiet_since > now\(\) - make_interval\(mins =>/)
  expect(mig).toMatch(/quiet_since, last_run_at, last_yield, runs, updated_at\)\s+values \(p_key, p_fingerprint, case when coalesce\(p_yield, 0\) = 0 then now\(\) end/)
  expect(mig).toContain("security.pipeline_num_v1('change_gate.on', 1) < 1")
  expect(mig).toContain("perform security.change_gate_record_v1('coverage-ai-match-prepare', v_fp, v_total)")
  expect(mig).toContain("perform security.change_gate_record_v1('fee-course-pages', v_fp, v)")
})

test('requests from the course page are not gated: the fee gate sits after part a', () => {
  const a = mig.indexOf("security.fee_course_pages_inputs_fp_v1();\n  if security.change_gate_skip_v1('fee-course-pages'")
  expect(a).toBeGreaterThan(0)
  expect(mig).toMatch(/then return v2; end if;\n  -- b\) course pages that show one international fee/)
})
