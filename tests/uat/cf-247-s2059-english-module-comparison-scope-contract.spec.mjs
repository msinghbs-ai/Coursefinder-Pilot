// Guards: CF-247 s2059 Engine-EnglishModuleComparisonScope (Platform Admin approval by name, COORD-S1 release 37, admin #3762): English module qualification counts only cases the module under test can read (the evidence role of the job's route — pages its mapping names for a policy read, the course's own page for a fields read — or a configured English companion page; the reporting year; an international course); other receipts are reported as out_of_route with a reason and kept out of cases, coverage and agreement; minimums unchanged; nothing is activated
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217185400_cf247_s2059_english_module_comparison_scope.sql', 'utf8')
test('s2059: English cohort in route only, out_of_route reported, minimums untouched', () => {
  for (const s of ['create or replace function security.english_case_route_v1(', "p_route = 'page_text_v1'", "p_route = 'fields_v1'",
                   "'english', 'companion_pages'", "'not_reporting_year'", "'audience_not_applicable'", "'other_evidence_role'",
                   "if p_module='english' then", "'verdict','out_of_route'", "'out_of_route',v_out", "if md5(d) <> '22da1a10ec53d45b66a87a9a818ce32a'"]) expect(M).toContain(s)
  const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
  expect(code).not.toMatch(/compare_min_cases'?,\s*[0-9]|platform_toolset_settings|mapping_module_activate|update pipeline\.|insert into pipeline\./i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
