// s1527 (S1 consolidated prompt Step 1.3; Platform Admin 2 Dec 2026: "relevance + country fit"): the round match % on a course.
// Relevance comes from the search: a course that meets every filter starts high, a near match loses for each filter it misses, and a
// topic (meaning) score moves it within that band. With a student country, the country's entry outcome from the database
// (public.portal_match_signals_v1 → security.entry_resolve_v1) adds a little for a published rule and takes a little for "contact the
// provider". It ranks options for a counsellor; it is never an eligibility assessment, and the tooltip says so.
const FIT = { minimum_published: 4, course_override: 4, contact_provider: -6 }  // fixed: the pill's own scale, not an operational value

export function relevance(c, near) {
  const unmet = Array.isArray(c?.unmet) ? c.unmet.length : 0
  let base = near ? Math.max(40, 78 - unmet * 12) : 90  // fixed: the pill's own scale
  const t = Number(c?.topic_score)
  if (Number.isFinite(t) && t > 0) base += Math.round(((t <= 1 ? t : t / 100) - 0.5) * 16)
  return base
}

export function matchPercent(c, near, fitOutcome) {
  const v = relevance(c, near) + (fitOutcome ? (FIT[fitOutcome] || 0) : 0)
  return Math.max(1, Math.min(99, Math.round(v)))
}

export function matchTitle(pct, fitOutcome, countryName) {
  const fit = fitOutcome === 'contact_provider' ? `${countryName}: confirm the entry rule with the provider`
    : fitOutcome ? `${countryName}: the provider publishes an entry rule` : ''
  return `Match ${pct}%: how well the course fits the search${fit ? `; ${fit}` : ''}. A guide for ranking, not an eligibility assessment.`
}

