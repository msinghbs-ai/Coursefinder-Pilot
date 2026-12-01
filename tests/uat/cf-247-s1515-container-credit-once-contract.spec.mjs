// Guards: CF-247 s1515 (Platform Admin and S3-Data-Gaps 1 Dec 2026 20:39 AEDT): a Cloudflare reader run is credited only by verified canonical row
// ids of its domain's canonical tables, each (table, row id) once ever, so a repeated credit cannot reset the s1512 yield breaker.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210151000_cf247_s1515_container_credit_once_per_row.sql', 'utf8')

test('credits are unique per canonical row, verified against the domain table, and a credit adding nothing is refused', () => {
  expect(SQL).toContain('primary key (table_name, row_id)')
  expect(SQL).toMatch(/comment on table pipeline\.cloudflare_reader_credits is/)
  expect(SQL).toContain("when ''fees'' then array[''catalogue.course_fees'']")
  expect(SQL).toContain("when ''scholarships'' then array[''scholarship.scholarships'']")
  expect(SQL).toContain("raise exception ''INVALID_INPUT: a row id is not in %''")
  expect(SQL).toContain('on conflict do nothing;')
  expect(SQL).toContain("raise exception ''INVALID_INPUT: every row is already credited''")
  expect(SQL).toContain("'v_n := 0;  -- s1515: admissions are credited only through credit, by canonical row id'")
  expect(SQL).toContain("md5(d) <> '4069bb8af69233c28591115634619d9e'")
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
})
