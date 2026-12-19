// Guards: CF-247 s2069 Engine-CentralTermMonthOnlyProof (Platform Admin, approved by name 19 Dec 2026; admin #3832, P0 PC-V743-AU53-34 item 4): a term-and-
// month-only course-section row proves the intake term only with the provider's configured month_formats (to_char month patterns), the page's own
// identity line, and the intake start's own month (the caller keeps the central start equality); dated rows unchanged; no day inferred; Rule 0 (no month
// word, term, code or date in code).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190300_cf247_s2069_central_term_month_only_proof.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2069_central_term_month_only_proof.sql', 'utf8')

test('the month path runs only when the configured date formats prove no date and month_formats is configured', () => {
  expect(MIG).toContain("if iso is null and jsonb_typeof(p_layout->'month_formats') = 'array' then")
  expect(MIG).toContain("mf !~ '^(FM)?(Month|MONTH|month|Mon|MON|mon)$'")
  expect(MIG).toContain('lower(btrim(dtxt)) = lower(btrim(to_char(p_start, mf)))')
  expect(MIG).toContain("return jsonb_build_object('hold', 'different_start');")
  expect(MIG).toContain("jsonb_build_object('month_only', true)")
  expect(MIG).not.toMatch(/\b(January|February|March|April|June|July|August|September|October|November|December|Semester|Trimester)\b/)
})

test('guarded edits of the proof and the layout role list; the caller is not changed', () => {
  expect(MIG).toContain("if md5(d) <> '9e14dce3dcd5243875e28441c8adccde' then raise exception")
  expect(MIG).toContain("if md5(d) <> 'dd8c63e3b8790876e3141010b43dfd0a' then raise exception")
  expect(MIG).toContain("when 'month_format' then 'month_formats'")
  expect(MIG).not.toContain('d74_deadline_central_proofs_v1(uuid')
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s|\bdelete\s+from\b|cron\.schedule|https?:\/\//i)
})

test('the rolled-back test covers the acceptance cases', () => {
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2069")
  for (const k of ['(1) without month_formats', '(3) a different month was not refused', '(5) a page printing another code was not refused', '(6) a dated row changed', '(7) a non-month format was accepted', '(8) an existing layout changed'])
    expect(DBT).toContain(k)
})
