// Guards: CF-247 s1429 (PC-20261130-1406-ALL-LANES DW-06.N1 / DW-03.N1): the record trace shows each course's governed admission lineage, read only (L1 register editions with evidence hash, registered fees with currency, register row state, retirements, destination gate; L4 decisions with GDAM provenance; locks; open refresh)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261204051000_cf247_s1429_gdam_course_lineage_trace.sql'), 'utf8')
const fn = mig.slice(mig.indexOf('create function security.gdam_course_lineage_v1'), mig.indexOf('comment on function security.gdam_course_lineage_v1'))

test('the record trace gains governed_admission from its read definition, nothing else changes', () => {
  expect(mig).toContain("'e8d19f4244f898c239f25aac1a6f8bda'")
  expect(mig).toContain("$n$'fields', v_out, 'governed_admission', security.gdam_course_lineage_v1(v_course.id),  -- s1429$n$")
  expect(mig).toMatch(/the anchor in % does not occur exactly once/)
})

test('read only, every source-authority part present, bounded', () => {
  expect(fn).toMatch(/returns jsonb language sql stable security definer/)
  expect(fn).not.toMatch(/\b(insert|update|delete)\b/i)
  for (const k of ["'regulatory'", "'editions'", "'evidence_sha256'", "'registered_fees'", "'currency'", "'register_row'", "'retirements'", "'destination'",
                   "'regulatory_admission_released'", "'decisions'", "'system_actor'", "'gdam'", "'pending_items'", "'manual_locks'", "'search_refresh_open'"]) expect(fn).toContain(k)
  expect((fn.match(/limit 10/g) || []).length).toBe(2)
  expect(mig).toContain('revoke all on function security.gdam_course_lineage_v1(uuid) from public, anon, authenticated, service_role')
  expect(mig).not.toMatch(/cron\.schedule|create table|alter table|grant execute/i)
})
