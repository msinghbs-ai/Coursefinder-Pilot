import { money, dateText, shortMonths, durationText, NOT_RECORDED } from './format.js'
import { zoneDay } from './time.js'

// Pure formatting for the Course details panel and the Entry Requirements screen (no network, so a spec can load it). They read what the platform holds, through portal_course_detail_v1 and
// portal_aer_list_v1 (s1214). Nothing is calculated here: fee lines are shown as recorded and never added together, and
// a value the platform does not hold reads "Not recorded".

export const DELIVERY = { on_campus: 'On campus', online: 'Online', blended: 'Blended', on_campus_and_online: 'On campus and online' }

export const ENTRY_KIND = {
  minimum_grade: 'Minimum grade', prior_qualification: 'Prior qualification', subject_prerequisite: 'Subject requirement',
  work_experience: 'Work experience', portfolio_interview: 'Portfolio or interview', general_note: 'Note', override: 'Other pathway',
}
const words = s => String(s || '').replace(/[_-]+/g, ' ').trim()
const sentence = s => { const t = words(s); return t ? t.charAt(0).toUpperCase() + t.slice(1) : '' }

// s1355: a registered fee is labelled with the course's own register (CRICOS, NZQA, MTCU ... from `regulator.label`), never a fixed one. With no register the label says "registered" only.
export const feeLabel = (f, regulator) => {
  const reg = regulator && regulator.label ? ` (${regulator.label})` : ''
  if (f.fee_type === 'provider_current_tuition') return /total/i.test(f.basis || '') ? 'Tuition for the whole course (provider, indicative)' : FIRST_YEAR.test(f.basis || '') ? 'Tuition for the first year (provider)' : 'Tuition per year (provider)'
  if (f.fee_type === 'tuition') return `Registered tuition for the whole course${reg}`
  if (f.fee_type === 'non_tuition') return `Non-tuition fees for the whole course${reg}`
  if (f.fee_type === 'estimated_total_course_cost') return `Estimated total course cost${reg}`
  return sentence(f.fee_type) || 'Fee'
}
// s1356: "Lowest per year" compares annual fees only when every fee is in one currency; amounts in different currencies are never ranked against each other (no conversion is held).
export function lowestAnnualFee(fees) {
  const held = (fees || []).filter(f => f && Number(f.per_year) > 0)
  if (held.length < 2) return null
  const cur = new Set(held.map(f => String(f.currency || '').toUpperCase()))
  return cur.size === 1 ? Math.min(...held.map(f => Number(f.per_year))) : null
}
export const feeIsAnnual = f => f.fee_type === 'provider_current_tuition' && !/total/i.test(f.basis || '')
export const feeAmount = f => { const p = printedOrHeld(f); const m = money(p ?? f.amount, f.currency); return m ? (p || feeIsPerPeriod(f) ? `${m} ${feePeriodText(f)}` : m) : NOT_RECORDED }  // PR-D D1: a printed period stays with its amount
export const feeAudience = f => (f.audience === 'domestic' ? 'Domestic students' : f.audience === 'international' ? 'International students' : '')

