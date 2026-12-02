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

// s1534 (S1-Build consolidated prompt 2 Dec 2026 14:00 §2.3): the pill is labelled "Search relevance" and shows the search's own relevance only;
// the student country's entry evidence is a separate badge (entryEvidence), so a published rule never reads as a higher match.
export function searchRelevance(c, near) {
  return Math.max(1, Math.min(99, Math.round(relevance(c, near))))
}
export function relevanceTitle(pct) {
  return `Search relevance ${pct}%: how well the course fits the search words and filters. A guide for ranking, not an eligibility assessment.`
}
export function entryEvidence(fitOutcome, countryName) {
  if (!fitOutcome || !countryName) return null
  if (fitOutcome === 'contact_provider') return { tone: 'check', text: `Entry: check with provider · ${countryName}`, title: `No published entry rule for students from ${countryName}: confirm with the provider.` }
  return { tone: 'ok', text: `Entry rule published · ${countryName}`, title: `The provider publishes an academic entry rule that applies to students from ${countryName}. Open Course details for the rule and its source.` }
}

export function matchTitle(pct, fitOutcome, countryName) {
  const fit = fitOutcome === 'contact_provider' ? `${countryName}: confirm the entry rule with the provider`
    : fitOutcome ? `${countryName}: the provider publishes an entry rule` : ''
  return `Match ${pct}%: how well the course fits the search${fit ? `; ${fit}` : ''}. A guide for ranking, not an eligibility assessment.`
}

