// Guards: CF-247 s2392 CycleReceipt-ReplacedRow (fault U3 of rehearsal 2): the receipt of a fee that a run replaced keeps the earlier fee, and its way back brings that one back
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const code = readFileSync('supabase/migrations/20261217231105_cf247_s2392_cycle_receipt_replaced_row.sql', 'utf8').replace(/^\s*--.*$/gm, '')

test('three places of the live definition, each once, and nothing else', () => {
  expect(code).toContain("is distinct from '6adff4c15f3a1d1ab2a1cd6b5d09068c'")
  expect(code).toContain('is not found exactly once')
  expect(code).toContain('more than the three places changed')
  expect(code).not.toMatch(/\b(drop|truncate|delete from|insert into|grant|revoke|cron\.)\b/i)
})

test('only rows superseded in this same write are named; the way back switches on again those whose year has not ended', () => {
  expect(code).toContain("o.status = 'superseded' and o.updated_at >= now()")
  expect(code).toContain("'write', 'replace', 'before', w.old")
  expect(code).toMatch(/'superseded_row_ids', jsonb_path_query_array\(w\.old, '\$\[\*\]\.fee_id'\)/)
  expect(code).toContain("(z->>'fee_year')::integer >= extract(year from now() at time zone 'Australia/Melbourne')")  // the fee year gate refuses an ended year
  expect(code).toContain('w.created_at >= now() and jsonb_array_length(w.old) > 0')
})
