// Guards: CF-247 s1512 (Platform Admin direct authorisation 1 Dec 2026 18:50 AEDT): combined paid spend US$25 a day; the Cloudflare reader at
// US$10 a day, US$100 a month and four slots; six domain routes (aer, fees, course_descriptions, provider_descriptions, scholarships, intakes),
// each with a yield breaker that holds the domain after US$1.50 or 25 runs with no credited canonical admission.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261210130000_cf247_s1512_container_expansion_six_domains.sql', 'utf8')
const ix = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const wr = fs.readFileSync('cloudflare/reader-burst/wrangler.jsonc', 'utf8')
const fn = sql.slice(sql.indexOf('create or replace function public.svc_cloudflare_reader_v1'), sql.indexOf('comment on function public.svc_cloudflare_reader_v1'))

test('the approved limits are set and their ranges stop exactly there', () => {
  expect(sql).toContain("('budgets.paid_daily_cap_usd', 25::numeric), ('cloudflare_reader.daily_usd_cap', 10::numeric)")
  expect(sql).toContain("('cloudflare_reader.monthly_usd_cap', 100::numeric), ('cloudflare_reader.slots', 4::numeric)")
  expect(sql).toContain('set value = to_jsonb(r.v), max_value = r.v')
  expect(sql).toContain("'toolsets', 'setting', 'pipeline.' || r.k")
  expect(wr).toContain('"READER_SLOTS": "reader-01,reader-02,reader-03,reader-04,reader-05,reader-06,reader-07,reader-08,reader-09,reader-10,reader-11,reader-12,reader-13,reader-14,reader-15,reader-16"')
})

test('six domain routes, each a setting, and a yield breaker of US$1.50 or 25 runs', () => {
  for (const d of ['fees', 'course_descriptions', 'provider_descriptions', 'scholarships', 'intakes']) expect(sql).toContain(`'cloudflare_reader.route_${d}'`)
  expect(fn).toContain("array['aer', 'fees', 'course_descriptions', 'provider_descriptions', 'scholarships', 'intakes']")
  expect(fn).toContain("when 'entry_matrix' then 'aer'")
  expect(sql).toMatch(/'cloudflare_reader\.breaker_usd'[\s\S]{0,400}?to_jsonb\(1\.5\), 0\.1, 10, 'USD'/)
  expect(sql).toMatch(/'cloudflare_reader\.breaker_jobs'[\s\S]{0,400}?to_jsonb\(25\), 1, 500, 'jobs'/)
  for (const h of ['HELD:SWITCHED_OFF', 'HELD:UNKNOWN_DOMAIN', 'HELD:ROUTE_OFF', 'HELD:BUDGET_GATE', 'HELD:YIELD_BREAKER', 'HELD:SLOT_BUSY', 'HELD:NOT_PUBLIC_STORED_EVIDENCE']) expect(fn).toContain(h)
  // the breaker sits after the caps and before a slot is taken
  expect(fn.indexOf('HELD:BUDGET_GATE')).toBeLessThan(fn.indexOf('HELD:YIELD_BREAKER'))
  expect(fn.indexOf('HELD:YIELD_BREAKER')).toBeLessThan(fn.indexOf('HELD:SLOT_BUSY'))
})

test('credit and reset need a reason and are logged; nothing is dropped or deleted', () => {
  expect(fn).toContain("'cloudflare_reader', 'credit'")
  expect(fn).toContain("'cloudflare_reader', 'breaker_reset'")
  expect((fn.match(/a reason is required/g) || []).length).toBe(2)
  expect(sql).toContain('alter table pipeline.cloudflare_reader_runs add column if not exists domain text;')
  expect(sql).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy)\b|\bdelete\s+from\b|\btruncate\b|cron\.schedule/i)
  expect(sql).toMatch(/^-- Replaces: public\.svc_cloudflare_reader_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing\./m)
})

test('the worker sends the domain to the gate and keeps the pages under the s1497 content-addressed name', () => {
  const m = ix.slice(ix.indexOf('if (mode === "burst_read") {'), ix.indexOf('if (mode === "adapter_preview") {'))
  expect(m).toContain('route: dom }')
  expect(m.indexOf('p_action: "gate"')).toBeLessThan(m.indexOf('await fetch('))
  expect(m).toContain('out?.source_sha256 === g.content_hash && Array.isArray(out?.pdfPages)')
  expect(m).toContain('upload(entryPagesKey(bodySha)')
  expect(m).not.toMatch(/SUPABASE_SERVICE_ROLE_KEY|Authorization|apikey/)
})
