// Guards: CF-247 s1967 Engine-FirstYearFeeBasis (Platform Admin approval by name 16 Dec 2026 11:51; Programme Control D-CQU-2 #3163, #3177; S2-Build-Reader #3170): a first-year fee is stored, compared and shown as first_year, never annual, and never replaces an annual fee; an annual reading of another period's wording is unproved; the platform's period wording is read beside the university's; TS proof and SQL twin agree on Programme Control's 24 cases.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { feeChecks, basisFamily, otherPeriodWording } from '../../supabase/functions/coverage-sweep/d74-proof.ts'

const MIG = fs.readFileSync('supabase/migrations/20261217171700_cf247_s1967_engine_first_year_fee_basis.sql', 'utf8')
const CSV = fs.readFileSync('tests/fixtures/s1967/PC-V74-FIRST-YEAR-24.csv', 'utf8').trim().split('\n').slice(1).map((l) => l.match(/"([^"]*)"/g).map((x) => x.slice(1, -1)))
const SQL24 = fs.readFileSync('tests/fixtures/s1967/first-year-24-sql-test.sql', 'utf8')

function direct(line, period, uni, plat) {
  const all = [...new Set([...uni, ...plat])]
  const annual = all.filter((x) => x.split('=')[0].trim() === 'annual').map((x) => x.slice(x.indexOf('=') + 1))
  const snap = { fees: { period_patterns: all, basis_rx: annual.length ? `\\m(${annual.join('|')})\\M` : null, allowed_periods: ['annual', 'year', 'first_year', 'semester', 'trimester', 'session', 'total'], aud_rx: 'A\\$\\s?', year_sources: ['quote'] } }
  return feeChecks({ fee: { amount: '30000', quote: line, period, year: 2027 } }, line, 'https://u.invalid/c', 2027, snap)?.checks.basis_proved === true
}

test("Programme Control's 24 first-year cases (#3177): the TS proof gives the expected direct result with the university's list beside the platform's", () => {
  expect(CSV.length).toBe(24)
  const wrong = []
  for (const [id, line, period, conflicting, , corrected, , expected] of CSV) {
    const got = direct(line, period, conflicting.split(';').filter(Boolean), corrected.split(';').filter(Boolean))
    if (String(got) !== expected) wrong.push(`${id}: ${period} "${line}" got ${got} want ${expected}`)
  }
  expect(wrong).toEqual([])
})

test('first_year is its own family; an annual reading of first-year wording is unproved; an annual reading of annual wording is proved', () => {
  expect(basisFamily('first_year')).toBe('first_year')
  expect(basisFamily('indicative_annual')).toBe('annual')
  expect(basisFamily('annual')).toBe('annual')
  const s = { fees: { period_patterns: ['first_year=first[- ]year|1st[- ]year|year 1', 'annual=annual|per year', 'semester=per semester'] } }
  expect(otherPeriodWording(s, '2027 first-year tuition A$30,000', null)).toBe(true)
  expect(otherPeriodWording(s, '2027 tuition A$45,000 per year', null)).toBe(false)
  expect(otherPeriodWording(s, '2027 tuition A$45,000', 'A$22,500 per semester')).toBe(true)
  const plat = ['first_year=first[- ]year|1st[- ]year|year 1', 'annual=annual|per year']
  expect(direct('2027 indicative first-year tuition fee A$30,000', 'annual', ['annual=first[- ]year|annual'], plat)).toBe(false)
  expect(direct('2027 annual tuition fee A$45,000', 'annual', [], plat)).toBe(true)
  expect(direct('2027 first-year tuition fee A$30,000', 'first_year', [], plat)).toBe(true)
})

