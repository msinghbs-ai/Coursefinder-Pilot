// Guards: CF-247 PR-B B1 (COORD-20261209-020 and -023; PR-B approved by name 9 Dec 2026 17:45) and Rule 0 items 5 and 7: fee-schedule-etl holds no host list, document address, amount pattern, amount range or excluded title; addresses are read only on the provider's own site and English tables are registration rows.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const w = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const m = fs.readFileSync('supabase/migrations/20261214020400_cf247_prb_b1_fee_schedule_sources.sql', 'utf8')

test('no university host, document address or amount value is written into the worker', () => {
  expect(w).not.toMatch(/const HOSTS\b|ENGLISH_TABLES|policies\.uq\.edu\.au|\.edu\.au"/)
  expect(w).not.toMatch(/const FEE_CELL = \//)
  expect(w).not.toMatch(/12000|150000|elicos|english for academic/i)
})

test('every read address is checked against the provider own site; inspect must name its provider', () => {
  expect(w).toContain('c.rpc("svc_provider_url_own_v1"')
  expect(w).toContain('if (!(await ownSite(c, sc.provider_cricos, su)))')
  expect(w).toContain('if (!(await ownSite(c, t(body.provider_cricos), u)))')
  expect(w).toContain("for (const doc of [et.table1, et.table3]) if (!(await ownSite(c, et.provider_cricos, new URL(doc))))")
  expect(m).toContain("security.provider_page_host_v1(v_provider, p_url) = 'own'")
})

test('amount cells, range and excluded titles come from the reader rules of the schedule provider; no rule row reads nothing', () => {
  for (const k of ['schedule_amount_cell_patterns', 'schedule_amount_range', 'schedule_exclude_title_patterns']) expect(w).toContain(`get("${k}")`)
  expect(w).toContain('nothing read")')
  expect(w).toContain('const readRules = await scheduleReadRules(c, sc.provider_cricos, overlayMode ? (body.rules ?? {}) : undefined);')  // s2000: read once, also for the document-title audience; s2031: a preview overlay may override fee rules for its own request
  expect(w).toContain('parseRows(pageRows, readRules)')
})

test('English tables are rows of a new, empty registration table read by a service route', () => {
  expect(m).toContain('create table if not exists pipeline.english_table_registrations')
  expect(m).toContain("comment on table pipeline.english_table_registrations is '")
  expect(w).toContain('c.rpc("svc_english_table_registrations_v1"')
  expect(m).not.toMatch(/insert into pipeline\.english_table_registrations\s*\(/i)
  expect(m).not.toMatch(/https:\/\/[a-z]/i)
})
