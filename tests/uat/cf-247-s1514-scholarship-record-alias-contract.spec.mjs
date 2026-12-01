// Guards: CF-247 s1514 (Platform Admin 1 Dec 2026 20:27 and 20:39 AEDT, IQ-00041 / ledger 499693): svc_scholarship_candidate_record parses and runs;
// the s1500 park test uses its own alias (pc), never the row variable c, so a scholarship candidate read is recorded again.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210150000_cf247_s1514_scholarship_record_alias.sql', 'utf8')

test('the park test is renamed to alias pc, guarded on the live definition, and checked by calling the function', () => {
  expect(SQL).toContain("md5(d) <> '15042c296b1ee89863d30c14f570b1b9'")
  expect(SQL).toContain('from pipeline.scholarship_page_candidates pc where pc.id=p_candidate_id and not security.fc_sch_eligible_v1(pc.provider_id)')
  expect(SQL).toContain('where s.provider_id=pc.provider_id and sp.url=pc.url)) then')
  expect(SQL).toContain("public.svc_scholarship_candidate_record(-1, 'deferred'")
  expect(SQL).toContain("public.svc_scholarship_candidate_record(-1, 'read'")
  expect(SQL).toMatch(/^-- Replaces: public\.svc_scholarship_candidate_record/m)
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
})
