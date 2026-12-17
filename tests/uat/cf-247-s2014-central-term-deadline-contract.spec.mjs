// Guards: CF-247 s2014 Engine-ReaderGateMaintenance integration of deadline-join.mjs (Admin #3546) and section-proof.mjs (Admin #3556) in D74: a closing date printed on a configured central key dates page is admitted for an intake only when the course's own configured international section proves the same term(s) start on the intake's date, the central page proves that term starts then with one closing date before the start, the date is not past (closed-date display unverified), the course is not on the central page's alternate-dates list and is unlocked; the existing D74 deadline batch and writer are unchanged; every value is configuration
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217181300_cf247_s2014_central_term_deadline.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2014: section proof mirrors section-proof.mjs holds', () => {
  for (const h of ['invalid_scope', 'no_section', 'missing_boundary', 'contradiction', 'identity_or_table', 'unknown_row', 'unproved_date', 'different_start', 'missing_term', 'ambiguous_section'])
    expect(CODE).toContain(`'${h}'`)
  expect(CODE).toContain("if (select count(*) from jsonb_object_keys(hits)) <> cardinality(p_terms) then return jsonb_build_object('hold', 'missing_term'); end if;")
})

test('s2014: D74 central proofs fail closed and stay configuration-driven', () => {
  for (const r of ["'RETAINED_HASH_MISMATCH'", "'DOMESTIC_VIEW_SELECTED'", "'OFFICIAL_COURSE_BINDING_MISSING'", "'TERM_LABEL_UNSUPPORTED'", "'CENTRAL_ALTERNATE_DATES'",
    "'COURSE_SECTION_' || upper(j.sp->>'hold')", "'CENTRAL_TERM_MISMATCH'", "'DEADLINE_DATE_INVALID'", "'DEADLINE_PAST_DISPLAY_UNVERIFIED'", "'MANUAL_LOCK'"]) expect(CODE).toContain(r)
  for (const k of ["'intakes', 'course_section_layout'", "'intakes', 'central_term_layout'", "'intakes', 'central_term_pages'"]) expect(CODE).toContain(k)
  expect(CODE).toContain("<> '824175a9c2af89e23cc5989a49c1a222' then")
  for (const k of ["('intakes', 'course_section_layout'", "('intakes', 'central_term_layout'", "('intakes', 'central_term_pages'"]) expect(CODE).toContain(k)
  expect(CODE).toContain("security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'course_section_layout', '[]'::jsonb))")
  expect(CODE).toContain('return query select * from security.d74_deadline_central_proofs_v1(p_provider, p_job, p_year);')
  expect(CODE).not.toMatch(/newcastle|\b\d{6}[0-9A-Z]\b|https?:\/\/|delete from|drop |cron\.schedule|insert into catalogue/i)
})
