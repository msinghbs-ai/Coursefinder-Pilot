// Guards: CF-247 s1748 (FI-110; COORD-20261207-329 (a), (b); D74 row-level admission; COORD-20261207-327): the D74 fee proof also reads the AU$ mark (NZ$ and US$ still refused), the exact amount, basis, year, view and band checks unchanged; the D74 intake date proof reads the read date in five exact forms (day full-month year, zero-padded day full-month year, month day year, day three-letter-month year, zero-padded day three-letter-month year), commas and spacing ignored, each as a whole date (no digit or letter next to it); quote identity, QUOTE_NOT_ON_PAGE and Rule B unchanged; rows held only for DATE_NOT_IN_QUOTE that now prove the date are queued once on the existing retained-row recheck path; nothing admitted by the migration; exact replacement of the live check, found once
// CF-247 s1748. supabase/migrations/20261213166500_cf247_s1748_d74_exact_date_and_aud_forms.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213166500_cf247_s1748_d74_exact_date_and_aud_forms.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/d74_s1748_exact_date_and_aud_forms.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: Replaces and Retires lines; nothing dropped or deleted; no setting, job or validator change', () => {
  expect(M).toMatch(/^-- Replaces: the three-form substring date check in security\.d74_intake_proofs_v1/m)
  expect(M).toMatch(/^-- Retires: DATE_NOT_IN_QUOTE holds for quotes that print the read date with an abbreviated month/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings|pilot_write_validator|\bgrant\b/i)
})

test('five exact forms, each a whole date; commas and spacing ignored', () => {
  for (const f of ["to_char(p_date,'FMDD FMMonth YYYY')", "to_char(p_date,'DD FMMonth YYYY')", "to_char(p_date,'FMMonth FMDD YYYY')",
    "to_char(p_date,'FMDD Mon YYYY')", "to_char(p_date,'DD Mon YYYY')"]) expect(body).toContain(f)
  expect(body).toContain("lower(regexp_replace(replace(p_quote,',',''),'\\s+',' ','g')) ~ ('(^|[^0-9a-z])'||lower(form)||'([^0-9a-z]|$)')")
})

test('the proof swaps only the date step, by one exact replacement', () => {
  expect(body).toContain("if (length(d)-length(replace(d,o,'')))/length(o)<>1 then")
  expect(body).toContain("when not coalesce(security.d74_date_in_quote_v1(r.fact->>'quote',r.read_date),false)\n        then 'DATE_NOT_IN_QUOTE'")
  expect((body.match(/\$o\$/g) || []).length).toBe(4)
})

test('only rows held for DATE_NOT_IN_QUOTE that now prove the date are queued, once, with their active official link', () => {
  expect(body).toContain("where x.reason='DATE_NOT_IN_QUOTE'")
  expect(body).toContain("and security.d74_date_in_quote_v1(x.quote,(x.proposed_value->>'start_date')::date)")
  expect(body).toContain("join catalogue.course_links l on l.course_id=x.course_id and l.url=e.source_url and l.status='active'")
  expect(body).toContain('on conflict do nothing;')
})

test('(b) the fee proof adds only the AU$ mark, by one exact replacement; AU$ rows are queued once', () => {
  expect(body).toContain("o text:=$o$('(\\mAUD\\M[[:space:]]*[$]?[[:space:]]*|\\mA[$][[:space:]]*|(?<![[:alpha:]])[$][[:space:]]*)'$o$;")
  expect(body).toContain("n text:=$n$('(\\mAUD\\M[[:space:]]*[$]?[[:space:]]*|\\mAU?[$][[:space:]]*|(?<![[:alpha:]])[$][[:space:]]*)'$n$;")
  expect(body).toContain("where x.reason='AUD_VALUE_NOT_IN_QUOTE' and x.quote ~ '\\mAU[$]'")
})

test('the integration fixture proves the forms, the swap, the queue and that admitted rows are unaffected', () => {
  expect(T).toContain("('Semester 1 (11 Feb, 2027)', date '2027-02-01', false)")
  expect(T).toContain("('starts 6 Sept 2027', date '2027-09-06', false)")
  expect(T).toContain('T4 % admitted intake rows no longer prove their date')
  expect(T).toContain('T5.3 % queued VU per-semester rows were not held on basis')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1748/)
})
