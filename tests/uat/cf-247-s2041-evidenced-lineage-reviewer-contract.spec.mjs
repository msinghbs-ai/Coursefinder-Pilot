// Guards: CF-247 s2041 MAINT-03 evidenced lineage and auditable reviewer (Engine-ReaderGateMaintenance, Platform Admin approval admin #3498; PC-V743-ACCEPT-1825, -1922): a new mapping version records its module bases (insert trigger from the active pointers); the grouped review takes the parent only from that record (parent_not_evidenced otherwise, fail closed) and counts only a module qualification naming a real actor (qualifier_not_auditable otherwise); self-qualified, stale, expired and other-build checks unchanged; grouped activation unchanged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217183900_cf247_s2041_evidenced_lineage_reviewer.sql', 'utf8')
test('s2041: recorded base, real reviewer, fail closed', () => {
  for (const s of ['add column if not exists base_versions jsonb', 'before insert on pipeline.uni_adapter_mapping_versions',
                   "when not s.base_recorded then 'parent_not_evidenced'", "when s.q_id is null then 'qualifier_not_auditable'",
                   "'parent', case when j.current_base then j.base ->> 'digest' end", "if md <> 'd849a3d49a934c700487160ed7e0dffa'"]) expect(M).toContain(s)
  expect(M).not.toMatch(/^\s*(drop table|delete|truncate)/im)
})
