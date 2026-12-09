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
