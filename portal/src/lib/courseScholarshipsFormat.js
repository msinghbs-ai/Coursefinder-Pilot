// s1845 (COORD-20261208-464, D-FB-SCHOL): pure helpers for "Scholarships at this university" (no browser, network or database code), so a spec can run them.
export const SCHOLARSHIP_STATUS = {
  open_now: ['green', 'Open now'], opens_later: ['amber', 'Opens later'], closed: ['red', 'Closed'], dates_not_published: ['grey', 'Dates not published'],
}
export const scholarshipStatus = code => SCHOLARSHIP_STATUS[code] || ['grey', String(code || '').replace(/_/g, ' ')]

// "3 of 11 scholarships at Victoria University fit this course's level and intake."
export function scholarshipsNote(r) {
  if (!r) return ''
  const fit = Number(r.total) || 0, all = Number(r.provider_total) || 0, shown = Number(r.shown) || 0
  const at = r.provider_name ? ` at ${r.provider_name}` : ''
  if (all === 0) return `No published scholarships${at} are held yet.`
  const lead = `${fit} of ${all} published scholarship${all === 1 ? '' : 's'}${at} fit${fit === 1 ? 's' : ''} this course's level and intake`
  return shown < fit ? `${lead}; the first ${shown} are listed.` : `${lead}.`
}

// v7.2 PR-D D2 (Portal feedback decision 9 Dec 2026: "scholarships labelled 2026 are shown with their year when no 2027 edition is published"):
// the reads send the scholarship's year (its study start, the year in its intake label, or its academic year) and earlier_year, true when that
// year is before the reporting year (the server works it out from the pipeline setting; no year is written here). A scholarship of an earlier
// year carries its year, so it never looks current. A read that sends no year (before the migration) shows nothing extra.
export function scholarshipYear(s) {
  const y = Number(s?.year)
  if (!Number.isInteger(y) || y <= 0) return null
  return s.earlier_year === true
    ? { tone: 'amber', text: `${y} scholarship`, title: `This is the university's ${y} scholarship. A later edition is not published yet, so check the university's page before you rely on it.`, earlier: true }
    : { tone: 'blue', text: `${y} scholarship`, title: `The university's ${y} scholarship.`, earlier: false }
}

// Portal-StudentCountryScholarships (Platform Admin, 27 Dec 2026 10:17): the list for the student's country of education. The server says how each
// scholarship's country rule fits (country_fit): named (the country is listed), open (no country limit is stored, which is not proof that there is none),
// check (a limit is stored that cannot be settled, such as a region whose countries are not held) or other (limited to other countries).
// Named first, then open, then check. Those for other countries are counted and can be opened; none is dropped. A fit this screen does not know is a check.
const FIT_ORDER = { named: 0, open: 1, check: 2 }
const fitOf = x => (Object.hasOwn(FIT_ORDER, x?.country_fit) || x?.country_fit === 'other' ? x.country_fit : 'check')
export function scholarshipsForCountry(r) {
  const items = (Array.isArray(r?.items) ? r.items : []).map(x => ({ ...x, fit: fitOf(x) }))
  const other = items.filter(x => x.fit === 'other')
  const list = items.filter(x => x.fit !== 'other').sort((a, b) => FIT_ORDER[a.fit] - FIT_ORDER[b.fit])  // a stable sort: the server's order stays within a group
  return { list, other, otherTotal: Math.max(Number(r?.country_counts?.other) || 0, other.length) }
}

// "Minimum score: ATAR 65 · GPA 5"; a score with no measure is shown alone. Never says that there is none: only that none is recorded.
export function minimumScore(x) {
  const rows = (Array.isArray(x?.minimums) ? x.minimums : []).filter(m => m && m.score !== null && m.score !== undefined && m.score !== '' && Number.isFinite(Number(m.score)))
  if (!rows.length) return { text: 'Minimum score not recorded', words: [] }
  const one = m => [String(m.measure || '').trim(), Number(m.score)].filter(v => v !== '').join(' ')
  return { text: `Minimum score: ${[...new Set(rows.map(one))].join(' · ')}`, words: [...new Set(rows.map(m => String(m.text || '').trim()).filter(Boolean))] }
}

// The pill and the line that explain a scholarship's country rule for the chosen country
export function countryRule(x, countryName) {
  const who = countryName || 'the chosen country'
  const all = [...(x?.regions || []), ...(x?.countries || [])].map(c => c?.name || c?.code).filter(Boolean)
  const names = all.length > 12 ? `${all.slice(0, 12).join(', ')} and ${all.length - 12} more` : all.join(', ')  // fixed: a readable line, the page has the rest
  if (x?.fit === 'named') return { tone: 'green', word: `${who} is listed`, line: '' }
  if (x?.fit === 'open') return { tone: 'grey', word: 'No country limit recorded', line: '' }
  if (x?.fit === 'other') return { tone: 'red', word: 'Other countries only', line: names ? `For students from: ${names}.` : '' }
  return { tone: 'amber', word: 'Check the country rule', line: names ? `The university lists: ${names}. Check whether that includes ${who}.` : `Check on the university's page whether it is open to students from ${who}.` }
}

export const PASSPORT_NOTE = 'Scholarship country rules usually follow the student’s passport. The country chosen here is the student’s country of education, so check the passport too.'
