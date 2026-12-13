// v7.2 PR-D D5 (Platform Admin 9 Dec 2026 17:45; Rule 0 item 2): pure helpers for Configuration › Rules (no browser or network code, so a
// spec can run them). Reader rules are rows (pipeline.reader_rules), read through public.admin_reader_rules_v1 and set through
// public.admin_reader_rule_set_v1 → security.reader_rule_set_v1. Every key, its kind, its allowed values, its unit and where it is used come
// from the database (pipeline.reader_rule_keys); nothing about a rule or a university is written here.

// The editor a rule key's value kind takes. Lists are one entry a line; an unknown kind is edited as JSON, so a new kind still works.
const LIST_KINDS = ['text_list', 'regex_list', 'pattern_list', 'enum_list']
export const editorFor = kind => (kind === 'enum' ? 'choice' : LIST_KINDS.includes(kind) ? 'lines' : kind === 'number_pair' ? 'pair' : 'json')

// The value as the person edits it
export function toDraft(kind, value) {
  const e = editorFor(kind)
  if (value === undefined || value === null) return e === 'pair' ? ['', ''] : ''
  if (e === 'choice') return typeof value === 'string' ? value : JSON.stringify(value)
  if (e === 'lines') return Array.isArray(value) ? value.map(String).join('\n') : ''
  if (e === 'pair') return Array.isArray(value) ? [String(value[0] ?? ''), String(value[1] ?? '')] : ['', '']
  return JSON.stringify(value, null, 2)
}

// The draft as the value sent to the server, or { error } in plain words. The server checks the value again (security.reader_rule_check_v1).
export function fromDraft(rule, draft) {
  const e = editorFor(rule.kind)
  const allowed = Array.isArray(rule.allowed) ? rule.allowed.map(String) : null
  if (e === 'choice') {
    const v = String(draft || '').trim()
    if (!v) return { error: 'Choose a value.' }
    if (allowed && !allowed.includes(v)) return { error: `Choose one of: ${allowed.join(', ')}.` }
    return { value: v }
  }
  if (e === 'lines') {
    const items = String(draft || '').split('\n').map(s => s.trim()).filter(Boolean)
    const min = Number(rule.min_items) || 0
    if (items.length < min) return { error: `At least ${min} ${min === 1 ? 'entry is' : 'entries are'} needed.` }
    if (allowed) { const bad = items.filter(x => !allowed.includes(x)); if (bad.length) return { error: `Not an allowed value: ${bad.join(', ')}. Allowed: ${allowed.join(', ')}.` } }
    if (new Set(items).size !== items.length) return { error: 'An entry is listed twice.' }
    return { value: items }
  }
  if (e === 'pair') {
    const [a, b] = (Array.isArray(draft) ? draft : []).map(x => (String(x ?? '').trim() === '' ? NaN : Number(x)))
    if (!Number.isFinite(a) || !Number.isFinite(b)) return { error: 'Enter both numbers.' }
    if (a > b) return { error: 'The first number must not be above the second.' }
    return { value: [a, b] }
  }
  try { return { value: JSON.parse(String(draft || '')) } } catch { return { error: 'This value must be valid JSON.' } }
}

// One line for a value in the table
export function valueText(kind, value) {
  if (value === undefined || value === null) return '—'
  const e = editorFor(kind)
  if (e === 'lines') return Array.isArray(value) ? value.join(' · ') : String(value)
  if (e === 'pair') return Array.isArray(value) ? `${value[0]} to ${value[1]}` : String(value)
  if (e === 'choice') return String(value)
  const s = JSON.stringify(value)
  return s.length > 140 ? `${s.slice(0, 140)}…` : s  // fixed: a table cell's length, not an operating value
}

// The rules grouped by field, in the database's order; the field list comes from the rows (never a list written here)
export function groupRules(rules, filter = '') {
  const f = String(filter || '').trim().toLowerCase()
  const shown = (Array.isArray(rules) ? rules : []).filter(r => !f || [r.field, r.key, r.label, r.help, r.used_by].some(x => String(x || '').toLowerCase().includes(f))
    || (r.providers || []).some(p => String(p.provider || '').toLowerCase().includes(f))
    || (r.countries || []).some(c => [c.country, c.country_name].some(x => String(x || '').toLowerCase().includes(f))))  // v7.2 close item 5
  const out = []
  for (const r of shown) { let g = out.find(x => x.field === r.field); if (!g) { g = { field: r.field, rules: [] }; out.push(g) } g.rules.push(r) }
  return out
}

export const fieldTitle = f => (f === 'all' ? 'Every field' : String(f || '').replace(/_/g, ' ').replace(/^./, c => c.toUpperCase()))
export const reasonOk = t => String(t || '').trim().length >= 5 // fixed: a reason must say something; the server checks it is not blank
