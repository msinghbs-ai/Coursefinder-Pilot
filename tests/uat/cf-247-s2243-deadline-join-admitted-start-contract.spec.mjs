// Guards: CF-247 s2243 Deadline-JoinByAdmittedStart (COORD-S1 release 426 §1, approved by name under item 2): with no course section layout,
// the central closing date is joined to the course's own receipted start row on the exact start date with exactly one closing date; a course
// whose page reads its own closing date is held; S1-Acceptance's four limits (release 427 §1); every other check kept; the course section proof unchanged where a layout exists; Rule 0 (no
// term, date, address or university in code).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217229854_cf247_s2243_deadline_join_admitted_start.sql', 'utf8')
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
  expect(body).toContain("when v_start and (j.on_date <> 1 or coalesce(cardinality(j.dls), 0) <> 1) then 'CENTRAL_TERM_MISMATCH'")
})

test("S1-Acceptance's four limits (release 427 §1): one term on the date, the international line, the apply pages, the course's own date", () => {
  expect(body).toContain("(select count(*) from cen ce where ce.start_date = r.start_date) on_date")
  expect(body).toContain("v_aud := coalesce(v_cen->>'audience_line', '') <> '' and coalesce(security.gdam_printed_v1(v_text, v_cen->>'audience_line'), false);")
  expect(body).toContain("when v_start and (not v_aud or not (v_cen ? 'relative_terms') or not v_stop) then 'CENTRAL_AUDIENCE_UNPROVED'")
  expect(body).toContain("case when jsonb_typeof(v_cen->'stop') = 'array' then v_cen->'stop' else '[]'::jsonb end")
  expect(body).toContain("security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', null)")
  expect(body).toContain("when v_start and jsonb_typeof(v_comp) is distinct from 'array' then 'APPLY_PAGES_NOT_CONFIGURED'")
  expect(body).toContain("then 'COURSE_APPLY_PAGE_UNREAD'")
  expect(body).toContain('select s.course_id from security.course_identity_v2(p_provider, e.id) s where s.step = 1')
  expect(body).toContain("closes as (select distinct pg.course_id from pages pg where pg.own_close)")
})

test('a page that reads its own closing date is held, and every earlier check is kept in its place', () => {
  expect(body).toContain("when exists (select from closes k where k.course_id = j.course_id) then 'COURSE_PAGE_PRINTS_DEADLINE'")
  const order = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'COURSE_PAGE_PRINTS_DEADLINE',
    'APPLY_PAGES_NOT_CONFIGURED', 'COURSE_APPLY_PAGE_UNREAD', 'CENTRAL_AUDIENCE_UNPROVED', 'START_ROW_RECEIPT_MISSING', 'TERM_LABEL_UNSUPPORTED', 'CENTRAL_ALTERNATE_DATES', 'CENTRAL_LEVEL_NOT_CONFIGURED', "'COURSE_SECTION_'",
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
  for (const k of ['s2243 (1)', 's2243 (1b)', 's2243 (1c)', 's2243 (1d)', 's2243 (1e)', 's2243 (1f)', 's2243 (1g)', 's2243 (2)', 's2243 (4b)', 's2243 (3)', 's2243 (4)', 's2243 (5)', 's2243 (6)', 's2243 (7)', 's2243 (8)'])
    expect(DBT).toContain(k)
})
