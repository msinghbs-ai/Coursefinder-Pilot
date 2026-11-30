// Guards: CF-247 s1500 (Platform Admin 1 Dec 2026 10:45 AEDT, BL-7: a scholarship page whose paid read the spend rule refuses is parked, not re-queued; BL-8: a consumer API probe skipped for its time budget is not failing, platform-health at :x9)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210040000_cf247_s1500_scholarship_park_refused_and_probe_skip.sql', 'utf8')

test('both functions are changed by one checked fragment of their live definition', () => {
  expect(SQL).toContain("<> 'e25eedc4b40060dd7116903f9fbf0d14' then")
  expect(SQL).toContain("<> '017f4d29908217a9c5c884c8b027dde5' then")
  expect((SQL.match(/\(length\(d\) - length\(replace\(d, o, ''\)\)\) \/ length\(o\) <> 1/g) || []).length).toBe(2)
})

test('BL-7: only a refused page of a provider outside the spend rule is parked, with its reason; nothing is deleted', () => {
  expect(SQL).toContain("not security.fc_sch_eligible_v1(c.provider_id)")
  expect(SQL).toContain("skipped: paid read refused, provider outside the scholarship spend rule (DR-15)")
  expect(SQL).toContain("raise exception 'post-check: candidates added or removed'")
  expect(SQL).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function|view|column|index)\b/i)
})

test('BL-8: a skip is not a failure, and platform-health moves to :x9 without changing the active job count', () => {
  expect(SQL).toContain("execute replace(d, o, 'and (e.v->>''ok'')::boolean is false;")
  expect(SQL).toContain("schedule => '9-59/10 * * * *'")
  expect(SQL).toContain("(select count(*) from cron.job where active) <> b.cron")
  expect(SQL).toMatch(/-- Retires: nothing/)
})
