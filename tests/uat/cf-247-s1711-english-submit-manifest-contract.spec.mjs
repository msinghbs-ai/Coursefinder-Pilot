// Guards: COORD-279. English page-text qualification takes its version and checksum from the persisted job manifest after a single-mapping submission.
import { readFileSync } from 'node:fs'
import { test, expect } from '@playwright/test'

test('a single explicit mapping is versioned in the manifest and verified by the qualifier', () => {
  const read = path => readFileSync(path, 'utf8')
  const writer = read('supabase/migrations/20261213059000_cf247_s1593_c1_c2_job_contract.sql')
  const qualifier = read('supabase/migrations/20261213127500_cf247_s1711_entry_scholarship_comparisons.sql')
  expect(writer).toContain("coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping') mp")
  expect(writer).toContain('where v.provider_id = pv.pid and v.mapping = pv.mp')
  expect(writer).toContain("encode(sha256(convert_to(pv.mp::text, 'UTF8')), 'hex')")
  expect(qualifier).toContain('jsonb_array_elements(manifest.mappings)')
  expect(qualifier).toContain("mp->>'mapping_version'=p_version::text and mp->>'mapping_sha256'=sig")
  const regression = read('tests/fixtures/s1711/english-submit-manifest.sql')
  expect(regression).toContain("public.svc_ondemand_submit_v1(provider,'page_text_v1',sample,'module-qualification',mapping")
  expect(regression).toContain('manifest.mappings @> jsonb_build_array(')
  expect(regression).toContain("not(seen @> sample)")
})
