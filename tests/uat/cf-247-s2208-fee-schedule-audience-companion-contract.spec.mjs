// Guards: CF-247 s2208 FeeSchedule-AudienceCompanion (COORD-S1 release 261 §2; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation): a fee list that proves no audience itself may be proved by one stored copy of the university's own page that its registration names with the verbatim line; it counts only when the page is on the provider's own site, the line is on that stored copy, it names the international audience under the existing audience rules with no other year, the page links the list or prints its exact title and year, and the list names no other audience; it proves the audience only; every receipt cites both copies; set or cleared through one logged route with a reason; never a looser check (release 261 §3).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const ETL = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const SQL = fs.readFileSync('supabase/migrations/20261217227966_cf247_s2208_fee_schedule_audience_companion.sql', 'utf8')
const BODY = SQL.replace(/^--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2208_fee_schedule_audience_companion.sql', 'utf8')
const section = (start, end) => { const i = ETL.indexOf(start), j = ETL.indexOf(end, i); return ETL.slice(i, j).replace(/export function/g, 'function') }
const R = new Function(transformSync(section('export function documentAudienceLine', '// PR-B B1 (CF-247, COORD-20261209-020): the English language tables')
  + section('const CODE_CELL', 'const j = (b: unknown'), { loader: 'ts' }).code
  + '\nreturn { retainedScheduleYearContext, audienceCompanionCheck }')()

// invented pages (no university, address or catalogue value)
const listUrl = 'https://www.example.edu/files/fees-2027.pdf'
const doc = [/\binternational students?\b/i], other = [/\bdomestic\b/i]
const quote = 'Fees for international students are listed in the 2027 fee schedule below.'
const html = `<html><body><h1>Fees</h1><p>${quote} <a href="/files/fees-2027.pdf">Download</a></p></body></html>`
const lines = ['Fees', quote + ' Download']
const list = ['Example University 2027 tuition fees per year', 'Course | Code | Fee', 'Bachelor of Example | 012345A | $30,000']
const base = { quote, companionLines: lines, companionHtml: html, listUrl, listTitle: 'Example fee schedule', feeYear: 2027, listLines: list, documentAudience: doc, otherAudience: other }

test('the companion counts only with every condition; each failure has its own reason', () => {
  expect(R.audienceCompanionCheck(base)).toEqual({ ok: true, line: quote })
  expect(R.audienceCompanionCheck({ ...base, companionLines: ['Fees', 'Something else'] }).reason).toBe('AUDIENCE_COMPANION_LINE_NOT_ON_COPY')
  expect(R.audienceCompanionCheck({ ...base, quote: 'Fees are listed in the fee schedule below for all students.', companionLines: ['Fees are listed in the fee schedule below for all students.'] }).reason)
    .toBe('AUDIENCE_COMPANION_LINE_NOT_THE_AUDIENCE')
  expect(R.audienceCompanionCheck({ ...base, documentAudience: [] }).reason).toBe('AUDIENCE_COMPANION_LINE_NOT_THE_AUDIENCE')  // no audience rule configured: nothing proved
  const both = 'Fees for international and domestic students are listed below.'
  expect(R.audienceCompanionCheck({ ...base, quote: both, companionLines: [both] }).reason).toBe('AUDIENCE_COMPANION_LINE_NOT_THE_AUDIENCE')
  const later = 'Fees for international students in 2028 are listed below.'
  expect(R.audienceCompanionCheck({ ...base, quote: later, companionLines: [later] }).reason).toBe('AUDIENCE_COMPANION_LINE_OTHER_YEAR')
  expect(R.audienceCompanionCheck({ ...base, companionHtml: html.replace('/files/fees-2027.pdf', '/files/other.pdf') }).reason).toBe('AUDIENCE_COMPANION_DOES_NOT_NAME_THE_LIST')
  expect(R.audienceCompanionCheck({ ...base, listLines: [...list, 'Domestic students pay a different fee'] }).reason).toBe('AUDIENCE_COMPANION_LIST_NAMES_OTHER_AUDIENCE')
})

test('the list may instead be named by its exact title and year on the page', () => {
  const page = ['Fees', quote, 'See the Example fee schedule 2027 for every course.']
  const noLink = { ...base, companionLines: page, companionHtml: `<p>${quote}</p><p>See the Example fee schedule 2027 for every course.</p>` }
  expect(R.audienceCompanionCheck(noLink)).toEqual({ ok: true, line: quote })
  expect(R.audienceCompanionCheck({ ...noLink, companionLines: ['Fees', quote, 'See the Example fee schedule 2026 for every course.'] }).reason)
    .toBe('AUDIENCE_COMPANION_DOES_NOT_NAME_THE_LIST')
})

test('the year context uses the companion line only where the list proves no audience itself; the table heading still proves year and period', () => {
  const sc = { fee_year: 2027, fee_period: 'year' }
  expect(R.retainedScheduleYearContext(list, sc, doc, other)).toBeNull()
  expect(R.retainedScheduleYearContext(list, sc, doc, other, {}, undefined, quote)).toBe(`${quote}\nExample University 2027 tuition fees per year`)
  // a list that states its audience keeps its own proof; the companion is not used
  const own = ['International students 2027 tuition fees per year', ...list.slice(1)]
  expect(R.retainedScheduleYearContext(own, sc, doc, other, {}, undefined, quote)).toBe('International students 2027 tuition fees per year')
  // the companion never proves a year: a list with no heading of the year stays unproved
  expect(R.retainedScheduleYearContext(['Tuition fees per year', ...list.slice(1)], sc, doc, other, {}, undefined, quote)).toBeNull()
})

test('the reader: fetched only when the list proves no audience; held copy, own site twice, bytes checked; the reason is returned', () => {
  expect(ETL).toContain('if (!split && retainedOnly && !retainedScheduleYearContext(headingRows, sc, readRules.docAudience || [], readRules.otherAudience || [], readRules.periodPatterns || {}, sc.amountHeader)) {')
  expect(ETL).toContain('c.rpc("svc_fee_schedule_audience_companion_v1", { p_schedule: t(body.schedule), p_fee_year: sc.fee_year })')
  expect(ETL).toContain('else if (comp.own_site !== true || !su2 || !(await ownSite(c, sc.provider_cricos, su2))) outcome = "AUDIENCE_COMPANION_NOT_OWN_SITE";')
  expect(ETL).toContain('if (want !== await hex(stored) && want !== await hex(bytes)) outcome = "AUDIENCE_COMPANION_COPY_CHANGED";')
  expect(ETL).toContain('retainedScheduleYearContext(headingRows, sc, readRules.docAudience || [], readRules.otherAudience || [], readRules.periodPatterns || {}, sc.amountHeader, companionLine) : null;  // s2000; s2021; s2208')
  expect(ETL).toContain('reason: "FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED", ...(companion ? { audience_companion: companion } : {}),')
  const fn = section('export function audienceCompanionCheck', '// PR-B B1 (CF-247')
  expect(fn).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/[a-z]|domestic|\binternational\b/i)  // RULE 0 §5 and §7: audience words come from the rules
})

