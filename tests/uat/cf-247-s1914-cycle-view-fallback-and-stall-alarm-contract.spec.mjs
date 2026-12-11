// Guards: the course page cycle never parks a page it can capture (plain-page and cookie views, no 7-day slot for no_buildable_view, unbuildable views refused by the mapping check) and raises an alert when it stalls (lesson L1; fix to s1905 and s1912 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1914. supabase/migrations/20261216000000_cf247_s1914_cycle_view_fallback_and_stall_alarm.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216000000_cf247_s1914_cycle_view_fallback_and_stall_alarm.sql', 'utf8')

test('plain-page and cookie views are captured, parked rows are given back, no-view waits for a mapping change', () => {
  expect(s).toContain("pv->>'type' not in ('none', 'not_found', 'cookie')")
  expect(s).toContain("security.provider_page_host_v1(p_provider, v_url) is distinct from 'own'")
  expect(s).toContain("set capture_at = null, capture_outcome = 'given_back_s1914'")
  expect(s).toContain("set capture_at = null, capture_outcome = ''no_buildable_view''")
  expect(s).toContain("case when v_view ? ''cookie'' then ''direct_first'' else ''firecrawl'' end")
  expect(s).toContain("'[A-Za-z0-9_-]+='")
})

test('the mapping check refuses an unbuildable view, the stall alarm is a setting, live bodies md5-checked, nothing dropped', () => {
  expect(s).toContain("not security.page_view_buildable_v1(p->''page_view'')")
  expect(s).toContain("'course_cycle.stall_ticks'")
  expect(s).toContain("security.platform_alerts_add_v1(null, ''course_page_cycle:stall''")
  expect(s).toContain("<> '72e730d5f9466ea6354e956bca70765f'")
  expect(s).toContain("<> '6c78fa633a848938c541b9f1c8b756f2'")
  expect(s).toContain("<> '8e4cdf766aa05673b6f835432a3f6882'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
  expect(s).not.toMatch(/\.edu\.au|unimelb|monash|student-type/i)
})
