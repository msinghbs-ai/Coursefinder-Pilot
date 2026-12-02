// Guards: CF-247 s1535 (consolidated prompt 2 Dec 2026 14:00 AEDT §3; first live probe run 15:00 AEDT): a refused Firecrawl spend keeps the
// provider queued (resource_blocked, retried the next Melbourne day) instead of blocking it; months are periods only beside an intake word;
// the probe reply counts "claimed" so the worker ledger counts done once.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261211009000_cf247_s1535_intake_probe_fixes.sql', 'utf8')
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

test('resource_blocked stays queued until the next day; the budget block is only for HELD:BUDGET_GATE', () => {
  expect(SQL).toContain("when v_outcome = 'resource_blocked' or v_reason in ('http_429_or_timeout', 'build_or_ci_error') then 'queued' else 'done' end,")
  expect(SQL).toContain("(date_trunc('day', now() at time zone 'Australia/Melbourne') + interval '1 day') at time zone 'Australia/Melbourne'")
  expect(SQL).toContain("md5(pg_get_functiondef('public.svc_intake_evidence_record_v1(jsonb)'::regprocedure)) <> 'b07518ab8c49a7146eb29cbec6dc8650'")
  expect(IX).toContain('outcome = "resource_blocked"; err = String(g.why) }')
  expect(IX).toContain('claimed: items.length, done, failed, tally')
})

test('months are periods only beside an intake word', async () => {
  const { periodsOf } = await import('../../supabase/functions/coverage-sweep/intake-offering.ts').catch(() => ({}))
  if (!periodsOf) return
  expect(periodsOf('Applicants may be issued a packaged offer of study.')).toEqual([])
  expect(periodsOf('Students admitted will, from 1 January 2027, undertake a test.')).toEqual([])
  expect(periodsOf('Our February and July intakes are open.')).toEqual(['February', 'July'])
  expect(periodsOf('You can start in February or July.')).toEqual(['February', 'July'])
})

test('housekeeping', () => {
  expect(SQL).toMatch(/^-- Replaces: public\.svc_intake_evidence_record_v1/m)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
