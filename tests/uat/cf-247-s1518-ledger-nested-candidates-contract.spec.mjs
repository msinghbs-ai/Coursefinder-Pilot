// Guards: CF-247 s1518 (Platform Admin 1 Dec 2026 21:55 AEDT, DW-33 item 1): the worker ledger counts the scholarship lane's candidate reads
// ("candidates.items") as work and takes its tally ("candidates.tally") as landed, so a run that read pages is never folded into an idle row.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210180000_cf247_s1518_ledger_counts_nested_candidates.sql', 'utf8')

test('candidate reads count as work, the nested tally is landed, other answers count as before', () => {
  expect(SQL).toContain("coalesce(case when jsonb_typeof(j->''candidates''->''items'') = ''number'' then (j->''candidates''->>''items'')::numeric end, 0)")
  expect(SQL).toContain("p_body->''candidates''->''tally''")
  expect(SQL).toContain("if security.worker_call_work_v1(sample) <> 30 then")
  expect(SQL).toContain("security.worker_call_work_v1('{\"ok\":true,\"discover\":[]}') <> 0")
  expect(SQL).toContain("md5(d1) <> '4bfdbbccdca1cd3481fd7011d38154af'")
  expect(SQL).toContain("md5(d2) <> '167e3ee0a3cb7ed6595da5d0f237e6d6'")
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
})
