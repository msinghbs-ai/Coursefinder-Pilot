// Guards: CLAUDE.md on-demand rule and D1: a Claude-session recovery run is opened with on_demand_open_v1, scoped to its Firecrawl purpose group and capped, never by raising scheduled limits
// CF-247 S1551. supabase/migrations/20261212082000_cf247_s1551_calendar_recovery_on_demand.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212082000_cf247_s1551_calendar_recovery_on_demand.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')

test('the recovery run is on-demand, scoped to central and capped', () => {
  expect(code).toContain("v := security.on_demand_open_v1('claude_session',")
  expect(code).toContain("perform security.on_demand_scope_v1((v->>'id')::uuid, array['central']);")
  expect(code).toContain("'cap_firecrawl_units', 4000")
})

test('only the search batch setting changes, with a reason; nothing dropped', () => {
  expect(code).toContain("where toolset_key = 'pipeline' and key = 'batch.provider_facts_search' and value <> to_jsonb(40);")
  expect(code).not.toMatch(/firecrawl.*day_total|fc_credits_day/i)
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
