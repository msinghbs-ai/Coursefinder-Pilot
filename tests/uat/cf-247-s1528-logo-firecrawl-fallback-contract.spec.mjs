// Guards: CF-247 s1528 (Platform Admin 2 Dec 2026 05:2x: "Auto collect use firecrawl and store it. If not present then use monogram"): a provider
// home page the direct read could not use is read once through Firecrawl inside the spend gate when logo.firecrawl_fallback is on, and the logo
// is checked and stored as before; the not_found providers with courses are asked once more.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const SQL = fs.readFileSync('supabase/migrations/20261211001000_cf247_s1528_logo_firecrawl_fallback.sql', 'utf8')
const mode = IX.slice(IX.indexOf('if (mode === "logo_find")'), IX.indexOf('if (mode === "flag_check")'))

test('the fallback is gated by the setting and the Firecrawl spend check, and keeps the image checks', () => {
  expect(IX).toContain('const WORKER = "coverage-sweep-worker-v1.0.86"')
  expect(mode).toContain('if (next?.firecrawl_fallback && Date.now() - t0 < BUDGET_MS && (await useFc("logo_find", p.provider_id, site.origin + "/", true)))')
  expect(mode).toContain('formats: ["rawHtml"]')
  expect(mode).toContain('const img = await getImage(cand.url);')
  expect(IX).toContain('svgSafe(')
  expect(SQL).toContain("('pipeline', 'logo.firecrawl_fallback',")
  expect(SQL).toContain("''firecrawl_fallback'', security.pipeline_num_v1(''logo.firecrawl_fallback'', 1) > 0);")
  expect(SQL).toMatch(/update pipeline\.provider_logo_finds f set requested_at = now\(\)/)
  expect(SQL).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function)/i)
})
