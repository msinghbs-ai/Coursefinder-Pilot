// Guards: CF-247 s1823 (COORD-20261208-448 item 1; Platform Admin 8 Dec 2026 ~12:35 "Relabel as 2026"): a fee year relabel is proved per row by the evidence quote on the fee's own stored page before an AUD amount, capped by a setting, previewed before it is applied, logged and recorded per row with a reverse; and a page matching a fees year disclaimer reader rule never proves the target year in the D74 fee read.
// CF-247 s1823. supabase/migrations/20261213280300_cf247_s1823_fee_year_relabel_and_year_disclaimer.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213280300_cf247_s1823_fee_year_relabel_and_year_disclaimer.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: table with purpose, settings, rule key, guarded d74 edit; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("comment on table pipeline.course_fee_year_relabels is '")
  for (const k of ['fees.year_relabel_max', 'fees.year_relabel_quote_window']) expect(body).toContain(`('pipeline','${k}',`)
  expect(body).toContain("('fees', 'year_disclaimer_patterns', 'Fee year disclaimers',")
  expect(body).toContain("<> 'de3fa23253dd804b9bf52c4238ee5022' then")
})

test('each row is proved on its own page; capped; preview before apply; logged with a reverse', () => {
  expect(body).toContain("if cardinality(p_fee_ids) > v_max then raise exception")
  expect(body).toContain("elsif v_pos = 0 then v_why := 'QUOTE_NOT_ON_PAGE';")
  expect(body).toContain("then v_why := 'NO_AUD_AMOUNT_IN_WINDOW';")
  expect(body).toContain("p_apply boolean default false")
  expect(body).toContain("values ('fees', 'course_fee_year_relabel', f.id::text,")
  expect(body).toContain("'reverse', jsonb_build_object('fee_year', f.fee_year, 'source_fee_key', f.source_fee_key)")
  expect(body).toContain("create or replace function security.course_fee_year_relabel_reverse_v1(p_relabel_ids bigint[], p_reason text)")
})