// One academic entry line: the main words, the grade or score where one is held, and where it applies.
export function entryLine(r) {
  const main = r.description || ''
  const value = r.min_value !== null && r.min_value !== undefined && r.min_value !== '' ? `${Number(r.min_value)}${/percent/i.test(r.grade_scale || '') ? '%' : r.grade_scale ? ` (${r.grade_scale})` : ''}` : ''
  const score = r.min_entry_score !== null && r.min_entry_score !== undefined && r.min_entry_score !== '' ? `${Number(r.min_entry_score)}${r.min_entry_score_basis ? ` ${sentence(r.min_entry_score_basis)}` : ''}` : ''
  const grade = r.min_grade && main.includes(r.min_grade) ? '' : (r.min_grade || value || score)
  return { kind: ENTRY_KIND[r.kind] || sentence(r.kind), main, grade, country: r.country_code || '', countryName: r.country_name || '', url: r.source_url || '', asAt: r.as_at || '' }
}
// What applies to a student: lines that name no country apply to everyone; a line that names a country applies to that country only.
export const entryForMarket = (rows, market) => (rows || []).filter(r => !r.country_code || (market && r.country_code === market))
// s1862: a score is printed with the decimals its test's score scale names (ref.english_tests.score_scale.decimals, sent as score_decimals);
// a test with none keeps the number as stored. No test name is written here.
export const scoreText = (v, decimals) => {
  const n = Number(v)
  return Number.isFinite(n) && Number.isInteger(decimals) && decimals >= 0 ? n.toFixed(decimals) : String(Number.isFinite(n) ? n : v)
}
export function englishLine(e) {
  const d = e.score_decimals
  const overall = e.overall_score !== null && e.overall_score !== undefined ? `${scoreText(e.overall_score, d)} overall` : e.score_grade || ''
  const comps = e.component_scores && typeof e.component_scores === 'object' ? Object.entries(e.component_scores).filter(([, v]) => v !== null && v !== '').map(([k, v]) => `${sentence(k)} ${scoreText(v, d)}`) : []
  return { test: e.test_name || e.test_code || 'English test', overall, parts: comps.join(' · '), source: sourceText(e.source, e.last_checked) }
}
// s1855 (FBC-20261208-052): where a row comes from, in plain words with the day it was checked ("University course page, checked 8 Dec 2026"). The
// server sends a plain label (portal.course_english_json_v1, portal.course_detail_v1 fees), never the internal note.
export const sourceText = (source, checked) => (source ? [source, checked ? `checked ${dateText(checked, 'day')}` : ''].filter(Boolean).join(', ') : '')
export function outcomeValue(o) {
  const n = o.value === null || o.value === undefined || o.value === '' ? NaN : Number(o.value)
  if (!Number.isFinite(n)) return NOT_RECORDED
  if (/^[A-Z]{3}$/.test(String(o.unit || ''))) return money(n, o.unit) // s1355: any ISO currency unit (AUD, NZD, CAD, GBP ...), not AUD only
  if (o.unit === 'percent') return `${Math.round(n * 10) / 10}%`
  return String(n)
}
// s1845 (COORD-20261208-464, D-FB-CAREER): career outcomes are the university's own graduate results, labelled "University-wide" with the cohort
// they cover, the survey and the years. The cohort codes are the survey's (portal.course_detail_v1).
const COHORT_WORDS = { ALL: 'all graduates', UG: 'all undergraduate graduates', PGC: 'all postgraduate coursework graduates', PGR: 'all postgraduate research graduates' }
export function careerNote(rows, provider) {
  const o = (Array.isArray(rows) ? rows : [])[0]
  if (!o) return ''
  const src = [o.survey, o.years].filter(Boolean).join(', ')
  return `University-wide (${COHORT_WORDS[o.cohort] || 'all graduates'})${src ? ` · ${src}` : ''}. These results describe ${provider || 'the university'}, not this course.`
}
export const intakeText = i => shortMonths([i.label || dateText(i.start_date, 'day'), i.year && !String(i.label || '').includes(String(i.year)) ? i.year : ''].filter(Boolean).join(' ')) || NOT_RECORDED  // s1798: one month format

