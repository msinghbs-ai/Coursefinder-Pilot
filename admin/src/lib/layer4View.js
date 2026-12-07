import { num } from './format.js'

// Display rules of Control plane › Layer 4 inbox (s1780, U-4). The read (public.admin_layer4_causes_v1) groups every waiting item by cause and
// says whether a cause can be decided in one batch; these rules only turn its values into words. The batch decision itself is checked again
// by public.layer4_batch_decide_v1.

export const actionLabels = {
  approve: 'Approve',
  reject: 'Reject',
  request_more_evidence: 'Ask for more evidence',
  return_layer2: 'Return to Layer 2',
}

export const notBatchReasons = {
  role: 'Batch decisions need the Pipeline Operator role.',
  one_at_a_time: 'University descriptions are decided one at a time.',
  aer_review_path_only: 'Entry requirement items are decided one at a time in the entry requirement review (decision A2).',
  too_few: 'A batch needs at least 2 items that nobody else is reviewing.',
}

export const alertLabels = { late: ['Late', 'bad'], due_soon: ['Due soon', 'warn'], none: ['On time', 'good'] }

export function words(value) {
  const label = String(value ?? '').replace(/[_-]+/g, ' ').trim()
  return label ? label[0].toUpperCase() + label.slice(1) : '—'
}

const longest = 160 // fixed: display length of one value on a card; the full value stays in the item

// A proposed or current value in one line: a fee as its amount, currency, basis and year; a page as its address; anything else as short text.
export function valueText(value) {
  if (value === null || value === undefined) return '—'
  if (typeof value !== 'object') return String(value)
  if (value.amount !== undefined && value.amount !== null) {
    return [[value.currency_code, num(value.amount)].filter(Boolean).join(' '), value.basis && words(value.basis), value.fee_year]
      .filter(Boolean).join(' · ')
  }
  if (typeof value.url === 'string') return value.url
  if (value.value !== undefined && value.value !== null && typeof value.value !== 'object') return String(value.value)
  if (typeof value.rows === 'number') return `${num(value.rows)} ${value.rows === 1 ? 'row' : 'rows'}`
  if (Array.isArray(value.fields)) return value.fields.length ? `Fields: ${value.fields.map(words).join(', ')}` : '—'
  const text = JSON.stringify(value)
  if (text === '{}' || text === '[]') return '—'
  return text.length > longest ? `${text.slice(0, longest - 1)}…` : text
}

// The confirmation layer4_batch_decide_v1 asks for: the action in capitals and the number of items, for example "APPROVE 12".
export function confirmationFor(action, size) {
  return action ? `${action.toUpperCase()} ${size}` : ''
}

export function causeMatches(cause, query) {
  if (!query) return true
  const text = [cause.field_code, words(cause.field_code), cause.entity_type, cause.reason,
    ...(cause.samples ?? []).flatMap(sample => [sample.title, sample.provider, sample.code])]
    .filter(Boolean).join(' ').toLocaleLowerCase('en-AU')
  return text.includes(query)
}
