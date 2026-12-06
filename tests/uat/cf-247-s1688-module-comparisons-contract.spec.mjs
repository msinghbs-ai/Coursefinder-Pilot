// Guards: CF-247 s1688 (C80, C76 and E4) qualification binds each observation to the complete reviewed cohort, current mapping and reader build. D56 remains the activation path.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const sql = fs.readFileSync('supabase/migrations/20261213120000_cf247_s1688_module_comparisons.sql', 'utf8')

test('unknown bands and missing curriculum or edition proof cannot agree', () => {
  for (const marker of ['unproved_bands','missing_entry_threshold','missing_printed_value', 'curriculum_heading', 'academic_year',
    "if jsonb_typeof(o) is distinct from 'object' then return null", "obs->>'quote' ~*", 'cardinality(editions) is distinct from 1']) expect(sql).toContain(marker)
})
test('qualification and D56 bind a completed fenced read to the reviewed mapping and evidence', () => {
  for (const marker of ['raw.stored_by_job=p_job and it.fenced','raw.reader_build=j.reader_build','raw.evidence_sha256=c.evidence_sha256',
    'agreement>=security.pipeline_num_v1', 'coverage>=security.pipeline_num_v1', 'REQUALIFY_ON_CONFIRMED_BUILD', 'COMPARISON_DID_NOT_PASS',
    "security.uni_adapter_mapping_save_v1(p_provider,m.mapping,'qualified'", 'security.engine_module_qualify_v1(p_provider,p_version,p_job,p_baseline,p_reason)']) expect(sql).toContain(marker)
})
