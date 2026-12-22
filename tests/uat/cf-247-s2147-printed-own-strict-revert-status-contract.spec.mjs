// Guards: S3-Build QA HOLDs of 22 Dec 2026 04:20:52 on #2482 (s2144, release 120 §3) and #2481 (s2143, release 116 §5(b)), taken at once as
// wrong-value faults (COORD-S1 releases 124 item 4 and 125 §2; Engine-ReaderGateMaintenance, Engine-EvidenceRefresh): the printed own code is
// judged on the newest eligible read only, a null, blank or other element is no proof, and a bind revert restores the saved status.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217199900_cf247_s2147_printed_own_strict_revert_status.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const T44 = fs.readFileSync('supabase/tests/s2144_check_printed_own_code.sql', 'utf8')
const T47 = fs.readFileSync('supabase/tests/s2147_revert_restores_status.sql', 'utf8')

test('edited against the definitions read; the newest read first; every element a non-blank own string', () => {
  expect(code).toContain("'security.course_page_check_v1(uuid,text,text,text)'::regprocedure, '9f88799b0dc9e84287b1b28f50ae15c3'")
  expect(code).toContain("'security.course_page_bind_copy_revert_v1(bigint,text)'::regprocedure, 'ee19c31c5cef7c2877b895771d71eb5d'")
  const newPp = code.split('$na$')[1]
  expect(newPp).not.toContain("jsonb_typeof(r.output -> 'cricos_codes') = 'array'")
  expect(newPp).toContain('order by r.recorded_at desc limit 1) z on true),')
  expect(code).toContain("where jsonb_typeof(x) is distinct from 'string' or btrim(x #>> '{}') = ''")
  expect(code).toContain("or not coalesce(lower(btrim(x #>> '{}')) = any (k.own), false))) printed_own,")
  expect(code).toContain("status = coalesce(nullif(a.detail #>> '{old,status}', ''), 'bound')")
})

test('the rolled-back tests carry the HOLD cases', () => {
  for (const k of ["'(3) [null] passed printed_own_code: %'", "'(4) [own, null] passed printed_own_code: %'", "'(5) [own] no longer passes: %'",
    "'(6) an older own-code read passed though the newest read prints no codes: %'"]) expect(T44).toContain(k)
  for (const k of ["'(1) the saved status mismatch was not restored: %'", "'(2) a legacy event did not put back bound: %'",
    "raise exception 'CF-DBTEST-PASSED s2147"]) expect(T47).toContain(k)
})

test('no value written, nothing dropped, no consumer API, Decision 260 lines', () => {
  const outside = code.replace(/\$f\$[\s\S]*?\$f\$/g, '').replace(/\$rb\$[\s\S]*?\$rb\$/g, '').replace(/\$(o|n)[a-z]\$[\s\S]*?\$(o|n)[a-z]\$/g, '')
  expect(outside).not.toMatch(/^\s*(drop|delete|truncate|insert|update)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
