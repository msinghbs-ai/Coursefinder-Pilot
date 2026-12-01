import React from 'react'

// s1527 (S1 consolidated prompt Step 1.4): one wording for the shortlist and the comparison, and a dock along the bottom while any
// shortlisted course is ticked to compare. The ticks are the same ones Saved courses uses (lib/compare.js), so they carry across screens.
export function CompareDock({ shortlisted, items, picked, onRemove }) {
  const chosen = picked.map(id => items.find(c => c.course_id === id)).filter(Boolean)
  if (chosen.length === 0) return null
  return (
    <div className="compare-dock" role="region" aria-label="Shortlisted and comparison">
      <span className="cd-count"><strong>Shortlisted {shortlisted}</strong> · <strong>Comparison {chosen.length}</strong></span>
      <span className="cd-chips">{chosen.map(c => (
        <span key={c.course_id} className="cd-chip">{c.title}<small>{c.provider_name}</small>
          <button type="button" aria-label={`Take ${c.title} out of the comparison`} onClick={() => onRemove(c.course_id)}>×</button></span>
      ))}</span>
      <a className="btn primary" href="#/saved">{chosen.length >= 2 ? `Compare ${chosen.length} →` : 'Tick one more to compare →'}</a>
    </div>
  )
}
