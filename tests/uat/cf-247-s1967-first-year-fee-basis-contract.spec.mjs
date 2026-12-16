// Guards: CF-247 s1967 Engine-FirstYearFeeBasis (Platform Admin approval by name 16 Dec 2026 11:51; Programme Control D-CQU-2 #3163, #3177; S2-Build-Reader #3170): a first-year fee is stored, compared and shown as first_year, never annual, and never replaces an annual fee; an annual reading of another period's wording is unproved; the platform's period wording is read beside the university's; TS proof and SQL twin agree on Programme Control's 24 cases.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { feeChecks, basisFamily, otherPeriodWording } from '../../supabase/functions/coverage-sweep/d74-proof.ts'

const MIG = fs.readFileSync('supabase/migrations/20261217172800_cf247_s1967_engine_first_year_fee_basis.sql', 'utf8')
const CSV = fs.readFileSync('tests/fixtures/s1967/PC-V74-FIRST-YEAR-24.csv', 'utf8').trim().split('\n').slice(1).map((l) => l.match(/"([^"]*)"/g).map((x) => x.slice(1, -1)))
const SQL24 = fs.readFileSync('tests/fixtures/s1967/first-year-24-sql-test.sql', 'utf8')
const SQL6 = fs.readFileSync('tests/fixtures/s1967/supersede-6-sql-test.sql', 'utf8')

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
    'd99f71d8b770c4b453e590c45f162435', 'f186be4d9743000fead1eb555e4f943c', '380bb0e266618ba53fb43904023a08fc', 'bcde738736877ab6acb036982c35a457', '62a3bed33daa33ba8b8287f8c0e522c0']) expect(MIG).toContain(`<> '${md5}' then raise exception`)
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

