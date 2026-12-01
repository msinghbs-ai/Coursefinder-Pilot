// Guards: CF-247 s1524 (IQ-00676, Platform Admin 1 Dec 2026 23:42 AEDT): the portal search embedding batch is 10 (a setting, range from 5) so a save stays
// inside the 8 s request limit, and a time-out the worker reports in detail.stop is coded SQL_57014_TIMEOUT.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210221000_cf247_s1524_embed_batch_timeout_code.sql', 'utf8')

test('batch setting 10 with its reason logged; detail.stop reaches the coding rule', () => {
  expect(SQL).toContain("set min_value = 5, value = to_jsonb(10)")
  expect(SQL).toContain("'portal_search.embed_batch'")
  expect(SQL).toContain("nullif(concat_ws(' ', new.detail->>'error', new.detail->>'stop'), '')")
  expect(SQL).toContain("gate_code is distinct from 'SQL_57014_TIMEOUT') then raise exception")
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
})
