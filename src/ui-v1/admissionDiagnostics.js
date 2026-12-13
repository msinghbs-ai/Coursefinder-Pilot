// CF-247 s1947 Engine-AdmissionObservability: pure helpers of the Admission diagnostics panel (tested in s1947).
export const CLASS = { admitted: 'Admitted', unchanged: 'Already held', policy_hold: 'Policy hold', evidence: 'Evidence or configuration',
  identity: 'Course identity', no_offer: 'No row offered', unfinished: 'Unfinished', failure: 'Failure', unclassified: 'Unclassified' }

// An age in seconds as plain words; a missing age is unknown, never zero.
export const age = s => s == null ? 'unknown' : s < 3600 ? `${Math.round(s / 60)} min` : s < 172800 ? `${Math.round(s / 3600)} h` : `${Math.round(s / 86400)} days`

// Spreadsheet-safe CSV of redacted rows: every key of every row, objects as JSON, quotes doubled, a leading formula character neutralised.
const cell = v => {
  let s = v == null ? '' : typeof v === 'object' ? JSON.stringify(v) : String(v)
  if (/^[=+\-@]/.test(s)) s = "'" + s
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s
}
export const toCsv = rows => {
  const keys = [...new Set(rows.flatMap(r => Object.keys(r)))]
  return [keys.join(','), ...rows.map(r => keys.map(k => cell(r[k])).join(','))].join('\r\n')
}

// How the queued course compares with the course(s) the writer decided the page row for.
export const identity = scope => {
  const resolved = scope?.resolved_codes || []
  if (scope?.unresolved) return 'unresolved'
  if (!resolved.length) return 'no decision'
  return resolved.includes(scope.queued_code) ? (resolved.length > 1 ? 'shared' : 'same') : 'differs'
}
