// Guards: CF-247 s1996 Engine-IntakeScopedDeadline (Platform Admin approval, PC-MEL-DEADLINE-20261217, admin #3471): each application-round clause is read with its own intake month and one printed intake year (before the label, between the label and the brackets, or inside them) and binds only to that intake; a clause with no intake year, two years or an unlisted audience is not read; a configured university's unscoped date is never bound by nearest start; an unconfigured university's snapshot, fingerprints and judgement are unchanged
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

const MIG = fs.readFileSync('supabase/migrations/20261217180100_cf247_s1996_intake_scoped_deadline.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
async function load() {
  const out = path.join(os.tmpdir(), `s1996-d74-proof-${process.pid}.mjs`)
  execFileSync('node_modules/.bin/esbuild', ['supabase/functions/coverage-sweep/d74-proof.ts', '--bundle', '--format=esm', '--platform=node', `--outfile=${out}`])
  return import(out)
}
const S = { year: 2027, intakes: { date_formats: ['FMDD FMMonth YYYY'] }, deadline: { due_phrases: ['applications? due'], audience_markers: [] } }

test('s1996 container: one row per clause with its own intake; unread without one intake year or with an unlisted audience', async () => {
  const m = await load()
  const page = ['Mid year (July 2027) Applications due 31 May 2027', 'Start year (February intake) applications due 15 February 2027',
    '2027 Mid Year (July intake) applications due 18 May 2027', 'Start year 2027 (Feb) - Domestic fee applications due 7 February 2027',
    'Start-year (March 2027 intake) applications due 2 January 2027', 'Mid year (July intake) Start-year (March 2027 intake) applications due: 21 January 2027',
    'Summer 2027 (February 2026 intake) applications due 1 December 2026'].join('\n')
  const rows = m.scopedDeadlineRows(page, null, 2027, S)
  expect(rows.map((r) => [r.fact.intake_month, r.fact.intake_year, r.fact.date])).toEqual([[7, 2027, '2027-05-31'], [7, 2027, '2027-05-18'], [3, 2027, '2027-01-02'], [3, 2027, '2027-01-21']])
  expect(rows.every((r) => r.checks.quote_on_page && r.checks.date_in_quote)).toBe(true)
  expect(m.scopedDeadlineRows(page, null, 2027, { ...S, deadline: { ...S.deadline, audience_markers: ['domestic fee'] } }).length).toBe(5)
  expect(m.scopedDeadlineRows(page, null, 2027, { year: 2027, intakes: {} })).toEqual([])
  const fields = { closing_date: { date: '2027-01-02', quote: 'applications due 2 January 2027' }, international_view: true }
  const plain = m.d74Proof(fields, page, null, { ...S, deadline: undefined }).rows.find((r) => r.field === 'deadline')
  expect(plain.rows).toBeUndefined(); expect(plain.checks.scoped_config).toBeUndefined()
  const scoped = m.d74Proof(fields, page, null, S).rows.find((r) => r.field === 'deadline')
  expect(scoped.checks.scoped_config).toBe(true); expect(scoped.rows.length).toBe(4)
})

test('s1996 database: guarded edits; scoped binding by intake year and month; unconfigured unchanged; the phrases are configuration', () => {
  for (const md5 of ['8e25119b888858e31a733c75f5e7d5fb', '99fe6a0fd6c42cae3b6aa11a89c71dda', 'cd6a7b1d7db70f498821e643d3278afc', 'ffbcb725f751638a228fe6d249773f6e'])
    expect(MIG).toContain(`<> '${md5}' then`)
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null)")
  expect(CODE).toContain("extract(month from i.start_date)::int = pg.scoped_month")
  for (const r of ['DEADLINE_NOT_SCOPED_TO_INTAKE', 'DEADLINE_INTAKE_NOT_HELD', 'DEADLINE_INTAKE_AMBIGUOUS', 'DEADLINE_INTAKE_YEAR_NOT_TARGET', 'DEADLINE_NOT_BEFORE_START']) expect(CODE).toContain(`'${r}'`)
  expect(CODE).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|applications? due|delete from|drop |cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1996/intake-scoped-deadline-sql-test.sql', 'utf8')
  for (let n = 1; n <= 9; n++) expect(fx).toContain(`'PASS ${n} `)
})