// s1472 (FB-8A.04; S1-Portal-UX-Search design §16, units U-8A04 and U-8A04b): intakes in date order. A dated intake sorts by its start date.
// One with a month and a year (from the record or its label) sorts at the start of that month. A month-only label ("July") sorts at its next
// occurrence counted from today in the person's display time zone: this year if the month is not yet past, otherwise next year, and it is shown
// as "Jul 2027". No day is ever inferred. A label with no month ("Semester 1") keeps the server's order after the dated ones.
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
const monthOf = label => { const m = /\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b/i.exec(String(label || '')); return m ? MONTHS.indexOf(m[1].toLowerCase()) + 1 : null }
const yearOf = (i) => { const y = Number(i.year) || Number((/\b(20\d{2})\b/.exec(String(i.label || '')) || [])[1]); return Number.isFinite(y) && y > 0 ? y : null }
export function intakeOrderKey(i, today = zoneDay(new Date())) {
  if (i && /^\d{4}-\d{2}-\d{2}/.test(String(i.start_date || ''))) return { key: String(i.start_date).slice(0, 10), inferredYear: false }
  const month = monthOf(i?.label)
  if (!month) return { key: null, inferredYear: false }
  let year = yearOf(i || {}), inferredYear = false
  if (!year) {
    const [ty, tm] = String(today || '').split('-').map(Number)
    if (!ty || !tm) return { key: null, inferredYear: false }
    year = month >= tm ? ty : ty + 1
    inferredYear = true
  }
  return { key: `${year}-${String(month).padStart(2, '0')}-00`, inferredYear, year, month }  // "-00": before any dated day of the same month
}
// s1798 (Portal feedback Wave 3 item 4, FB-8B.PF-01): with the month (and year) the search understood (intake_month {month, year}), each intake
// says whether it is the one searched for: the same month, and the same year when a year was asked (a month-only label by its next occurrence)
export const intakeHit = (key, want) => Boolean(want && want.month && key && Number(key.slice(5, 7)) === Number(want.month) && (!want.year || Number(key.slice(0, 4)) === Number(want.year)))
export function orderIntakes(intakes, today = zoneDay(new Date()), want = null) {
  const rows = (Array.isArray(intakes) ? intakes : []).map((i, n) => ({ i, n, k: intakeOrderKey(i, today) }))
  rows.sort((a, b) => (a.k.key === null) - (b.k.key === null) || (a.k.key && b.k.key && a.k.key.localeCompare(b.k.key)) || a.n - b.n)
  return rows.map(({ i, k }) => ({ ...i, shown: k.inferredYear ? `${MON[k.month - 1]} ${k.year}` : intakeText(i), hit: intakeHit(k.key, want) }))
}
// s1802 (COORD-20261208-424, FB-8A.04): the one next intake a list, the comparison or a proposal shows. A published start date shows its
// label (or the date); a month-only intake shows its month with the year of its next occurrence ("Mar 2027"), as the course rows do. No day is
// ever inferred from a month (Intake Rule B), so a day is printed only from a published start date.
export function nextIntakeShown(i, today = zoneDay(new Date())) {
  if (!i) return null
  const k = intakeOrderKey(i, today)
  return k.inferredYear ? `${MON[k.month - 1]} ${k.year}` : (shortMonths(i.label) || dateText(i.start_date, 'day') || null)
}
export const deliveryText = m => DELIVERY[m] || NOT_RECORDED
export { durationText }

// s1220: the provider's country-by-country entry matrix (portal_course_detail_v1 entry_matrix, s1216). Each row is shown as recorded;
// a row that names no country applies to every country.
const valueText = (v, scale) => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? '' : `${Number(v)}${/percent/i.test(scale || '') ? '%' : ''}`)
const scaleText = scale => (scale && !/^(none|percent(age)?)$/i.test(scale) ? sentence(scale).replace(/\b(gpa|atar|ib|cgpa|wam)\b/gi, w => w.toUpperCase()) : '')
function itemText(x) {
  if (x === null || x === undefined) return ''
  if (typeof x !== 'object') return String(x).trim()
  const name = x.subject || x.name || x.label || x.qualification || ''
  const grade = x.min_grade || x.grade || (x.min_value !== undefined && x.min_value !== null ? String(x.min_value) : '')
  return [name, grade].filter(Boolean).join(' ') || Object.values(x).filter(v => v !== null && typeof v !== 'object').join(' ')
}
export function conditionsText(c) {
  if (!c || typeof c !== 'object') return ''
  const parts = []
  if (Number.isFinite(Number(c.best_n)) && c.best_n !== null) parts.push(`Best ${Number(c.best_n)} subjects`)
  const subs = Array.isArray(c.subject_minimums) ? c.subject_minimums.map(itemText).filter(Boolean) : []
  if (subs.length) parts.push(`Subject minimums: ${subs.join('; ')}`)
  const alts = Array.isArray(c.alternatives) ? c.alternatives.map(itemText).filter(Boolean) : []
  if (alts.length) parts.push(`Alternatives: ${alts.join('; ')}`)
  return parts.join(' · ')
}
export function matrixLine(r) {
  const value = valueText(r.min_value, r.grade_scale)
  return {
    country: r.country_name || r.country_code || 'Every country',
    countryCode: r.country_code || '',
    qualification: r.qualification || '',
    grade: r.min_grade || value,
    scale: scaleText(r.grade_scale),
    band: r.benchmark_band ? sentence(r.benchmark_band) : '',
    level: [r.course_label, r.level_label].filter(Boolean).join(' · '),
    forCourse: r.for_this_course === true,
    scope: r.scope || (r.for_this_course === true ? 'course' : ''),
    conditions: conditionsText(r.conditions),
    asAt: r.as_at || '',
    url: r.source_url || '',
  }
}
// The rows for the student's country, with the rows that name no country; every row when no country is chosen.
export const matrixForMarket = (rows, market) => (rows || []).filter(r => !market || !r.country_code || r.country_code === market)

