// Guards: CF-247 s1884, PR J part 2 "Prove in container, promote in DB" (APPROVED BY NAME, Platform Admin 10 Dec 2026 15:33 AEDT; COORD-20261210-1535-APPROVED-J): the reader container runs D74's page-local intake, closing-date and duration checks from the snapshot (PostgreSQL to_char date formats translated exactly or not at all), the database keeps the live checks in D74's own order, the existing ticks promote through the picks, and the equivalence scope is a setting (rules_sha by default)
// CF-247 s1884. supabase/functions/coverage-sweep/d74-proof.ts, supabase/migrations/20261214190000_cf247_pr_j2_dated_fields_in_container.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const MIG = 'supabase/migrations/20261214190000_cf247_pr_j2_dated_fields_in_container.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const proof = () => import(pathToFileURL('supabase/functions/coverage-sweep/d74-proof.ts').href)
const body = (s, name) => { const i = s.indexOf(`create or replace function security.${name}(`); expect(i, name).toBeGreaterThan(-1); return s.slice(i, s.indexOf('$function$;', i)) }
const reasons = (b) => [...b.slice(b.indexOf('    case\n')).matchAll(/then '([A-Z_]+)'/g)].map((m) => m[1]).filter((x, i, a) => x !== a[i - 1])

// D74's reason order as live on 10 Dec 2026 18:00 AEDT (security.d74_intake_proofs_v1, d74_deadline_proofs_v1, d74_duration_proofs_v1; repeats folded)
const D74_INTAKES = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'INTERNATIONAL_VIEW_UNPROVED', 'TARGET_YEAR_UNPROVED',
  'QUOTE_NOT_ON_PAGE', 'CAMPUS_UNPROVED', 'DATE_NOT_IN_QUOTE']
const D74_DEADLINE = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'INTERNATIONAL_VIEW_UNPROVED', 'DEADLINE_DATE_INVALID',
  'QUOTE_NOT_ON_PAGE', 'DATE_NOT_IN_QUOTE', 'MANUAL_LOCK', 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE', 'DEADLINE_FOR_EARLIER_INTAKE', 'DEADLINE_TOO_FAR_BEFORE_START',
  'FIELD_ALREADY_FILLED', 'DEADLINE_CONFLICT']
const D74_DURATION = ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'DURATION_AMBIGUOUS', 'DURATION_VALUE_INVALID',
  'DURATION_UNIT_UNKNOWN', 'QUOTE_NOT_ON_PAGE', 'MANUAL_LOCK', 'FIELD_ALREADY_FILLED']

test('to_char date formats print as PostgreSQL prints them, or are not translated', async () => {
  const p = await proof()
  expect(p.toChar('2031-03-02', 'FMDD FMMonth YYYY')).toBe('2 March 2031')
  expect(p.toChar('2031-03-02', 'DD Month YYYY')).toBe('02 March     2031')   // Month is padded to nine characters without FM
  expect(p.toChar('2031-03-02', 'FMMonth FMDD, YYYY')).toBe('March 2, 2031')
  expect(p.toChar('2031-03-02', 'DD Mon YYYY')).toBe('02 Mar 2031')
  expect(p.toChar('2031-03-02', 'DD-FMMonth-YYYY')).toBe('02-March-2031')
  expect(() => p.toChar('2031-03-02', 'DD Q YYYY')).toThrow()          // an unknown pattern is not translated
})

test('intake, closing-date and duration checks read every rule from the snapshot', async () => {
  const p = await proof()
  const s = { year: 2031, intakes: { date_formats: ['FMDD FMMonth YYYY'], year_sources: ['quote', 'page_heading'], calendar: null },
              duration: { patterns: ['([0-9]+)\\s+(years?)\\s+full-time'], unit_words: ['year=years', 'years=years'] } }
  const page = 'Course 2031. Starts 2 March 2031. Duration: 3 years full-time. Applications close 30 November 2030.'
  const i = p.intakeChecks({ international_view: true, intakes: [{ year: 2031, date: '2031-03-02', quote: 'Starts 2 March 2031', kind: 'dated' }] }, page, null, 2031, s)
  expect(i.rows[0]).toMatchObject({ ordinal: 1, checks: { read_date: true, target_year: true, quote_on_page: true, date_in_quote: true } })
  expect(p.intakeChecks({ intakes: [{ year: 2030, date: '2030-03-02', quote: 'x', kind: 'dated' }] }, page, null, 2031, s).rows[0].checks.target_year).toBe(false)
  const d = p.deadlineChecks({ closing_date: { date: '2030-11-30', quote: 'Applications close 30 November 2030' } }, page, null, 2031, s)
  expect(d.checks).toMatchObject({ read_date: true, quote_on_page: true, date_in_quote: true })
  const u = p.durationChecks(page, null, s)
  expect(u).toMatchObject({ n: 1, value: 3, unit: 'years', quote: '3 years full-time' })
  // calendar defaults when the page prints no intake of the year (security.d74_calendar_intakes_v1)
  const cal = { default_intakes: 'true', periods: { 'Semester 1': '2031-03-03', 'Semester 2': '2031-07-28' }, quotes: { 'Semester 1': 'Semester 1 begins' } }
  const c = p.intakeChecks({ intakes: [] }, page, null, 2031, { ...s, intakes: { ...s.intakes, calendar: cal } })
  expect(c.rows.map((r) => [r.ordinal, r.fact.kind, r.fact.period])).toEqual([[1, 'calendar_default', 'Semester 1'], [2, 'calendar_default', 'Semester 2']])
})

test('the database keeps D74\'s own reason order for the three fields', () => {
  const s = sql()
  expect(reasons(body(s, 'd74_intake_proofs_from_candidates_v1'))).toEqual(D74_INTAKES)
  expect(reasons(body(s, 'd74_deadline_proofs_from_candidates_v1'))).toEqual(D74_DEADLINE)
  expect(reasons(body(s, 'd74_duration_proofs_from_candidates_v1'))).toEqual(D74_DURATION)
  // the live checks stay in the database
  const i = body(s, 'd74_intake_proofs_from_candidates_v1')
  for (const x of ['d74_calendar_default_v1', 'd74_rule_b_v1', 'd74_intake_on_filled_v1', 'catalogue.campuses']) expect(i).toContain(x)
  expect(body(s, 'd74_deadline_proofs_from_candidates_v1')).toContain('pipeline.manual_locks')
  expect(body(s, 'd74_duration_proofs_from_candidates_v1')).toContain('pipeline.manual_locks')
})

test('the batch writers read through the picks; the scope is a setting; part 2 rows have their own tables', () => {
  const s = sql()
  for (const f of ['intake', 'deadline', 'duration']) {
    expect(s).toContain(`select v.* from security.d74_${f}_proofs_pick_v1(p_provider,p_job,p_year) v`)
    expect(body(s, `d74_${f}_proofs_pick_v1`)).toContain(`security.d74_${f}_proofs_v1(p_provider, p_job, p_year)`)
  }
  expect(s).toMatch(/\('pipeline', 'd74\.equivalence_scope', [^]*?'"rules_sha"'::jsonb/)
  expect(body(s, 'd74_proof_equivalence_clean_v1')).toContain("'build'")
  expect(s).toContain("field text not null check (field in ('intakes', 'deadline', 'duration'))")
  expect(s).not.toMatch(/\bdrop\s+(constraint|table|function)\b/i)
  expect(body(s, 'd74_proof_compare_tick_v1')).toContain('d74_proof_compare_rows_v1')
})
