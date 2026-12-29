// UI-CompletenessReasons (Platform Admin named approval, 30 Dec 2026, about 08:31; COORD-S1 release 474): why each missing value is missing.
// Four recorded reasons that add up to the missing total of the same screen, for each provider and field. The server counts them from recorded
// outcomes (public.admin_coverage_reasons_v1); nothing is worked out here. If they do not add up, no figure is shown.
export const REASONS = [
  {key: 'not_published', label: 'Not published', meaning: 'A reader read the university’s stored page for the year and the value is not on it.'},
  {key: 'not_fetched', label: 'Not fetched yet', meaning: 'No page is stored, or a page is stored and no value has been read from it. Also every missing value with no recorded outcome.'},
  {key: 'held', label: 'Held for a check', meaning: 'A value was found, and a check or a person has not accepted it.'},
  {key: 'withdrawn', label: 'Wrong and withdrawn', meaning: 'A wrong value was taken down and nothing has replaced it.'}
]
const LISTS = ['missing', 'not_published', 'not_published_check_again', 'held', 'withdrawn', 'not_fetched', 'not_fetched_page_stored']
// Opens on the reason that is ours to close.
export const FIRST_REASON = 'not_fetched'
const bad = () => { throw new Error('Reasons do not add up') }
const list = value => {
  if (!Array.isArray(value) || value.length !== 7 || value.some(n => !Number.isSafeInteger(n) || n < 0)) bad()
  return value
}
const id = row => row.scope + '/' + row.provider_id

export function readReasons(input) {
  if (!Array.isArray(input) || !input.length) bad()
  const result = new Map()
  // fields for which a reader records "not published" at all; for the others a 0 would say something nobody measured
  const recorded = input[0].not_published_recorded
  if (!Array.isArray(recorded) || recorded.length !== 7 || recorded.some(x => typeof x !== 'boolean')) bad()
  for (const r of input) {
    if (!r || r.report_rows !== input.length || r.measured_at !== input[0].measured_at || r.yr !== input[0].yr || result.has(id(r))) bad()
    const row = Object.fromEntries(LISTS.map(k => [k, list(r[k])]))
    for (let i = 0; i < 7; i++) {
      if (REASONS.reduce((n, x) => n + row[x.key][i], 0) !== row.missing[i]) bad()
      if (!recorded[i] && row.not_published[i]) bad()
      if (row.not_published_check_again[i] > row.not_published[i] || row.not_fetched_page_stored[i] > row.not_fetched[i]) bad()
    }
    result.set(id(r), {...row, courses: r.courses, yr: r.yr, oldest: r.oldest_not_published_check || null})
  }
  return {measured_at: input[0].measured_at, recorded, rows: result}
}

// The coverage read and the reasons read run at different moments. A value written between them moves a count: say so, and show no reasons.
export function matchReasons(rows, reasons) {
  return rows.every(r => {
    const why = reasons.rows.get(id(r))
    return why && why.yr === r.yr && why.courses === r.courses && why.missing.every((n, i) => n === r.courses - r.filled[i])
  })
}
export const whyFor = (reasons, row) => reasons?.rows.get(id(row)) || null

export function totalReasons(reasons, rows) {
  const found = rows.map(r => whyFor(reasons, r)).filter(Boolean)
  const total = Object.fromEntries(LISTS.map(k => [k, Array.from({length: 7}, (_, i) => found.reduce((n, w) => n + w[k][i], 0))]))
  return {...total, oldest: found.map(w => w.oldest).filter(Boolean).sort()[0] || null}
}

export const notRecorded = (reasons, key, i) => key === 'not_published' && !reasons.recorded[i]
export const whyTitle = (field, why, i, num, reasons) => field + ' · ' + num(why.missing[i]) + ' missing · ' +
  REASONS.map(x => notRecorded(reasons, x.key, i) ? 'not published: not recorded for this field' : num(why[x.key][i]) + ' ' + x.label.toLowerCase()).join(' · ')

export async function loadReasons(client, signal) {
  const {data, error} = await client.rpc('admin_coverage_reasons_v1').abortSignal(signal)
  if (error) throw error
  return readReasons(data)
}

// Columns added to the CSV only when the reasons are on the screen.
export function reasonColumns(series) {
  return LISTS.flatMap(k => series.map(f => f + '_' + k))
}
export const reasonValues = why => LISTS.flatMap(k => why ? why[k] : Array(7).fill(''))
