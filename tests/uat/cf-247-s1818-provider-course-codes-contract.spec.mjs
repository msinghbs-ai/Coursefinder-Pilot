// Guards: CF-247 s1818 (COORD-20261208-434, a follow-on to item 5 / s1804; GOLD2): the university's own course codes are stored as course identifiers (provider_course_code) from each course's bound official page address, by the mapping's identity.course_code_pattern or the provider's reader rule all.course_code_patterns; a code on two courses or two codes for one course is kept for a person and never stored; nothing deleted; no consumer API change
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213249000_cf247_s1818_provider_course_codes.sql', 'utf8')

test('the pattern: the mapping first, then the provider reader rule; codes stored from bound pages, conflicts kept and never stored', () => {
  for (const s of ["('all', 'course_code_patterns', 'University course code patterns',", "nullif(btrim(security.reader_rule_v1(p_provider, 'all', 'course_code_patterns', '[]'::jsonb) ->> 0), ''))",
    "raise exception 's1818 pre-check: mapping_course_code_pattern_v1'", "if v_re !~ '\\((?!\\?)' then",
    "if r.courses_for_code > 1 or r.codes_for_course > 1 or (r.held_by is not null and r.held_by <> r.course_id) then",
    "insert into pipeline.course_identity_conflicts (provider_id, schedule_key, code, title, kind, course_id, detail)",
    "values (r.course_id, p_provider, 'provider_course_code', r.code, false, now())", "on conflict (provider_id, scheme, identifier) do nothing;",
    "grant execute on function public.svc_provider_course_codes_refresh_v1(uuid) to service_role;"]) expect(M).toContain(s)
})

test('nothing deleted or moved, nothing on the consumer API; the rehearsal covers VU and CQU', () => {
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/update catalogue\.course_identifiers i set (course_id|identifier|scheme)/)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  const F = fs.readFileSync('tests/fixtures/s1818/s1818-tests.sql', 'utf8')
  expect(F).toContain("(('AGID', '085260K'), ('NGPM', '084871B'), ('LGML', '096290B'))")
  expect(F).toContain("x.code = 'CL91' and x.kind = 'code_on_several_course_pages'")
})
