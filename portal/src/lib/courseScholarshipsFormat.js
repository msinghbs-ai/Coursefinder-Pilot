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
