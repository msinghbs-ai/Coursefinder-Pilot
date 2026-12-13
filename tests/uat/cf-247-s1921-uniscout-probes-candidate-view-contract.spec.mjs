// Guards: UniScout probes a candidate international view (settings) for a university with no declared view, passes it only when every probe page prints the marker, the expected sections and the course's own CRICOS or course code, and drafts it (draft only) (COORD-S1 12 Dec 03:30, under the Platform Admin approvals of 11 Dec 2026 22:56 item 2 and 23:06/23:07)
// CF-247 s1921. supabase/migrations/20261216070000_cf247_s1921_uniscout_probes_candidate_view.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216070000_cf247_s1921_uniscout_probes_candidate_view.sql', 'utf8')

test('candidates and marker are settings; own code required; draft only; refused drafts recorded; live body md5-checked', () => {
  expect(s).toContain("'uniscout.view_candidates'")
  expect(s).toContain("'uniscout.default_marker'")
  expect(s).toContain("security.uniscout_own_code_on_page_v1((s->>''course_id'')::uuid, v_text)")
  expect(s).toContain("''OWN_CODE_NOT_ON_PAGE''")
  expect(s).toContain("security.provider_page_host_v1(p_provider, v_url) is distinct from 'own'")
  expect(s).toContain("''draft_refused''")
  expect(s).toContain("<> 'e09586d97c428800b53ba62f33a15a76'")
  expect(s).toContain("found % time(s)")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
  expect(s).not.toMatch(/\.edu\.au|\.ac\.nz|studentType|location=intl/i)
})