test('migration: one new column, one logged set route, one read, receipts cite both copies; housekeeping; nothing dropped; G3 untouched', () => {
  expect(SQL).toMatch(/^-- Replaces: public\.svc_fee_schedule_apply_verified_v1 body \(s2206 form; same signature\)/m)
  expect(SQL).toMatch(/^-- Retires: nothing$/m)
  expect(BODY).toMatch(/do \$pre\$[\s\S]*1528d4679376e7b4d4e552815b6c0572[\s\S]*26c2bcdd3a90602390f9913e0e4a8d2b[\s\S]*end \$pre\$/)
  expect(BODY).toContain('alter table pipeline.fee_schedule_registrations add column if not exists audience_companion jsonb;')
  expect(BODY).toContain('comment on column pipeline.fee_schedule_registrations.audience_companion is')
  expect(BODY).toContain("if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: give a reason'; end if;")
  for (const k of ['AUDIENCE_COMPANION_COPY_NOT_HELD', 'AUDIENCE_COMPANION_IS_THE_LIST', 'AUDIENCE_COMPANION_NOT_OWN_SITE']) expect(BODY).toContain(k)
  expect(BODY).toContain("values ('fees', 'fee_schedule_audience_companion_set', reg.schedule_key,")
  expect(BODY).toContain("jsonb_build_object('schedule', reg.schedule_key, 'fee_year', reg.fee_year, 'before', reg.audience_companion, 'after', v_after,")
  expect(BODY).toContain("if reg.audience_companion is not null and split_part(p_year_context, E'\\n', 1) = reg.audience_companion->>'quote' then")
  expect(BODY).toContain("|| case when v_companion is not null then jsonb_build_object('audience_companion', v_companion) else '{}'::jsonb end  -- CF-247 s2208")
  expect(BODY).toContain("'proves', 'audience'")
  expect(BODY).toContain('grant execute on function security.fee_schedule_audience_companion_set_v1(text, integer, uuid, text, text, text) to service_role;')
  expect(BODY).toContain('grant execute on function public.svc_fee_schedule_audience_companion_v1(text, integer) to service_role;')
  expect(BODY).toContain("if exists (select 1 from pipeline.fee_schedule_registrations where audience_companion is not null) then")
  expect(BODY).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp/i)
  expect(BODY).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  const own = BODY.slice(BODY.indexOf('create or replace function security.fee_schedule_audience_companion_set_v1'))
  expect(own).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|\b20[0-9]{2}\b(?! Dec| AEDT)/i)  // RULE 0 §5
})

test('rolled-back database test: each route case', () => {
  for (const k of ['s2208 (A)', 's2208 (B)', 's2208 (C)', 's2208 (D)']) expect(DBT).toContain(k)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2208")
  expect(DBT).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|https?:\/\//)
})
