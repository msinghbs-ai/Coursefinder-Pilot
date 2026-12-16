// Guards: CF-247 s1974 Engine-ContainerExecutionBoundary per-field proof fingerprint (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03 item 6; S2-Build-Reader #3310): each field's proof is checked against its own fingerprint under its module's active mapping; a proof made before field fingerprints keeps the whole-snapshot fingerprint (nothing goes stale by this release); a job that did not read the active mapping, or a fee or English proof whose module has no explicitly active version, is held mapping_not_active; an earlier reading is reused only with the fingerprints in force; the D74 build key is kept
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217173000_cf247_s1974_ecb_field_fingerprint.sql', 'utf8')
const TS = fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8')

test('field fingerprint: one per field, the legacy fingerprint still accepted, the mapping gate, reuse only on current fingerprints, the build key kept', () => {
  expect(MIG).toContain("r := r || jsonb_build_object('field_shas', security.d74_field_shas_v1(r));  -- ECB: after rules_sha, which stays as it was")
  expect(MIG).toContain("r := r || jsonb_build_object(m.field, jsonb_build_array(s->'field_shas'->>m.field, v_legacy->>'rules_sha'));")
  expect(MIG).toContain("then return 'mapping_not_active'; end if;")
  // SS-Programme-Control #3336: fee and English proofs fail closed when the module has no explicitly active version (no fall-through to equivalence)
  expect(MIG).toContain("if p_field in ('fees', 'english') and not (exists (select from pipeline.mapping_module_state st where st.provider_id = p_provider and st.module = p_field")
  expect(MIG).toContain("and coalesce(security.d74_job_mapping_active_v1(p_provider, p_job, p_field), false))")
  expect(MIG).toContain("('mapping_not_active', 'proof', 'policy_hold', 'S1-Build',")
  expect(MIG).toContain("perform security.d74_build_declare_v1('s1974 ECB per-field proof fingerprint (S2-Build-Reader #3310): declares its own security.d74_* bodies; key kept', false);")
  expect(MIG).toContain("if exists (select from security.d74_build_drift_v1()) then raise exception 's1974 read-back: build drift is not empty after the declaration'; end if;")
  expect(MIG).toContain("and fn not like 'd74_course_monitor_scope_v1(%';")
  expect(TS).toContain('return { version: D74_PROOF_VERSION, rules_sha: s.rules_sha ?? null, ...(s.field_shas ? { field_shas: s.field_shas } : {}), year,')
})
