// Guards: CF-247 s1766 (COORD-20261207-355, Decision D79; G3 approved change): Website v2 and Zoho v2 add, beside the existing tuition and intake fields, the previous-year label v3 already returns (year_status, year_label, reporting_year; intakes year_status); additive only (nothing renamed, retyped or removed, no value changed); the migration carries the Platform Admin's approval line and re-takes the consumer API baseline; edge functions unchanged
// CF-247 s1766. supabase/migrations/20261213200200_cf247_s1766_v2_previous_year_label.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213200200_cf247_s1766_v2_previous_year_label.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/d74_s1766_v2_previous_year_label.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('G3: the approval line and the baseline re-take; nothing dropped, deleted or renamed', () => {
  expect(M).toMatch(/^-- Consumer API change approved: Platform Admin, 07 Dec 2026 11:19 AEDT \(D79\), additive previous-year label in v2 and Zoho v2 for fees and intakes$/m)
  expect(body).toContain("select security.consumer_api_rebaseline_v1('D79, Platform Admin 07 Dec 2026 11:19 AEDT:")
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|alter)\b/im)
  expect(M).toMatch(/^-- Replaces: four exact lines/m)
  expect(M).toMatch(/^-- Retires: an earlier-year fee or intake in Website v2 and Zoho v2/m)
})

test('additive: each new field is appended with ||; existing builders are kept word for word', () => {
  expect(body).toContain("|| security.consumer_year_status_v1(t.fee_year, 'fee') end  -- s1766 (D79): additive previous-year label")
  expect(body).toContain("'application_deadline', i->'application_deadline') || security.consumer_intake_year_status_v1(i->'year'))")
  expect(body).toContain("|| case when pg.fee_year is not null then security.course_year_status_v1(pg.fee_year, 'fee') else '{}'::jsonb end;  -- s1766 (D79)")
  expect(body).toContain("then e || security.consumer_intake_year_status_v1(e->'year') else e end order by o")
  expect(body).toContain("raise exception 's1766: % is not as expected', r.fn;")
})

test('the integration fixture proves additive v2 and Zoho v2 output and the baseline', () => {
  expect(T).toContain('T1.1 existing fields changed')
  expect(T).toContain('T1.3 v2 % differs from v3 %')
  expect(T).toContain('T3.2 key added to a yearless intake')
  expect(T).toContain('T4.1')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1766/)
})
