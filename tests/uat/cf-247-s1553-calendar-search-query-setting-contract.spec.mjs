// Guards: Platform Admin 3 Dec 2026 08:44: the calendar search wording is runtime configuration (setting central.calendar_search_query), the university's own domain and the next Melbourne year; repository matches the live direct-SQL change
// CF-247 S1553. supabase/migrations/20261212088000_cf247_s1553_calendar_search_query_setting.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212088000_cf247_s1553_calendar_search_query_setting.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the wording comes from the setting, with the next Melbourne year and the own domain', () => {
  expect(code).toContain(`to_jsonb('("academic calendar {year}" OR "key dates {year}") site:{domain}'::text)`)
  expect(code).toContain("security.toolset_setting('pipeline', 'central.calendar_search_query') #>> '{}'")
  expect(code).toContain("'{year}', (extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)::text), '{domain}', p.search_domain)")
})

test('idempotent against the live direct-SQL change, md5-guarded both ways', () => {
  expect(code).toContain("<> '26fd25dddaa6c8f3bfa948564a279a47'")
  expect(code).toContain("<> '4431a830e327c66a5a4ac50a8f39523b'")
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