// s1222: matrix rows grouped as the counsellor reads them: this course, this study level, every course at the provider.
export const SCOPES = [['course', 'This course'], ['study_level', 'This study level'], ['provider', 'Every course at the provider']]
export function groupByScope(lines) {
  const out = SCOPES.map(([key, label]) => ({ key, label, rows: lines.filter(l => (l.scope || 'provider') === key) }))
  const known = new Set(SCOPES.map(s => s[0]))
  const other = lines.filter(l => l.scope && !known.has(l.scope))
  if (other.length) out[2].rows.push(...other)
  return out.filter(g => g.rows.length)
}
// v7.2 PR-D D1 (Portal feedback decision 9 Dec 2026: "a semester-only fee is shown as printed ('per semester'), never converted"; PR-A A5):
// the period a fee is printed for. The words the university printed (printed_period_phrase) come first, then the printed period
// (printed_period), then a basis that names a period (a row stored before A5). A yearly basis, or none, reads "per year". No amount is ever
// multiplied or divided: a fee printed per semester is shown per semester.
const YEARLY = /^(annual|indicative_annual|current indicative annual international tuition|per_year|year|yearly|per annum)$/i
const WHOLE = /total|whole|^(per_)?course$/i
// s1967 Engine-FirstYearFeeBasis (D-CQU-2): a first-year fee is shown for the first year, never per year, and never multiplied into a total
export const FIRST_YEAR = /^first[_ ]year$/i
// s1967 (COORD-S1 12:21): the amount a saved course or a proposal shows. A yearly fee gives its per_year amount; a first-year fee (per_year
// empty) gives its amount, marked firstYear, so it is labelled "first year" and never multiplied into a course total.
export const feeAmountShown = f => {
  if (!f) return null
  if (Number(f.per_year) > 0) return { amount: Number(f.per_year), firstYear: false }
  if (FIRST_YEAR.test(String(f.basis || '')) && Number(f.amount) > 0) return { amount: Number(f.amount), firstYear: true }
  return null
}
const periodWords = v => words(v).toLowerCase().replace(/^per\s+/, '')
export function feePeriodText(f) {
  if (!f) return ''
  const phrase = String(f.printed_period_phrase || '').trim()
  if (phrase) return phrase
  const p = String(f.printed_period || '').trim() || String(f.basis || '').trim()
  if (FIRST_YEAR.test(p)) return 'for the first year'
  if (!p || YEARLY.test(p)) return 'per year'
  if (WHOLE.test(p)) return 'for the whole course'
  return `per ${periodWords(p)}`
}
// A fee printed for a period other than a year or the whole course (a semester, a session, a credit point ...), or with the printed words held
export const feeIsPerPeriod = f => Boolean(f) && (Boolean(String(f.printed_period_phrase || '').trim()) || !['per year', 'for the whole course'].includes(feePeriodText(f)))
// The amount as printed: the printed amount when the fee row holds one (A5), otherwise the amount held.
const printedOrHeld = f => (f && Number(f.printed_amount) > 0 ? Number(f.printed_amount) : null)
// v7.2 PR-D D3 (Portal feedback decision 8 Dec 2026: the fee year is the year the university prints next to the amount): the year a fee is
// for, or, when the platform holds no year for it, a plain "year not stated".
export const FEE_YEAR_NOT_STATED = 'year not stated'
export const feeYearText = f => (f && Number.isInteger(Number(f.year)) && Number(f.year) > 0 ? String(Number(f.year)) : FEE_YEAR_NOT_STATED)
// s1222: the one annual tuition fee (portal.primary_fee_v1): the amount, and "per year" with its year and source.
// PR-D D1: a fee printed for another period shows its printed amount and that period; PR-D D3: a fee with no year says so.
export const primaryFeeAmount = f => { const p = printedOrHeld(f); if (p) return money(p, f.currency); return f && (Number(f.per_year) || Number(f.amount)) ? money(Number(f.per_year) || Number(f.amount), f.currency) : null }
export const primaryFeeNote = f => (f ? [feePeriodText(f), f.year ? `${f.year} fee` : FEE_YEAR_NOT_STATED, 'provider'].filter(Boolean).join(' · ') : '')
// PR-D D3: the search card's fee line: "A$34,272 · 2027", then the period and source ("per year · provider").
export const cardFeeYear = f => (f ? `· ${feeYearText(f)}` : '')
export const cardFeeNote = f => (f ? [feePeriodText(f), 'provider'].join(' · ') : '')

