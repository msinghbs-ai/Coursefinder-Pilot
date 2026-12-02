// Guards: S1-Monitor FAIL MT-20261203-0930-calendar-yield (09:45) and Platform Admin 3 Dec 2026 09:39 (AU first): an intake calendar search that finds nothing is tried once with a second wording held in a Firecrawl setting, then ends in the typed hold "no published calendar" with a new-season revisit from a setting, instead of re-searching; calendar searches are taken focus countries first
// CF-247 S1556. supabase/migrations/20261212092000_cf247_s1556_calendar_search_second_wording_and_hold.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212092000_cf247_s1556_calendar_search_second_wording_and_hold.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the second wording and the revisit time are settings with labels, help and ranges', () => {
  expect(code).toContain("values ('firecrawl', 'calendar_search_query_second', 'Calendar search wording, second try',")
  expect(code).toContain(`to_jsonb('("intake dates {year}" OR "term dates {year}" OR "course start dates" OR "important dates {year}") site:{domain}'::text)`)
  expect(code).toContain("values ('pipeline', 'calendar.no_published_revisit_days',")
  expect(code).toContain("'number', to_jsonb(90), 'days', 14, 365, 1016, 'Intake dates'")
})

test('one retry with the second wording, then a typed hold with a new-season revisit', () => {
  expect(code).toContain("v_retry := not v_found and p_kind = 'intake_calendar'")
  expect(code).toContain("hold_reason = case when v_hold then 'no_published_calendar' end,")
  expect(code).toContain("hold_trigger = case when v_hold then 'new_season' end,")
  expect(code).toContain("security.pipeline_num_v1('calendar.no_published_revisit_days', 90)")
  expect(code).toContain("or (s.state = 'none' and s.hold_reason is not null and s.revisit_after <= now()))")
})

test('the search picks the second wording on the second try and focus countries first', () => {
  expect(code).toContain("case when s.wording_try >= 2 and s.state <> 'none' then nullif(security.toolset_setting('firecrawl', 'calendar_search_query_second') #>> '{}', '') end")
  expect(code).toContain("order by (s.kind <> 'fee_schedule'), not security.provider_in_focus_country_v1(s.provider_id), s.queued_at, s.provider_id /* s1556: focus countries first */ limit")
})

test('md5-guarded edits; new columns beside, nothing dropped or deleted; no new cron', () => {
  expect(code).toContain("'178b4fdb5e3b31fb32379906ee8bdff5'")
  expect(code).toContain("'5408b24cb9f14a12ebf0d6b0498dad2d'")
  expect(code).toContain('add column if not exists wording_try smallint not null default 1')
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger|column)\b|delete from|truncate/i)
  expect(code).not.toMatch(/cron\.schedule/)
})
