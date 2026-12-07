import { num } from './format.js'

// Display rules of Control plane › Maintenance & freshness (s1793). The read (public.admin_currency_summary_v1, contract C16, built by
// S1-Build with the currency validator) counts the open currency notes per university and code, and lists a university's courses with
// their notes and evidence. These rules only turn its values into words; every count, threshold and page size comes from the read.

// The note codes of the currency validator (plan section 3), grouped the way the screen shows them. The read may send its own labels
// in `codes`; these are the fallback words.
export const CODE_GROUPS = [
  { key: 'link', label: 'Course link', codes: ['LINK_MISSING', 'LINK_OLD_YEAR', 'LINK_NOT_INTERNATIONAL', 'LINK_BROKEN'] },
  { key: 'fee', label: 'International fee', codes: ['FEE_PREVIOUS_YEAR', 'FEE_MISSING'] },
  { key: 'intake', label: 'Intakes', codes: ['INTAKE_PREVIOUS_YEAR', 'INTAKE_MISSING'] },
]
export const CODES = CODE_GROUPS.flatMap(group => group.codes)

export const codeLabels = {
  LINK_MISSING: 'Link missing',
  LINK_OLD_YEAR: 'Old-year link',
  LINK_NOT_INTERNATIONAL: 'Not international view',
  LINK_BROKEN: 'Link broken',
  FEE_PREVIOUS_YEAR: 'Fee previous year',
  FEE_MISSING: 'Fee missing',
  INTAKE_PREVIOUS_YEAR: 'Intake previous year',
  INTAKE_MISSING: 'Intake missing',
  ENGINE_NOT_UPDATING: 'Engine not updating',
}

// The engine step a note sends its course to (plan section 3: a note is a to-do, not just a label).
export const stepLabels = {
  relink: 'Relink the course page',
  capture_international: 'Capture the international view',
  capture_view: 'Capture the international view',
  run: 'University workflow run',
  adapter: 'Waiting for an adapter',
  capture: 'Capture the page',
  read_fees: 'Read fees',
  read_intakes: 'Read intakes',
  page_moved: 'Find the moved page',
}

export const stepStateLabels = { queued: ['Queued', 'warn'], running: ['Running', 'warn'], done: ['Done', 'good'], failed: ['Failed', 'bad'], held: ['Held', 'bad'] }

export function words(value) {
  const label = String(value ?? '').replace(/[_-]+/g, ' ').trim().toLocaleLowerCase('en-AU')
  return label ? label[0].toUpperCase() + label.slice(1) : '—'
}

export function labelFor(code, codes) {
  const fromRead = Array.isArray(codes) ? codes.find(item => item?.code === code)?.label : null
  return fromRead || codeLabels[code] || words(code)
}

export const stepLabel = step => (step ? stepLabels[step] || words(step) : '—')

// Open notes today against the run nearest 24 hours earlier. No earlier run (the validator's first day) gives no trend, never a zero.
export function trend(open, yesterday) {
  const now = Number(open ?? 0)
  if (yesterday === null || yesterday === undefined || Number.isNaN(Number(yesterday))) return { delta: null, tone: 'neutral', text: 'No earlier run' }
  const delta = now - Number(yesterday)
  if (delta === 0) return { delta, tone: 'neutral', text: 'No change' }
  return delta < 0
    ? { delta, tone: 'good', text: `${num(-delta)} fewer` }
    : { delta, tone: 'bad', text: `${num(delta)} more` }
}

const sum = values => Object.values(values ?? {}).reduce((total, value) => total + (Number(value) || 0), 0)

// A university's yesterday total, from its per-code counts; null when the read has none yet.
export function yesterdayTotal(university) {
  const y = university?.yesterday
  return y && typeof y === 'object' ? sum(y) : null
}

export function openTotal(university) {
  return university?.open_total ?? sum(university?.open)
}

// Universities with the most open notes first, then by name.
export function sortUniversities(list) {
  return [...(list ?? [])].sort((a, b) => (openTotal(b) - openTotal(a)) || String(a.name ?? '').localeCompare(String(b.name ?? ''), 'en-AU'))
}

export function universityMatches(university, query) {
  if (!query) return true
  return String(university?.name ?? '').toLocaleLowerCase('en-AU').includes(query)
}

// The queued engine steps of a university as short text, largest first.
export function queuedText(queued) {
  const entries = Object.entries(queued ?? {}).filter(([, n]) => Number(n) > 0).sort((a, b) => Number(b[1]) - Number(a[1]))
  return entries.length ? entries.map(([step, n]) => `${stepLabel(step)} ${num(n)}`).join(' · ') : 'Nothing queued'
}

// The evidence link to open for a note. The international view is preferred (Platform Admin 2 Dec 2026: a link a viewer opens must show
// the international page); the plain course link is offered only when no international view is held, and says so.
export function evidenceLinks(evidence) {
  if (!evidence || typeof evidence !== 'object') return []
  const links = []
  if (evidence.international_url) links.push({ href: evidence.international_url, label: 'Course page, international view' })
  else if (evidence.url) links.push({ href: evidence.url, label: 'Course page (international view not proven)' })
  if (evidence.page_url && evidence.page_url !== evidence.international_url && evidence.page_url !== evidence.url) {
    links.push({ href: evidence.page_url, label: 'Stored page' })
  }
  return links.filter(link => /^https?:\/\//i.test(String(link.href)))
}

// Where the screen is: a university and code picked from the counts, kept in the address so it can be shared and refreshed.
export function selectionFrom(params) {
  const provider = params?.get?.('provider') || ''
  const code = params?.get?.('code') || ''
  const page = Math.max(1, Number.parseInt(params?.get?.('page') || '1', 10) || 1)
  return { provider, code: code && (CODES.includes(code) || code === 'ENGINE_NOT_UPDATING') ? code : '', page }
}

export function hashFor(path, selection) {
  const q = new URLSearchParams()
  if (selection?.provider) q.set('provider', selection.provider)
  if (selection?.code) q.set('code', selection.code)
  if (selection?.page && selection.page > 1) q.set('page', String(selection.page))
  const query = q.toString()
  return `#${path}${query ? `?${query}` : ''}`
}
