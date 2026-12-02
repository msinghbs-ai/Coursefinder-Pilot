// Guards: overnight build Track W F2 and F3: the fee AI reader and writer never assume the international audience (not_stated is held as audience_unproven, never matched) and never mix editions (one fee year per course: next, current, older, then no year; amount, basis, quote, unit and year from that edition)
// CF-247 S1545. supabase/migrations/20261212072000_cf247_s1545_fee_writer_audience_and_edition.sql, supabase/functions/coverage-sweep/fees.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212072000_cf247_s1545_fee_writer_audience_and_edition.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')
const F = fs.readFileSync('supabase/functions/coverage-sweep/fees.ts', 'utf8')

test('F2: the reader may answer not_stated and is told never to assume international; the writer stores the answer and holds it', () => {
  expect(F).toContain('audience: { type: "string", enum: ["international", "domestic", "not_stated"] }')
  expect(F).toContain('otherwise not_stated. Never assume international.')
  expect(code).toContain("nullif(btrim(r->>'audience'), ''), nullif(r->>'fee_year', '')::int, left(r->>'quote', 500),")
  expect(code).toContain("when x.audience is null or x.audience not in ('international', 'domestic') then 'audience_unproven'")
  expect(code).toContain("raise exception 's1545 post-check: the audience is still defaulted'")
})

test('F3: one edition per course, next year first; the edit is md5-guarded and fragment-checked', () => {
  expect(code).toContain('group by x.course_id, x.fee_year) e')
  expect(code).toContain('order by e.course_id, case when e.fee_year = v_year + 1 then 0 when e.fee_year = v_year then 1 when e.fee_year is null then 3 else 2 end, e.fee_year desc nulls last')
  expect(code).toContain("<> '90a9bfb569e6a1ff97e08f01ff20c855' then")
  expect(code).toContain("raise exception 's1545: fragment % does not occur exactly once', i;")
  expect(code).not.toMatch(/\bdrop (table|function|view|index|schema|trigger)\b|delete from|truncate/i)
})
