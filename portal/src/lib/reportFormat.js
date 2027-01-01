import { feeAmount, feeLabel, primaryFeeAmount, englishLine, entryLine, matrixLine, intakeText, deliveryText, durationText } from './courseDetailFormat.js'

// Portal-ReportMissingValue (Platform Admin, 1 Jan 2027 09:26; COORD-S1 release 670): the pure part of reporting a missing or wrong value, so a spec can
// run it. The fields a person can choose are the database's report categories; nothing here lists them. What the course page shows for the ones
// it knows is sent with the report, so the data team sees what the counsellor saw; a category it does not know is sent without a value.
const SHOWN = {
  tuition_fee: b => [primaryFeeAmount(b.primary_fee || null), ...(b.fees || []).map(f => `${feeLabel(f, b.regulator)}${f.year ? ` ${f.year}` : ''}: ${feeAmount(f)}`)],
  english: b => (b.english_requirements || []).map(englishLine).map(e => [e.test, e.overall, e.parts].filter(Boolean).join(' ')),
  academic_entry: b => [...(b.entry_requirements || []).map(entryLine).map(e => [e.main, e.grade].filter(Boolean).join(' ')),
    ...(b.entry_matrix || []).map(matrixLine).map(m => [m.country, m.qualification, m.grade].filter(Boolean).join(' '))],
  intake: b => (b.intakes || []).map(i => [intakeText(i), i.start_date].filter(Boolean).join(', starts ')),
  campus: b => (b.campuses || []).map(k => [k.name, k.city].filter(Boolean).join(', ')),
  duration: b => (Number(b.duration_value) > 0 ? [durationText(b.duration_value, b.duration_unit), b.delivery_mode && deliveryText(b.delivery_mode)] : []),
  course_link: b => [b.official_url],
  description: b => [b.description],
}
export const SHOWN_MAX = 500  // fixed: characters of the shown value sent with a report (the whole page is not copied)
export function shownValue(category, body) {
  if (!body || !Object.hasOwn(SHOWN, category)) return ''
  const text = SHOWN[category](body).filter(Boolean).join('; ')
  return text.length > SHOWN_MAX ? `${text.slice(0, SHOWN_MAX - 1)}…` : text
}

// A report is about a course, never about a student. An email address or a phone number in the note stops it before it is sent.
const EMAIL = /[^\s@]+@[^\s@]+\.[a-z]{2,}/i
const PHONE = /(?:\+|\b0)\d(?:[\s().-]?\d){7,}/
export const personalDetail = note => (EMAIL.test(note) ? 'an email address' : PHONE.test(note) ? 'a phone number' : '')

export const PROBLEMS = [{ key: 'missing', label: 'The value is missing' }, { key: 'wrong', label: 'The value is wrong' }]
// The arguments of public.counsellor_feedback_submit_v1. The student country chosen in the Portal is never part of a report.
export function reportArgs({ courseId, category, problem, note, shown, key }) {
  const words = PROBLEMS.find(p => p.key === problem)?.label
  return { course_id: courseId, issue_categories: [category], notes: `${words}. ${String(note || '').trim()}`, displayed_value: shown || undefined,
    displayed_snapshot: { screen: 'portal_course_details', problem }, origin: 'portal', idempotency_key: key }
}

// What became of a report, in plain words. A stage the Portal does not know is shown as the data team having it.
const STAGE = {
  received: ['Received', 'grey'], investigating: ['Being checked', 'amber'], awaiting_input: ['Question for you', 'amber'],
  awaiting_verification: ['Corrected, being verified', 'amber'], fixed: ['Fixed', 'teal'], not_changed: ['Closed, not changed', 'grey'],
}
export const reportState = r => {
  const [label, tone] = STAGE[r?.status && r.status !== 'open' ? r.status : r?.stage] || ['With the data team', 'grey']
  return { label, tone }
}
export const reportFields = (r, categories) => (r?.issue_categories || []).map(k => (categories || []).find(c => c.key === k)?.label || String(k).replace(/_/g, ' ')).join(', ')
