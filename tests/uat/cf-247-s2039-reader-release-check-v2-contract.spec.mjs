// Guards: CF-247 s2039 MAINT-05 reader image release check, corrected (Platform Admin approval admin #3498, #3664; PC-V743-ACCEPT-1825, -1922): the check separates pre-dispatch, post-dispatch transition and intended phases; drift is only work on a build that is neither intended nor the candidate; in-flight work is queued, dispatched or opened with a non-terminal reader job (terminal history is not); each D74 field's candidate equivalence uses the platform's build-scope rule (minimum jobs, all equal); container-only fields are named as waiting; failures are counted by cause; it reads only
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217183800_cf247_s2039_reader_release_check_v2.sql', 'utf8')
test('s2039: phases, active in-flight work, per-field equivalence by the platform rule', () => {
  for (const s of ["'post_dispatch_transition'", "'pre_dispatch'", "'candidate_is_intended'", "'unexplained_build_drift'", "'work_in_flight'",
                   "j.state not in ('done', 'failed', 'refused', 'stopped')", "where q.state in ('queued', 'dispatched')",
                   "security.pipeline_num_v1('d74.equivalence_min_jobs', 20)", "'clean', e.jobs >= v_min and e.unequal = 0", "'field_equivalence_below_minimum'",
                   "'container_only_waiting'", "'slot_busy_requeue_limit'", "if md5(pg_get_functiondef('security.reader_build_release_check_v1(text)'::regprocedure)) <> 'eb51f1221db1173b27261a8fe422cd4c'"]) expect(M).toContain(s)
  expect(M).not.toContain("q.state not in ('opened', 'failed')")
  const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
  expect(code.slice(code.indexOf('create or replace function'))).not.toMatch(/insert into|update |delete |reader_build_confirm_v1\(|net\.http/i)
})