// v7.2 PR-D D6 (PR-A A10; Rule 0 item 8): the outcome recorded for a course field that has no value (portal.course_detail_v1 field_outcomes,
// settled outcomes only). Each is said in plain words, with the year it is about and the source document. An outcome the Portal has no words
// for shows the label the platform holds for it. The field names are the platform's own (pipeline.course_field_absence.field).
const OUTCOME_WORDS = {
  not_published_for_year: o => `${o.year ? `${o.year} fee` : 'Fee for the year'} not yet published`,
  not_offered: () => 'Not offered (under review)',
  not_for_international: () => 'Not for international students',
  online_only_own_page: () => 'Not for international students (under review)',  // PR-A A10: online only on its own page, waiting in Layer 4
  not_on_this_page: () => "Not stated on the university's page",
  explicitly_not_stated: () => "Not stated on the university's page",
}
export const FIELD_GROUPS = { course: ['official_url', 'international'], fees: ['fee', 'fees', 'tuition', 'tuition_fee'], intakes: ['intakes', 'intake', 'deadline'], english: ['english'], entry: ['entry_requirements', 'entry'], overview: ['description', 'duration', 'delivery', 'level', 'field_of_study'], campus: ['campus'] }
export function outcomeText(o) {
  if (!o) return ''
  const w = OUTCOME_WORDS[o.outcome]
  return w ? w(o) : (o.label || sentence(o.outcome))
}
export const outcomeLine = o => ({ field: sentence(o.field), text: outcomeText(o), url: o.source_url || '', recorded: o.recorded_at || '', code: o.outcome || '' })
// The outcomes of one group of fields ("fees", "intakes", ...), or of the fields no group names when group is "other".
export function outcomesFor(rows, group) {
  const list = Array.isArray(rows) ? rows : []
  if (group === 'other') { const named = new Set(Object.values(FIELD_GROUPS).flat()); return list.filter(o => !named.has(String(o.field))).map(outcomeLine) }
  const keys = new Set(FIELD_GROUPS[group] || [])
  return list.filter(o => keys.has(String(o.field))).map(outcomeLine)
}
// s1222: a concise card shows only what is held; these return '' rather than "Not recorded".
export const lengthOrBlank = (v, u) => { const t = durationText(v, u); return t === NOT_RECORDED ? '' : t }

