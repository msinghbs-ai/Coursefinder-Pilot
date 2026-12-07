// Editing rules of Universities & mappings › Configuration (s1781; COORD-20261207-360 item 3). Each section of a university's mapping is turned
// into rows a person can edit and back into the same JSON shape; keys the editor does not show are kept as they were. The platform checker
// (security.uni_adapter_mapping_check_v1) judges the saved draft; nothing here decides what is valid beyond turning text into values.

const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value)

export function parseJson(text) {
  const trimmed = String(text ?? '').trim()
  if (!trimmed) return { ok: true, value: null }
  try { return { ok: true, value: JSON.parse(trimmed) } } catch (error) { return { ok: false, error: error.message } }
}

export function pretty(value) {
  return value === undefined || value === null ? '' : JSON.stringify(value, null, 2)
}

function numberOrText(text) {
  const trimmed = String(text ?? '').trim()
  if (trimmed === '') return null
  const value = Number(trimmed)
  return Number.isFinite(value) ? value : trimmed
}

// Calendar block: { year, periods: {name: date}, quotes: {name: quote}, months: {month: period | [periods]}, evidence_id, source, default_intakes, ... }
export function calendarForm(calendar) {
  const c = isObject(calendar) ? calendar : {}
  const periods = isObject(c.periods) ? c.periods : {}
  const quotes = isObject(c.quotes) ? c.quotes : {}
  const names = [...new Set([...Object.keys(periods), ...Object.keys(quotes)])]
  return {
    year: c.year ?? '',
    defaultIntakes: c.default_intakes === true,
    evidenceId: c.evidence_id ?? '',
    source: c.source ?? '',
    periods: names.map(name => ({ name, date: periods[name] ?? '', quote: quotes[name] ?? '' })),
    months: Object.entries(isObject(c.months) ? c.months : {}).map(([month, period]) => ({ month, period: Array.isArray(period) ? period.join(', ') : String(period ?? '') })),
  }
}

export function calendarValue(original, form) {
  const c = isObject(original) ? { ...original } : {}
  const periods = {}
  const quotes = {}
  for (const row of form.periods) {
    const name = row.name.trim()
    if (!name) continue
    periods[name] = row.date.trim()
    if (row.quote.trim()) quotes[name] = row.quote.trim()
  }
  const months = {}
  for (const row of form.months) {
    const month = row.month.trim()
    if (!month) continue
    const list = row.period.split(',').map(part => part.trim()).filter(Boolean)
    months[month] = list.length > 1 ? list : (list[0] ?? '')
  }
  c.year = numberOrText(form.year)
  c.periods = periods
  c.quotes = quotes
  c.months = months
  if (form.defaultIntakes || 'default_intakes' in (original ?? {})) c.default_intakes = form.defaultIntakes
  c.evidence_id = String(form.evidenceId ?? '').trim() || null
  c.source = String(form.source ?? '').trim() || null
  if (!Object.keys(quotes).length && !original?.quotes) delete c.quotes
  if (!Object.keys(months).length && !original?.months) delete c.months
  if (c.year === null) delete c.year
  if (c.source === null && !original?.source) delete c.source
  if (c.evidence_id === null && !('evidence_id' in (original ?? {}))) delete c.evidence_id
  return c
}

// Fee bands: [{ band, match: { titles_re, levels }, amount, period, periods_per_year, quote, evidence_id }]
export function bandRows(bands) {
  return (Array.isArray(bands) ? bands : []).map(band => ({
    band: band?.band ?? '', titlesRe: band?.match?.titles_re ?? '',
    levels: Array.isArray(band?.match?.levels) ? band.match.levels.join(', ') : '',
    amount: band?.amount ?? '', period: band?.period ?? '', periodsPerYear: band?.periods_per_year ?? '',
    quote: band?.quote ?? '', evidenceId: band?.evidence_id ?? '', extra: band,
  }))
}

export function bandsValue(rows) {
  return rows.filter(row => String(row.band).trim()).map(row => {
    const base = isObject(row.extra) ? { ...row.extra } : {}
    const match = isObject(base.match) ? { ...base.match } : {}
    const levels = String(row.levels).split(',').map(part => part.trim()).filter(Boolean)
    if (String(row.titlesRe).trim()) match.titles_re = String(row.titlesRe).trim(); else delete match.titles_re
    if (levels.length) match.levels = levels; else delete match.levels
    return {
      ...base, band: String(row.band).trim(), match, amount: numberOrText(row.amount), period: String(row.period).trim() || null,
      periods_per_year: numberOrText(row.periodsPerYear), quote: String(row.quote).trim() || null, evidence_id: String(row.evidenceId).trim() || null,
    }
  })
}

// Patterns: intake rows [{ re, kind, period }] plus every text pattern (fee, fee_year_block, fee_page_year, cricos, ...); other keys are kept.
export function patternsForm(patterns) {
  const p = isObject(patterns) ? patterns : {}
  return {
    intakes: (Array.isArray(p.intakes) ? p.intakes : []).map(row => ({ re: row?.re ?? '', kind: row?.kind ?? '', period: row?.period ?? '', extra: row })),
    texts: Object.entries(p).filter(([, value]) => typeof value === 'string').map(([key, value]) => ({ key, value })),
  }
}

export function patternsValue(original, form) {
  const p = isObject(original) ? { ...original } : {}
  for (const [key, value] of Object.entries(p)) if (typeof value === 'string') delete p[key]
  for (const row of form.texts) {
    const key = row.key.trim()
    if (key) p[key] = row.value
  }
  const intakes = form.intakes.filter(row => row.re.trim()).map(row => {
    const base = isObject(row.extra) ? { ...row.extra } : {}
    const next = { ...base, re: row.re, kind: row.kind.trim() }
    if (row.period.trim()) next.period = row.period.trim(); else delete next.period
    return next
  })
  if (intakes.length || Array.isArray(original?.intakes)) p.intakes = intakes
  return p
}

export function checkText(check) {
  if (!check) return ''
  if (check.ok === true) return 'The platform checker finds no problem.'
  const errors = Array.isArray(check.errors) ? check.errors : []
  return errors.length ? `The platform checker found ${errors.length === 1 ? 'a problem' : `${errors.length} problems`}: ${errors.join('; ')}.` : 'The platform checker did not pass it.'
}
