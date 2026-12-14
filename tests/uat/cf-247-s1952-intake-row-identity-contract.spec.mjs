// Guards: Engine-IntakeRowIdentity (Platform Admin named approval, 14 Dec 2026 13:58, PC-V73-20261214-12): a new intake proof ordinal is queued for the course the intake writer itself resolves for its page; no match or a contradictory match stays unresolved; nothing is reassigned or replayed.
// CF-247 s1952. supabase/migrations/20261217080000_cf247_s1952_engine_intake_row_identity.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217080000_cf247_s1952_engine_intake_row_identity.sql', 'utf8')
const S1945 = fs.readFileSync('supabase/migrations/20261217010000_cf247_s1945_engine_proof_to_admission_correction.sql', 'utf8')
const body = (s) => { const i = s.indexOf('create or replace function security.admit_ready_tick_v1'); const j = s.indexOf('$f$', i) + 3; return s.slice(j, s.indexOf('$f$', j)) }

test('guarded replace of the s1945 tick; only step 3 changes; the D74 build key is checked unchanged', () => {
  expect(M).toMatch(/^-- Replaces: security\.admit_ready_tick_v1 \(prosrc md5 6061680bdbf4bb09d637ace978a997c2/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M).toContain("if v is distinct from '6061680bdbf4bb09d637ace978a997c2' then raise exception")
  expect(M).toContain("raise exception 's1952: the D74 build key moved'")
  expect((M.match(/create or replace function/g) || []).length).toBe(1)
  // the body outside step 3 is byte for byte the s1945 body
  const before = body(S1945), after = body(M)
  const cut = (s) => s.slice(0, s.indexOf('  with n as (\n    select i.id, i.evidence_id')) + s.slice(s.indexOf('  get diagnostics v_resolved'))
  expect(cut(after)).toBe(cut(before))
})

test('step 3: intake ordinals take the writer identity (printed course code, exactly one active course of the university); others keep the page binding', () => {
  const b = body(M)
  expect(b).toContain("case when n.field = 'intakes' and n.source = 'proved_row' then")
  expect(b).toContain("upper(btrim(cr.registration_code)) = upper(x.output->>'cricos')")
  expect(b).toContain("cc.provider_id = n.provider_id and cc.lifecycle_status = 'active'")
  expect(b).toContain('having count(distinct cc.id) = 1)')
  expect(b).toContain("from pipeline.coverage_course_pages p where p.evidence_id = n.evidence_id and p.status = 'bound') end course_id")
  // only new, unchecked items are resolved: no retroactive reassignment
  expect(b).toContain("where i.state = 'ready' and i.course_id is null and not i.course_checked")
  // the writer's own identity, as the intake writer computes it
  const writer = fs.readFileSync('supabase/migrations/20261213144000_cf247_s1730_d74_verified_intakes.sql', 'utf8')
  expect(writer).toContain("where lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=upper(result.output->>'cricos')")
  expect(writer).toContain('having count(distinct c.id)=1')
})
