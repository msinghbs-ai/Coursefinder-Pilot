// Guards: COORD-S1 release 130 (P0, 22 Dec 2026 07:27; Engine-ReaderGateMaintenance): a page whose signed read prints the course's own active CRICOS
// registration (any form, seven digits too) passes the E16 page check as printed_own_code, so a CRICOS-proved rebind is not refused; and a title
// identity on a page that prints only other courses' CRICOS codes is not kept as healthy by the s1988 rebind guard.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200300_cf247_s2153_printed_own_cricos_registration.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2153_printed_own_cricos_registration.sql', 'utf8')

test('the check: printed_own also accepts the course\'s own active CRICOS registrations; k.own is unchanged for its other rules', () => {
  expect(code).toContain("'be3b8f7ddc38a3bf95b4f56049218156'")
  expect(code).toContain("where cr.course_id = p_course and lower(cr.scheme) = 'cricos' and cr.status = 'active'")
  expect(code).toContain("= any (k.own || k.cricos), false))) printed_own,")
  expect(code).not.toMatch(/\(t\.tokens && k\.cricos\)|k\.cricos\)\) other_code/)
})

test('the rebind guard: a title identity contradicted by the page\'s printed codes is not healthy; read through the same check and the configured title bases', () => {
  expect(code).toContain("'0e8dc175f74a60229125cb7ddda78050'")
  expect(code).toContain("security.pipeline_list_v1('binding.title_identity_bases', '[]'::jsonb)")
  expect(code).toContain("and cardinality(k.cricos) > 0 and jsonb_typeof(pp.printed_codes) = 'array'")
  expect(code).toContain("when ev.title_over_other_code and not ev.code_proved then array['refuse', 'printed_other_code',")
  expect(code).toContain("security.course_page_check_v1(g.course_id, g.url, null, g.identity_basis)")
  expect(code).toContain("and not coalesce(ck.v ->> 'verdict' = 'refuse' and ck.v ->> 'rule' = 'printed_other_code', false))")
  expect(code).toContain('fragment % must occur exactly once')
})

test('no catalogue value, nothing dropped or deleted, no consumer API, Decision 260 lines', () => {
  expect(code).not.toMatch(/monash|0100729|110786A|B7001|https?:\/\//i)
  const outside = code.replace(/\$o\$[\s\S]*?\$o\$/g, '')
  expect(outside).not.toMatch(/^\s*(drop|delete|truncate|update|insert)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the rolled-back test proves the contradicted title binding, the s1988 regression, the own page, the relink and the old page', () => {
  for (const k of ["'(1) the exact-title binding contradicted by its page''s printed code was kept: %'", "'(2) the CRICOS-proved healthy binding was not kept: %'",
    "'(3) the own page is not passed by printed_own_code: %'", "'(4) the rebind did not relink by CRICOS: %'", "'(5) the old page''s stored copy proves 0100729'",
    "'(6) a CRICOS identity is refused printed_other_code: %'",
    "raise exception 'CF-DBTEST-PASSED s2153"]) expect(DBT).toContain(k)
})
