// Guards: CF-247 s2056 Engine-IntakeTitleIdentityParity (Platform Admin approval by name, PC-V743-AU53-30, Admin #3739): one intakes-only title identity rule for the protected D74 intake proof and the candidate path (no printed CRICOS; active profile identity.rule cricos_or_title; exactly one exact-title course and no other basis; an address course code must identify the same course); D74 uses it only where the shared page resolver found no course; the shared resolver (fees, deadlines) is unchanged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217185200_cf247_s2056_intake_title_identity_parity.sql', 'utf8')
test('s2056: one rule, both paths, intakes only, shared resolver untouched', () => {
  for (const s of ["create or replace function security.d74_intake_title_identity_v1(", "nullif(btrim(coalesce(p_printed_cricos, '')), '') is null",
                   "#>> '{identity,rule}', '') = 'cricos_or_title'", "having count(distinct t.course_id) = 1 and not exists (select from t where t.basis is distinct from 'exact_title')",
                   "pages0 as (select * from security.d74_course_pages_v1(p_provider,p_job))", "where p0.course_id is null) tt on true",
                   "where p_field = 'intakes' and not exists (select from printed_code) and tt.course_id is not null",
                   "if md <> 'b8e8561f7f87c2c58b18871c79447c6d'", "if md <> 'cf6cfbf66d55923571eeb87da0007f4f'"]) expect(M).toContain(s)
  expect(M).not.toMatch(/create or replace function security\.d74_course_pages_v1/i)
  expect(M).not.toMatch(/update pipeline\.|insert into pipeline\./i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
