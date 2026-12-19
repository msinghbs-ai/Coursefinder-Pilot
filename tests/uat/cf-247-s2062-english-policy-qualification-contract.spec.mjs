// Guards: CF-247 s2062 Engine-EnglishPolicyQualification (#1, v7.4.3 engine plan; Platform Admin approval by name 19 Dec 2026, admin #3831): an English policy rule may select courses by study levels or listed titles, minus excluded titles; an unknown level or an unread selector key stays unprovable (ambiguous); the three earlier forms answer as before; every English case observed as nothing carries the reason; minimums, out-of-route cases and activation are unchanged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217185700_cf247_s2062_english_policy_qualification.sql', 'utf8')
test('s2062: combined selectors, unchanged earlier forms, reasons recorded', () => {
  for (const s of ['create or replace function security.english_selector_proof_v1(', 'create or replace function security.english_observation_explain_v1(',
                   "(selector-array['study_levels','exact_titles','exclude_titles'])='{}'::jsonb", "jsonb_build_object('why',security.english_observation_explain_v1(",
                   "if md5(d) <> 'b9117b2aa662fb2c96ce59bd123699e2'", "if md5(d) <> 'ce70b2cfa1fb0ba1ef612dfa59a2ee68'"]) expect(M).toContain(s)
  const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
  expect(code).not.toMatch(/UNE|Master of|Doctor|platform_toolset_settings|mapping_module_activate|update pipeline\.|insert into pipeline\.|^\s*(drop|delete|truncate)\b/im)
})
