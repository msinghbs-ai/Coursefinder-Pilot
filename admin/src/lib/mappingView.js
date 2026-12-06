import { num, pct } from './format.js'

// Pure display rules for screen 2 (Universities and mappings), kept apart from the JSX so a spec can run them.
export function writerTone(writer) {
  if (!writer || writer === 'none') return 'muted'
  if (writer === 'legacy_adapter') return 'warn'
  return 'good'
}
export const writerLabel = w => (!w || w === 'none' ? 'None' : w === 'legacy_adapter' ? 'Legacy adapter' : w.replace(/^mapping:v/, 'Mapping v'))

// The qualification record is free-form today (pilot comparisons, fee checks, trials). Show the facts a person decides on; the full record folds.
export function qualificationFacts(q) {
  if (!q || typeof q !== 'object') return []
  const facts = []
  const ap = q.against_pilot
  if (ap && typeof ap === 'object') {
    facts.push({ label: 'Against the pilot read', value: ap.passed === true ? 'Passed' : ap.passed === false ? 'Failed' : '—', tone: ap.passed ? 'good' : ap.passed === false ? 'bad' : 'neutral' })
    if (ap.fee_pilot_read) facts.push({ label: 'Fees agree', value: `${num(ap.fee_agree)} of ${num(ap.fee_pilot_read)} (${pct(ap.fee_agree / ap.fee_pilot_read)})` })
    if (ap.fee_disagree !== undefined) facts.push({ label: 'Fees disagree', value: num(ap.fee_disagree), tone: Number(ap.fee_disagree) > 0 ? 'bad' : 'good' })
    if (ap.intake_pages) facts.push({ label: 'Intakes agree', value: `${num(ap.intake_agree)} of ${num(ap.intake_pages)} pages` })
    if (ap.pages) facts.push({ label: 'Pages', value: num(ap.pages) })
    if (ap.job) facts.push({ label: 'Qualification job', value: String(ap.job).slice(0, 8), mono: true })
  }
  if (q.check && typeof q.check === 'object') facts.push({ label: 'Mapping check', value: q.check.ok ? 'OK' : `${(q.check.errors || []).length} errors`, tone: q.check.ok ? 'good' : 'bad' })
  if (q.reader) facts.push({ label: 'Reader', value: String(q.reader), mono: true })
  if (q.evidence) facts.push({ label: 'Evidence', value: String(q.evidence) })
  if (q.pending) facts.push({ label: 'Pending', value: String(q.pending), tone: 'warn' })
  return facts
}

export function reasonOk(text) { return String(text || '').trim().length >= 5 } // fixed: a reason must say something; the server checks it is not blank
