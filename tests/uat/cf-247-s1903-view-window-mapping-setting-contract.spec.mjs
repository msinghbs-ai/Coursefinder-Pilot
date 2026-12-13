// Guards: the international-view window as a mapping setting (engine role, item 6 step 2; Platform Admin approvals 11 Dec 2026 19:28 and 20:18, gap (a) put first by COORD-S1 20:16): page_view.window_chars, 1,000 to 16,000 characters, default 4,000 (no reading changes at release); never the whole page; the fee pattern does not switch the check off
// CF-247 s1903. supabase/migrations/20261215130000_cf247_s1903_view_window_mapping_setting.sql, supabase/functions/coverage-sweep/ondemand.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const MIG = 'supabase/migrations/20261215130000_cf247_s1903_view_window_mapping_setting.sql'
const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const pad = (n) => 'x'.repeat(n)

test('approval quoted, live check md5-guarded, housekeeping lines, nothing dropped, no catalogue value, no consumer object', () => {
  const s = fs.readFileSync(MIG, 'utf8')
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026')
  expect(s).toContain("'security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure) <> '231cd5eef57e62062747f4b95879a6c9'")
  expect(s).toContain('is not found exactly once (% time(s))')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).not.toMatch(/cron\.|website_v2_|website_edge_|zoho_edge_|website_api_v2_/)
  expect(s).toContain("between 1000 and 16000")
})

test('the reader keeps 4,000 characters for a mapping that does not set the window, and reads the mapping setting when it does', () => {
  expect(od.VIEW_WINDOW_DEFAULT).toBe(4000)
  const text = `${pad(5000)} Full-time International student ${pad(200)}`
  const m = { page_view: { type: 'click', marker: 'Full-time International student' } }
  expect(od.internationalView(text, m, 2027, null)).toBe(false)                                        // as before: marker after 4,000
  expect(od.internationalView(text, { page_view: { ...m.page_view, window_chars: 6000 } }, 2027, null)).toBe(true)
  expect(od.internationalView(`${pad(3000)} Full-time International student`, m, 2027, null)).toBe(true)
})

test('the window is bounded: out of range or not a whole number falls back to 4,000, so it can never mean the whole page', () => {
  for (const w of [500, 99999, 6000.5, '6000', null]) expect(od.viewWindow({ page_view: { window_chars: w } })).toBe(4000)
  expect(od.viewWindow({ page_view: { window_chars: 16000 } })).toBe(16000)
  expect(od.viewWindow({})).toBe(4000)
  const src = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')
  expect(src).not.toContain('text.slice(0, 4000)')
  expect(src).toContain('fee.index + 400) : text.slice(0, viewWindow(m))')                          // the fee-anchored window is unchanged
})
