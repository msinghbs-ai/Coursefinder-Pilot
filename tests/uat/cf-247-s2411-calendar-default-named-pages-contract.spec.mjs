// Guards: CF-247 s2411 CalendarDefault-NamedPages (PA-2027-01-02-2216; COORD-S1 release 731): a calendar's default starts go only to the pages its setting names; without that setting every page, as before; no university in the engine.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2411_calendar_default_named_pages.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2411_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const fn = code.match(/create function security\.calendar_default_page_v1\([\s\S]*?as \$function\$([\s\S]*?)\$function\$/)[1]

test('no pattern names every page; an unreadable one names none', () => {
  expect(fn).toContain('if v_pat is null then return true; end if;')
  expect(fn).toContain('exception when invalid_regular_expression then return false;')
  expect(fn).toContain("coalesce(p_url ~* replace(v_pat, '{year}', '20[0-9]{2}'), false)")
})

test('both proofs hold the start before they look at the calendar, and the test of a setting leaves it out', () => {
  expect(sql.match(/then 'CALENDAR_NOT_FOR_THIS_PAGE'  -- CF-247 s2411\n\s+when r\.fact->>'kind' = 'calendar_default' then coalesce\(/g)).toHaveLength(2)
  expect(sql).toContain("(z->>'kind' is distinct from 'calendar_default' or security.calendar_default_page_v1(v.mapping, sp.u))")
  expect(sql).toContain('is not found exactly once'); expect(sql).toContain('is not the version this file stands on')
})

test('nothing goes, no job, no setting and no value is changed', () => {
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger|column)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(code).not.toMatch(/(update|insert\s+into)\s+(catalogue\.|pipeline\.(uni_adapter|reader_rules|mapping_module|platform_toolset))/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('no university, address or date is written in the engine', () => {
  expect(code).not.toMatch(/https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b20[0-9]{2}-[0-9]{2}-[0-9]{2}\b/i)
})

test('the database proof covers every part', () => {
  const t = fs.readFileSync('supabase/tests/s2411_calendar_default_named_pages.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', 'CF-DBTEST-PASSED s2411']) expect(t).toContain(k)
})
