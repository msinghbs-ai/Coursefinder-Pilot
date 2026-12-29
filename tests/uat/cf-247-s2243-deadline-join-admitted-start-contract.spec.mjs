// Guards: CF-247 s2243 Deadline-JoinByAdmittedStart (COORD-S1 release 426 §1, approved by name under item 2): with no course section layout,
// the central closing date is joined to the course's own receipted start row on the exact start date with exactly one closing date; a course
// whose page reads its own closing date is held; every other check kept; the course section proof unchanged where a layout exists; Rule 0 (no
// term, date, address or university in code).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217230020_cf247_s2243_deadline_join_admitted_start.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2243_deadline_join_admitted_start.sql', 'utf8')
const body = MIG.slice(MIG.indexOf('create or replace function security.d74_deadline_central_proofs_v1'))

test('the start-row route runs only without a course section layout, on a receipt naming the row, its evidence and its date', () => {
  expect(MIG).toContain("if md5(d) <> '1d150fce1ff8d49b95cf33bddd2f313e' then raise exception")
  expect(body).toContain("v_start := v_sec = '{}'::jsonb;")
  expect(body).not.toMatch(/if v_sec = '\{\}'::jsonb or/)
  expect(body).toContain("a.area = 'intakes' and a.detail->>'table' = 'catalogue.course_intakes' and a.detail->>'row_id' = i.id::text")
  expect(body).toContain("a.detail#>>'{evidence,id}' = i.evidence_id::text")
  expect(body).toContain("coalesce(a.detail#>>'{after,start_date}', a.detail#>>'{value,start_date}') = i.start_date::text")
  expect(body).toContain("security.provider_page_host_v1(p_provider, se.source_url) = 'own'")
  expect(body).toContain("when v_start and j.rcpt is null then 'START_ROW_RECEIPT_MISSING'")
  expect(body).toContain("when v_start then (select array_agg(distinct ce.deadline) from cen ce where ce.start_date = r.start_date)")
  expect(body).toContain("when v_start and coalesce(cardinality(j.dls), 0) <> 1 then 'CENTRAL_TERM_MISMATCH'")
})

test('a page that reads its own closing date is held, and every earlier check is kept in its place', () => {
  expect(body).toContain("when j.own_close then 'COURSE_PAGE_PRINTS_DEADLINE'")
  const order = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'COURSE_PAGE_PRINTS_DEADLINE',
    'START_ROW_RECEIPT_MISSING', 'TERM_LABEL_UNSUPPORTED', 'CENTRAL_ALTERNATE_DATES', 'CENTRAL_LEVEL_NOT_CONFIGURED', "'COURSE_SECTION_'",
    'CENTRAL_TERM_MISMATCH', 'DEADLINE_DATE_INVALID', 'DEADLINE_PAST_DISPLAY_UNVERIFIED', 'MANUAL_LOCK', "else 'ROW_VERIFIED'"]
  let at = 0
  for (const k of order) { const i = body.indexOf(k, at); expect(i, k).toBeGreaterThan(-1); at = i }
  expect(body).toContain("when not v_start and j.sp is null then 'TERM_LABEL_UNSUPPORTED'")
  expect(body).toContain('security.course_section_term_proof_v1(r.printed, v_sec, r.course_code, r.parts, r.start_date)')
  expect(body).toContain("security.provider_page_host_v1(p_provider, c.source_url) = 'own'")
})

test('no catalogue value, drop, delete or schedule; housekeeping lines present; the rolled-back test covers the cases', () => {
  expect(body).not.toMatch(/\b(January|February|March|April|June|July|August|September|October|November|December|Semester|Trimester|Term [0-9A-Z])\b/)
  expect(body).not.toMatch(/https?:\/\/|\b20[0-9]{2}-[0-9]{2}-[0-9]{2}\b/)
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s|\bdelete\s+from\b|cron\.schedule|create\s+temp/i)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2243")
  for (const k of ['s2243 (1)', 's2243 (2)', 's2243 (3)', 's2243 (4)', 's2243 (5)', 's2243 (6)', 's2243 (7)', 's2243 (8)'])
    expect(DBT).toContain(k)
})