test('the migration: every body guarded, the writer keeps first_year, its own family, the annual band for its level, the platform wording beside the university, the portal never yearly, build declared, no catalogue value', () => {
  for (const md5 of ['24ce6ac532349396b0efa3fe90559d2a', '76596989722f694cc2205b8b76189da1', 'eb04adaa46ea644cfcda3fa19d6cac45', '64a8e3bef9513cb10b25583532c48b9d',
    'd99f71d8b770c4b453e590c45f162435', 'f186be4d9743000fead1eb555e4f943c', '380bb0e266618ba53fb43904023a08fc', 'bcde738736877ab6acb036982c35a457']) expect(MIG).toContain(`<> '${md5}' then raise exception`)
  expect(MIG).toContain("return jsonb_build_object('amount', p_amount, 'basis', 'first_year', 'rule', 'first_year');")
  expect(MIG).toContain("$b$'per_year', 'indicative_annual',  -- s1967: first_year is its own family (D-CQU-2)$b$")
  expect(MIG).toContain("in ('annual', 'first_year') then security.d74_fee_level_reason_v1(p_course, p_amount)")
  expect(MIG).toContain('create function security.d74_fee_other_period_v1(p_provider uuid, p_quote text, p_period_quote text)')
  expect(MIG).toContain("and security.d74_fee_other_period_v1(p_provider,f.quote,f.fee_period_quote) then 'FEE_BASIS_UNPROVED'")
  expect((MIG.match(/security\.reader_rule_v1\(null, 'fees', 'period_patterns', null\)/g) || []).length).toBeGreaterThanOrEqual(6)  // the platform list beside the university's: period proof, other-period check, snapshot
  expect(MIG).toContain("'per_year', case when o->>'basis' = 'first_year' then null else (o->>'amount')::numeric end")
  expect(MIG).toContain("perform security.d74_build_declare_v1('s1967 Engine-FirstYearFeeBasis release: declares its own security.d74_* bodies; key kept', false);")
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema)\b|\bdelete\s+from\b|cron\.schedule|insert into pipeline\.reader_rules\b/i)
  expect(MIG).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\bA\$\s?[0-9]/)
  expect(MIG).not.toMatch(/public\.website_v2_|zoho_edge_|website_edge_|\bapi\./)  // G3: no frozen consumer body is edited
})

test("the SQL twin fixture runs the same 24 cases in one rolled-back transaction against the platform's own functions", () => {
  expect(SQL24).toMatch(/^begin;$/m)
  expect(SQL24).toMatch(/^rollback;$/m)
  expect((SQL24.match(/^\s+\(\d+, '[0-9a-f-]{36}'::uuid, '/gm) || []).length).toBe(48)  // 24 rule rows and 24 checks
  expect(SQL24).toContain('security.d74_fee_other_period_v1(c.prov, c.line, null)')
  expect(SQL24).toContain('security.d74_fee_period_proved_v1(c.prov, c.period, c.line, null)')
})

test('portal and Admin: a first-year fee reads "for the first year", is its own period (never multiplied into a total), and keeps its basis when an Admin saves it', async () => {
  const fmt = await import('../../portal/src/lib/courseDetailFormat.js')
  expect(fmt.feePeriodText({ basis: 'first_year' })).toBe('for the first year')
  expect(fmt.feePeriodText({ basis: 'annual' })).toBe('per year')
  expect(fmt.feePeriodText({ basis: 'indicative_annual' })).toBe('per year')
  expect(fmt.feeIsPerPeriod({ basis: 'first_year' })).toBe(true)
  expect(fmt.feeLabel({ fee_type: 'provider_current_tuition', basis: 'first_year' })).toBe('Tuition for the first year (provider)')
  expect(fmt.feeLabel({ fee_type: 'provider_current_tuition', basis: 'annual' })).toBe('Tuition per year (provider)')
  const listEdit = fs.readFileSync('src/ListEdit.jsx', 'utf8'), inbox = fs.readFileSync('src/Layer4Inbox.jsx', 'utf8')
  expect(listEdit).toContain("['first_year','first year']")
  expect(inbox).toContain("first_year:'first year'")
})
