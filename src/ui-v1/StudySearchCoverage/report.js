import {readReport} from './coverage.js'

// CF-247 s1946: one server read in three sections. Coverage for everyone who can open the page (rank 3 and above); readers and hourly
// activity only for the operational rank (6). The server enforces both; the browser never asks for what it may not see.
export const OPERATIONAL_RANK = 6
export const sectionsFor = rank => Number(rank) >= OPERATIONAL_RANK ? ['coverage', 'readers', 'activity'] : ['coverage']
const identity = row => row.scope + '/' + row.provider_id

// The independent reads can arrive in any order. Keep their real clocks. Never draw a zero if a section failed, was truncated or changed cohort.
export function assemble(blocks) {
  const partial = () => { throw new Error('Report sections do not align') }
  const [coverage] = blocks
  if (blocks.some(x => !Array.isArray(x) || !x.length || x.length !== coverage.length)) partial()
  const times = blocks.map(rows => rows[0].measured_at)
  const ms = times.map(t => Date.parse(t))
  if (ms.some(n => !Number.isFinite(n)) || Math.max(...ms) - Math.min(...ms) > 30000) partial()
  if (new Set(times.map(t => t.slice(0, 13))).size !== 1) partial()
  const maps = blocks.map((rows, i) => {
    const result = new Map()
    for (const r of rows) {
      const id = identity(r)
      if (result.has(id) || r.measured_at !== times[i] || r.report_rows !== rows.length) partial()
      result.set(id, r)
    }
    return result
  })
  const verified = readReport(coverage.map(c => {
    if (blocks.length === 1) return c
    const r = maps[1].get(identity(c)), a = maps[2].get(identity(c))
    if ([r, a].some(part => !part || part.yr !== c.yr || part.courses !== c.courses)) partial()
    return {...r, ...c, activity: a.activity}
  }))
  return {rows: verified, times, operational: blocks.length === 3}
}

export async function readDashboard(client, signal, rank) {
  const results = await Promise.allSettled(sectionsFor(rank).map(async p_section => {
    const {data, error} = await client.rpc('admin_course_delivery_v1', {p_section}).abortSignal(signal)
    if (error) throw error
    return data
  }))
  if (results.some(r => r.status === 'rejected' && ['42501', 'PGRST301', 'PGRST303'].includes(r.reason?.code))) {
    throw Object.assign(new Error('Access required'), {denied: true})
  }
  const failed = results.find(r => r.status === 'rejected')
  if (failed) throw failed.reason
  return assemble(results.map(r => r.value))
}
