// CF-247 s1791: counsellor caution notes from public.portal_course_notes_v1 (currency validator, S1-Build; plan
// claude/s1-currency-validator-plan-2026-12-07.md section 3). Pure: no browser or network code, so a spec can run it directly.
// The wording is the plan's section 3 table, word for word. The years come from the note itself ({year}: the year the old
// fact is for; {reporting}: the year the validator checks against), so no year is written here (rolling years, s930).
// These are not the proposal's private counsellor notes: they are short public cautions about a course fact.
export const NOTE_WORDING = Object.freeze({
  LINK_MISSING: { slot: 'link', text: "We don't have the official course page yet. Check the university website." },
  LINK_OLD_YEAR: { slot: 'link', text: 'The course link opens the {year} page. Check the {reporting} page on the university website.' },
  LINK_NOT_INTERNATIONAL: { slot: 'link', text: 'The course page may open for local students. Choose "International" on the page.' },
  LINK_BROKEN: { slot: 'link', text: 'The course page has moved. Search the university website.' },
  FEE_PREVIOUS_YEAR: { slot: 'fee', text: "This fee is for {year}. The {reporting} fee isn't confirmed yet." },
  FEE_MISSING: { slot: 'fee', text: "The international fee isn't available yet." },
  INTAKE_PREVIOUS_YEAR: { slot: 'intake', text: "These start dates are for {year}. {reporting} dates aren't confirmed yet." },
  INTAKE_MISSING: { slot: 'intake', text: "Start dates aren't confirmed yet." },
})

export const SLOTS = ['fee', 'intake', 'link']
const YEAR = /^(19|20)[0-9]{2}$/
const yearOf = v => { const s = String(v ?? '').trim(); return YEAR.test(s) ? s : '' }
const clean = s => String(s || '').replace(/\s+/g, ' ').trim()

// One note row as the read returns it, in any of the shapes the read may take: { course_id, code, year, reporting_year, message }.
// A known code is written in the section 3 wording with its years. When a year the wording needs is not given, the read's own
// message is used as it is. An unknown code (for example the provider note ENGINE_NOT_UPDATING) is not shown to counsellors.
export function noteLine(row) {
  const code = String(row?.code || '').toUpperCase()
  const w = NOTE_WORDING[code]
  if (!w) return null
  const year = yearOf(row.year ?? row.fact_year ?? row.params?.year)
  const reporting = yearOf(row.reporting_year ?? row.target_year ?? row.params?.reporting_year)
  const needs = { year: w.text.includes('{year}'), reporting: w.text.includes('{reporting}') }
  let text = ''
  if ((!needs.year || year) && (!needs.reporting || reporting)) text = w.text.replace('{year}', year).replace('{reporting}', reporting)
  else text = clean(row.message || row.text)
  return text ? { code, slot: w.slot, text } : null
}

const rowsOf = reply => Array.isArray(reply) ? reply : Array.isArray(reply?.notes) ? reply.notes : Array.isArray(reply?.rows) ? reply.rows : []

// The read's reply grouped by course: { [course_id]: { fee: [lines], intake: [lines], link: [lines] } }. One line per code per course.
export function groupNotes(reply) {
  const out = {}
  for (const r of rowsOf(reply)) {
    const id = r?.course_id
    const line = id ? noteLine(r) : null
    if (!line) continue
    const g = out[id] || (out[id] = { fee: [], intake: [], link: [] })
    if (!g[line.slot].some(x => x.code === line.code)) g[line.slot].push(line)
  }
  return out
}

export const EMPTY_NOTES = Object.freeze({ fee: [], intake: [], link: [] })
export const hasNotes = n => Boolean(n && SLOTS.some(s => n[s]?.length))
