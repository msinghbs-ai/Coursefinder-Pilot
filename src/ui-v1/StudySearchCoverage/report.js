import {readReport} from './coverage.js'

// CF-247 s1946 + Engine-V74-CoverageDiagnostics: coverage is authoritative at rank 3+;
// optional readers/activity are rank 6 only. A failed optional read is unknown, not a zero.
export const OPERATIONAL_RANK = 6
export const sectionsFor = rank => Number(rank) >= OPERATIONAL_RANK ? ['coverage', 'readers', 'activity'] : ['coverage']
const identity = row => row.scope + '/' + row.provider_id
const partial = () => { throw new Error('Report sections do not align') }

function indexed(rows) {
  if (!Array.isArray(rows) || !rows.length) partial()
  const at = rows[0].measured_at
  if (!Number.isFinite(Date.parse(at))) partial()
  const map = new Map()
  for (const r of rows) {
    const id = identity(r)
    if (map.has(id) || r.measured_at !== at || r.report_rows !== rows.length) partial()
    map.set(id, r)
  }
  return {at, map}
}

function aligned(coverage, section) {
  const c = indexed(coverage), s = indexed(section)
  if (c.map.size !== s.map.size || Math.abs(Date.parse(c.at) - Date.parse(s.at)) > 30000 ||
      c.at.slice(0, 13) !== s.at.slice(0, 13)) partial()
  for (const row of coverage) {
    const other = s.map.get(identity(row))
    if (!other || other.yr !== row.yr || other.courses !== row.courses || other.country !== row.country) partial()
  }
  return s
}

function withoutOptional(row) {
  const {readers, activity, reader_measured_at, activity_measured_at, cycle_copies, fields_results, fee_rule, schedules, intake_rule, calendar_year, entry_sources, ...coverage} = row
  return coverage
}

function combine(coverage, readers, activity) {
  const r = readers && aligned(coverage, readers), a = activity && aligned(coverage, activity)
  if (r && a && Math.abs(Date.parse(r.at) - Date.parse(a.at)) > 30000) partial()
  return readReport(coverage.map(c => {
    const base = withoutOptional(c)
    const row = r?.map.get(identity(c))
    const obs = a?.map.get(identity(c))
    if ((r && !Array.isArray(row.readers)) || (a && !Array.isArray(obs.activity))) partial()
    // Copy only the fields owned by each section. The coverage denominator and clock remain authoritative.
    const detail = row ? {
      readers: row.readers, reader_measured_at: r.at, cycle_copies: row.cycle_copies, fields_results: row.fields_results,
      fee_rule: row.fee_rule, schedules: row.schedules, intake_rule: row.intake_rule,
      calendar_year: row.calendar_year, entry_sources: row.entry_sources
    } : {}
    return {...base, ...detail, ...(obs ? {activity: obs.activity, activity_measured_at: a.at} : {})}
  }))
}

// Strict full-report contract remains available for callers/tests requiring all sections.
export function assemble(blocks) {
  if (blocks.length !== 1 && blocks.length !== 3) partial()
  const [coverage, readers, activity] = blocks
  indexed(coverage)
  const rows = combine(coverage, readers, activity)
  return {rows, times: blocks.map(r => r[0].measured_at), operational: blocks.length === 3,
    availability: {readers: blocks.length === 3, activity: blocks.length === 3}}
}

// Count changes cannot prove retained gains from aggregate data. Even comparison of counts
// is unsafe when a provider, scope, reporting year or denominator changed.
export function comparableCoverage(previous, current) {
  if (!previous || previous.length !== current.length) return false
  const map = new Map(previous.map(r => [identity(r), r]))
  return map.size === previous.length && current.every(r => {
    const old = map.get(identity(r))
    return old && old.country === r.country && old.yr === r.yr && old.courses === r.courses
  })
}

export async function readDashboard(client, signal, rank) {
  const requested = sectionsFor(rank)
  const results = await Promise.allSettled(requested.map(async p_section => {
    const {data, error} = await client.rpc('admin_course_delivery_v1', {p_section}).abortSignal(signal)
    if (error) throw error
    return data
  }))
  // Permission loss in ANY requested section clears the whole protected report.
  if (results.some(r => r.status === 'rejected' && ['42501', 'PGRST301', 'PGRST303'].includes(r.reason?.code))) {
    throw Object.assign(new Error('Access required'), {denied: true})
  }
  if (results[0].status === 'rejected') throw results[0].reason
  const coverage = results[0].value
  const base = assemble([coverage])
  if (requested.length === 1) return base
  const available = [null, null]
  for (let i = 1; i <= 2; i++) {
    if (results[i].status !== 'fulfilled') continue
    try {
      const section = results[i].value
      combine(coverage, i === 1 ? section : null, i === 2 ? section : null)
      available[i - 1] = section
    } catch { /* invalid, mismatched or incomplete optional section stays unknown */ }
  }
  let rows = base.rows
  try { rows = combine(coverage, ...available) }
  catch { // Individually valid sections may still disagree with each other's snapshot clock.
    available.fill(null)
  }
  const availability = {readers: !!available[0], activity: !!available[1]}
  return {rows, times: [base.times[0], available[0]?.[0].measured_at ?? null, available[1]?.[0].measured_at ?? null],
    operational: availability.readers && availability.activity, availability}
}
