import React from 'react'

// CF-247 s1791: a short caution line under a course fact (the fee, the start dates or the course link). The words come from
// lib/courseNotesFormat.js; nothing here changes them.
export function Caution({ lines, className = '' }) {
  if (!lines || lines.length === 0) return null
  return <>{lines.map(l => <p key={l.code} className={`caution ${className}`.trim()} role="note" data-note={l.code}><span aria-hidden="true">⚠ </span>{l.text}</p>)}</>
}
