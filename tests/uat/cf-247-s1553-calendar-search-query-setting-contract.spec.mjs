// Guards: Platform Admin 3 Dec 2026 08:44 and 09:18: the calendar search wording is the Firecrawl setting calendar_search_query (label and help on Settings), the live-first change of 09:05 is closed so the repository matches the live function, and direct SQL is for runtime settings only
// CF-247 S1553. supabase/migrations/20261212088000_cf247_s1553_calendar_search_query_setting.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212088000_cf247_s1553_calendar_search_query_setting.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the wording is a Firecrawl setting with a label and help text, defaulting to the live wording', () => {
  expect(code).toContain("values ('firecrawl', 'calendar_search_query', 'Calendar search wording',")
  expect(code).toContain(`to_jsonb('("academic calendar {year}" OR "key dates {year}") site:{domain}'::text)`)
  expect(code).toContain("'search wording', 211, 'Find pages'")
})

test('the live-first definition is guarded, edited to read the Firecrawl setting, and checked against the repository md5', () => {
  expect(code).toContain("elsif v_md5 = '26fd25dddaa6c8f3bfa948564a279a47' then")
  expect(code).toContain("$r$security.toolset_setting('firecrawl', 'calendar_search_query')$r$")
  expect(code).toContain("if md5(d) <> '178b4fdb5e3b31fb32379906ee8bdff5' then")
})

test('the pipeline setting made by direct SQL is retired, not deleted; nothing dropped', () => {
  expect(code).toContain("set control_class = 'retiring'")
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
