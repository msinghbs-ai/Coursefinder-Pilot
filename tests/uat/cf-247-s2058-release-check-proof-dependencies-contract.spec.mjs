// Guards: CF-247 s2058 MAINT-05 release check proof dependencies (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC-V743-ACCEPT-0025): each field's proof code is dated by the D74 declarations that changed or removed any function in its dependency closure (found from the comparison functions, transitively, never entering another field's proofs); comparisons of jobs whose mapping is not active now count as neither current nor stale and are reported as inactive_mapping_jobs
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217185300_cf247_s2058_release_check_proof_dependencies.sql', 'utf8')
test('s2058: dependency closure, removed keys, active mappings only', () => {
  for (const s of ["with recursive dl as", "c.name ~ '^d74_proof_compare(_rows)?_v[0-9]+$'", "position(m.name || '(' in src.src) > 0",
                   "where not exists (select from f o where o.field <> dep.field and m.name ~ ('^d74_' || o.stem || '_proofs'))",
                   "jsonb_object_keys(dl.manifest || coalesce(dl.prev, '{}'::jsonb))", "security.d74_job_read_active_module_v1(k.provider_id, k.job_id, k.field) active",
                   "filter (where x.current_sha and x.active_map) jobs", "'inactive_mapping_jobs', e.inactive", "if md5(d) <> '308588f14af7d287ea3c150395eadb63'"]) expect(M).toContain(s)
  expect(M).not.toMatch(/insert into pipeline\.|update pipeline\.|^\s*(drop|delete|truncate)\b/im)
})
