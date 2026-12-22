// Guards: COORD-S1 release 137 (P0, Flinders intakes, 22 Dec 2026 14:28; Engine-Writers): the two intake writers name a course on a combined
// page by its own code in the read's signed cricos_codes only when security.course_page_check_v1 passes for the course and page; the primary-code
// rule is unchanged and every other refusal stays.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200600_cf247_s2156_intake_writers_combined_page_codes.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const T = fs.readFileSync('supabase/tests/s2156_intake_writers_combined_page_codes.sql', 'utf8')

test('edited against the definitions read; both writers use the combined-page identity test', () => {
  expect(code).toContain("'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '06e7c743e6c955e3e9a14c48df276a9b'")
  expect(code).toContain("'security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure, 'd713a39fa6e5acd168b59d393ff98d46'")
  expect(code).toContain('security.intake_read_names_course_v1(z.course_id, z.course_code, z.output, z.url)')
  expect(code).toContain('security.intake_read_names_course_v1(g.course_id, c.course_code, res.output, g.url)')
})

test('the helper keeps the primary rule and needs a non-blank own element and a passing page check', () => {
  const fn = code.split('$fn$')[1]
  expect(fn).toContain("if upper(coalesce(p_output->>'cricos', '')) = upper(p_code) then return true; end if;")
  expect(fn).toContain("if jsonb_typeof(p_output->'cricos_codes') is distinct from 'array' then return false; end if;")
  expect(fn).toContain("where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '' and upper(btrim(x #>> '{}')) = upper(btrim(p_code))")
  expect(fn).toContain("return coalesce(security.course_page_check_v1(p_course, p_url) ->> 'verdict', '') = 'pass';")
  expect(code).toContain('revoke all on function security.intake_read_names_course_v1(uuid, text, jsonb, text) from public, anon, authenticated;')
})

test('the rolled-back test carries the nine, the controls and the 17 rows', () => {
  for (const k of ["'(1) % is not named by its combined page read (page check %)'", "'(2) the shared_page control 045234K was named'",
    "'(2) 004716J, absent from cricos_codes, was named'", "'(2) a [null] cricos_codes named %'", "'(2) a primary-code read no longer names its course'",
    "'(3) % dated 2027 rows for the nine, expected 17: %'", "'(3) the shared_page control 045234K was written'",
    "raise exception 'CF-DBTEST-PASSED s2156"]) expect(T).toContain(k)
})

test('no catalogue value in the migration, no value written, nothing dropped, no consumer API, Decision 260 lines', () => {
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b/)
  expect(code).not.toMatch(/https?:\/\//)
  const outside = code.replace(/\$fn\$[\s\S]*?\$fn\$/g, '').replace(/\$f\$[\s\S]*?\$f\$/g, '').replace(/\$rb\$[\s\S]*?\$rb\$/g, '')
    .replace(/\$(o|n)[a-z]\$[\s\S]*?\$(o|n)[a-z]\$/g, '')
  expect(outside).not.toMatch(/^\s*(drop|delete|truncate|insert|update)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