test('S2-Build-Reader #3208 and COORD-S1 12:21: a first-year fee never retires an annual one (both previous-year comparisons check the basis family); Admin and the portal show a first-year fee only when the course has no annual or indicative annual fee', () => {
  const fam = 'and security.fee_basis_family_v1(n.basis) is not distinct from security.fee_basis_family_v1(f.basis)  -- s1967: same basis family only'
  expect(MIG.split(fam).length - 1).toBe(2)
  expect(MIG).toContain("select pg_temp.edit('security.course_previous_year_supersede_v1(uuid[])',")
  expect(MIG).toContain("or f.basis = 'first_year' and not exists (select from catalogue.course_fees y where y.course_id = f.course_id and y.status = 'active' and y.fee_type = f.fee_type")
  expect(MIG).toContain("and (o->>'basis' <> 'first_year' or not exists (")
  expect(MIG).toContain("s1967 read-back: a 2027 first-year fee is shown in place of a 2026 annual fee")
  expect(MIG).toContain("s1967 read-back: the previous-year rule does not compare basis families in both places")
  // the six cases run against the real bodies in one rolled-back transaction
  expect(SQL6).toMatch(/^begin;$/m)
  expect(SQL6).toMatch(/^rollback;$/m)
  expect(SQL6).toContain('set local session_replication_role = replica;')
  expect((SQL6.match(/^ \(\d, '/gm) || []).length).toBe(6)
  expect(SQL6).toContain('perform security.course_previous_year_supersede_v1(array[c]);')
  expect(SQL6).toContain("s := security.course_fee_selected_v1(c, 'international', null) -> 'annual_tuition';")
  expect(SQL6).toContain("(1, 'annual 2026, then first-year 2027 arrives', '[[2026,45000,\"annual\"],[2027,30000,\"first_year\"]]', '2026 annual, 2027 first_year', '2026 annual')")
})

test('saved courses and proposals (COORD-S1 12:21): a first-year fee shows its amount labelled "first year", never per year, and is never multiplied into a total', async () => {
  const fmt = await import('../../portal/src/lib/courseDetailFormat.js')
  expect(fmt.feeAmountShown({ per_year: 45000, amount: 45000, basis: 'annual' })).toEqual({ amount: 45000, firstYear: false })
  expect(fmt.feeAmountShown({ per_year: null, amount: 30000, basis: 'first_year' })).toEqual({ amount: 30000, firstYear: true })
  expect(fmt.feeAmountShown({ per_year: null, amount: 30000, basis: 'semester' })).toBe(null)
  expect(fmt.feeAmountShown(null)).toBe(null)
  const { sheetCourse } = await import('../../portal/src/lib/proposals.js')
  const fy = sheetCourse({ course_id: 'c', snapshot: { title: 'T', fee: { per_year: null, amount: 30000, basis: 'first_year', currency: 'AUD', year: 2027 }, duration_value: 3, duration_unit: 'years' } }, 0)
  expect(fy.tuition).toContain('for the first year, 2027 fee')
  expect(fy.tuition).not.toContain('a year')
  expect(fy.tuitionTotal).toBe(null)
  const yr = sheetCourse({ course_id: 'c', snapshot: { title: 'T', fee: { per_year: 45000, amount: 45000, basis: 'annual', currency: 'AUD', year: 2027 }, duration_value: 3, duration_unit: 'years' } }, 0)
  expect(yr.tuition).toContain('a year, 2027 fee')
  expect(yr.tuitionTotal).toContain('in total')
  const saved = fs.readFileSync('portal/src/screens/Saved.jsx', 'utf8'), editor = fs.readFileSync('portal/src/screens/ProposalEditor.jsx', 'utf8')
  expect(saved).toContain("if (shown.firstYear) return { year: [money(shown.amount, f.currency), f.year ? `first year · ${f.year} fee` : `first year · ${FEE_YEAR_NOT_STATED}`], total: [NOT_RECORDED, 'First-year fee only'] }")
  expect(editor).toContain("{per || (firstYear ? `${firstYear} (first year)` : NOT_RECORDED)}")
})

test('a period is proved by words the page prints for this fee: never by an invented period quote, another fee\'s words, or against its own yearly label; any dash or space character counts (S3-Release-QA #3218 F2, F3, F8)', () => {
  const s = { fees: { period_patterns: ['first_year=first[- ]year|1st[- ]year|year (?:1|one)', 'semester=per semester'], basis_rx: '\\m(annual|per year)\\M', allowed_periods: ['year', 'annual', 'first_year', 'semester'], aud_rx: 'A\\$\\s?', year_sources: ['quote'] } }
  const proved = (quote, period_quote, page, period) => feeChecks({ fee: { amount: '30000', quote, period, period_quote, year: 2027 } }, page, 'https://u.invalid/c', 2027, s).checks.basis_proved
  const EACH = '2027 annual tuition fee A$30,000', BARE = '2027 tuition fee A$30,000'
  expect(proved(EACH, 'first year', EACH, 'first_year')).toBe(false)
  expect(proved(BARE, 'first year', BARE, 'first_year')).toBe(false)  // not printed
  expect(proved(EACH, 'first year fee A$25,000', `${EACH}\nAnother course\nfirst year fee A$25,000`, 'first_year')).toBe(false)
  expect(proved(BARE, 'Indicative first year fee', `Indicative first year fee\n${BARE}`, 'first_year')).toBe(true)
  expect(proved(`${BARE} per semester`, null, `${BARE} per semester`, 'semester')).toBe(true)
  for (const d of ['-', ' ', '–', '‑', ' ']) { const q = `2027 first${d}year tuition fee A$30,000`; expect([d, proved(q, null, q, 'first_year')]).toEqual([d, true]); const a = `2027 first${d}year annual fee A$30,000`; expect([d, proved(a, null, a, 'annual')]).toEqual([d, false]) }
  // F10 (S3-Release-QA 14:19): the period quote must be scoped to this fee's own amount; another course's 'first year fee' on the same line proves nothing
  expect(proved(BARE, 'first year', `Course A: ${BARE}. Course B: first year fee A$25,000.`, 'first_year')).toBe(false)
  expect(proved(BARE, 'first year', `Course A: ${BARE}.\nCourse B: first year fee A$25,000.`, 'first_year')).toBe(false)
  expect(proved(BARE, 'Indicative first year fee', `Course | Indicative first year fee\nA | ${BARE}`, 'first_year')).toBe(false)  // #3323: a table row above is not this fee's heading (fail closed)
  expect(MIG).toContain("security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx)")
})

test('period words prove a period only when they belong to this fee\'s own amount: another course\'s or amount\'s label never does (S3-Release-QA #3291 F10)', () => {
  const q = '2027 tuition fee A$30,000', s = { fees: { period_patterns: ['first_year=first[- ]year'], basis_rx: '\\m(annual|per year)\\M', allowed_periods: ['first_year'], aud_rx: '(A?[$][[:space:]]*)', amount_forms: ['{trim}'], year_sources: ['quote'] } }
  const proved = (page, quote = q) => feeChecks({ fee: { amount: '30000', quote, period: 'first_year', period_quote: 'first year', year: 2027 } }, page, 'https://u.invalid/c', 2027, s).checks.basis_proved
  for (const page of [`Course A: ${q}. Course B: first year fee A$25,000.`, `Course A: ${q}\nCourse B: first year fee A$25,000`, `Course B: first year fee A$25,000. Course A: ${q}`,
    `Course B: A$25,000 first year. Course A: ${q}`, `Course B: A$25,000 (first year) Course A: ${q}`, `Course B first year fee 25 000\nCourse A ${q}`, `${q} and first year fee A$25,000`,
    `Course B first year fee: contact us. Course A: ${q}`, `${q}\nFirst year units are listed below`, `First year${' x'.repeat(150)}\n${q}`]) expect(proved(page), page.slice(0, 80)).toBe(false)
  for (const page of [`First year: ${q}`, `First year fee\nCourse A: ${q}`, `${q} (first year)`, `${q} (first year), A$90,000 (total)`, `${q} for the first year`, `${q}\nFirst year: ${q}`])
    expect(proved(page), page.slice(0, 80)).toBe(true)
  expect(proved('2027 first year tuition fee A$30,000', '2027 first year tuition fee A$30,000')).toBe(true)
  // F12: the annual family asks the same of its period quote
  const annual = (page) => feeChecks({ fee: { amount: '30000', quote: q, period: 'year', period_quote: 'per year', year: 2027 } }, page, 'https://u.invalid/c', 2027, { fees: { ...s.fees, allowed_periods: ['year'] } }).checks.basis_proved
  expect(annual(`Course A: ${q}. Course B: A$25,000 per year.`)).toBe(false)
  expect(annual(`Course B: fee per year A$25,000\nCourse A: ${q}`)).toBe(false)
  for (const page of [`${q} per year`, `Fees per year\n${q}`, `${q} (per year)`]) expect(annual(page), page).toBe(true)
  expect(MIG).toContain("and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx),false)$b$);")
  expect(MIG).toContain('create function security.d74_period_quote_owned_v1(p_page text, p_quote text, p_period_quote text, p_aud_rx text)')
  // SS-Programme-Control #3317: a period label on another course's own row above this fee's row proves nothing; a heading and a common header do
  expect(annual(`Course B | Fees per year\nCourse A | ${q}`)).toBe(false)
  expect(proved(`Course B | First year\nCourse A | ${q}`)).toBe(false)
  // #3323: a different first word changes nothing; a table row above is not this fee's heading (fail closed), the common header too
  expect(annual(`Arts | Fees per year\nScience | ${q}`)).toBe(false)
  expect(proved(`Arts | First year\nScience | ${q}`)).toBe(false)
  expect(proved(`Course | First year\nA | ${q}`)).toBe(false)
})
