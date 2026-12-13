// Guards: UniScout drafts from a proven candidate view carry identity.rule cricos_on_page only when every probe page matched on the course's own CRICOS (never a title rule) and discovery.method map; existing drafts are redone as drafts (COORD-S1 12 Dec 04:55, under the Platform Admin approvals of 11 Dec 2026 22:56 item 2 and 23:06/23:07)
// CF-247 s1923. supabase/migrations/20261216090000_cf247_s1923_uniscout_draft_identity_discovery.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216090000_cf247_s1923_uniscout_draft_identity_discovery.sql', 'utf8')

test('identity from CRICOS only, discovery map, draft only, live body md5-checked, nothing dropped', () => {
  expect(s).toContain("x->>''own_code'' is distinct from ''cricos''")
  expect(s).toContain("jsonb_build_object(''rule'', ''cricos_on_page'')")
  expect(s).toContain("'cricos' = all (v_kinds)")
  expect(s).toContain("jsonb_build_object(''method'', ''map'')")
  expect(s).toContain("security.uni_adapter_mapping_save_v1(r.provider_id, v_map, 'draft',")
  expect(s).not.toContain("'title'")
  expect(s).toContain("<> 'bb5c61f20128d5ffe7a7f1efab90aec7'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
