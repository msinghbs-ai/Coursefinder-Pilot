// Guards: CF-247 s1521 (Platform Admin decision 1 Dec 2026 22:21 AEDT, FEE-MATCH-01): an unmatched fee-reader row reaches a course only as a
// Layer 4 item, only for an exact title match in the same provider with no hold, ruling or pending item; no fee is written; the Otago rows stay.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210201000_cf247_s1521_fee_row_course_match_layer4.sql', 'utf8')
const fn = SQL.slice(SQL.indexOf('create or replace function security.fee_row_course_match_v1'), SQL.indexOf('comment on function security.fee_row_course_match_v1'))

test('exact title, same provider, no hold or ruling, then a pending Layer 4 item; nothing admitted', () => {
  expect(fn).toContain('if v_title <> v_want then raise exception')
  expect(fn).toContain('if c.provider_id <> r.provider_id then raise exception')
  expect(fn).toContain('security.fee_reader_hold_v1(c.id)')
  expect(fn).toContain('security.fee_reader_decided_v1(c.id, r.yearly)')
  expect(fn).toContain("'provider_current_tuition_validation', f.evidence_id")
  expect(fn).toContain("'pending', 'Fee reader: course matched by exact title")
  expect(fn).not.toMatch(/insert into catalogue|coverage_apply_course_v1|update catalogue\./)
  expect(SQL).toContain("course_code = '039726G'")
  expect(SQL).toContain("course_code = '102244J'")
  expect(SQL).toContain("raise exception 'post-check: an Otago row changed'")
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
})
