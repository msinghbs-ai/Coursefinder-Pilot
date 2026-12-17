// Guards: CF-247 s1980 Firecrawl meter correction (Platform Admin 17 Dec 2026 10:29; COORD-S1 #3398): v2 credit-usage read from a setting, failed observations recorded apart, the own count on the vendor billing period with the reading's age, the existing job re-enabled
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217174700_cf247_s1980_firecrawl_meter_v2.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1980: guarded; v2 fields from a settings address; failed reads kept off the meter; vendor period; job re-enabled, no new cron', () => {
  expect(MIG).toContain("<> '6c7de08028847c795719a8c88aff0598'")
  expect(MIG).toContain("<> '30267f08ebf396738f2a83d72b853c78'")
  expect(CODE).toContain("security.toolset_setting('firecrawl', 'credit_usage_url')")
  expect(CODE).not.toMatch(/net\.http_get\(url := 'https?:/)
  expect(CODE).toContain("coalesce(d->>'remainingCredits', d->>'remaining_credits')")
  expect(CODE).toContain("failure = case when r.status_code <> 200 then 'HTTP ' || r.status_code else 'NO_REMAINING_CREDITS' end")
  expect(CODE).toContain("coalesce(o.raw->>'billingPeriodStart', o.raw->>'billing_period_start')")
  expect(CODE).toContain("'reading_age_minutes'")
  expect(CODE).toContain("cron.alter_job(j.jobid, active := true)")
  expect(CODE).not.toMatch(/cron\.schedule|drop |delete from/i)
})
