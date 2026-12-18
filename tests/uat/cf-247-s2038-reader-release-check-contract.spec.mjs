// Guards: CF-247 s2038 MAINT-05 reader image release safeguard (Platform Admin approval admin #3498, #3664 gated deployment; PC-V743-AU53-26): before a reader build is confirmed as intended, a read-only check names the intended and running builds, jobs off the intended build, in-flight jobs, equivalence evidence by field on the intended, running and candidate builds, failures by route and container-only fields, and answers blockers; it confirms, writes and starts nothing; its look-back is a setting
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217183600_cf247_s2038_reader_release_check.sql', 'utf8')
test('s2038: the release check reads and answers blockers only', () => {
  for (const s of ["'running_build_differs_from_intended'", "'jobs_in_flight'", "'equivalence_has_unequal_jobs'", "'no_equivalence_evidence_on_candidate'",
                   "security.pipeline_num_v1('reader.release_check_hours', 48)", 'language plpgsql stable security definer']) expect(M).toContain(s)
  const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
  expect(code.slice(code.indexOf('create or replace function'))).not.toMatch(/insert into|update |delete |reader_build_confirm_v1\(|net\.http/i)
})
