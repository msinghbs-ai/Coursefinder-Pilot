// UI-UniversityClaims (Platform Admin named approval, 30 Dec 2026, about 08:31; his words 21 Dec 20:28; COORD-S1 release 474): which lane works a
// university now, on which field and since when. Open claims only, from the server (public.admin_university_claims_v1); nothing is guessed here.
const bad = () => { throw new Error('Claims not readable') }
const words = value => (typeof value === 'string' && value.trim() && value.length <= 120 ? value.trim() : bad())

export function readClaims(input) {
  if (!Array.isArray(input) || input.length > 5000) bad()
  const result = new Map()
  for (const c of input) {
    if (!c || !/^[0-9a-f-]{36}$/i.test(c.provider_id) || !Number.isFinite(Date.parse(c.claimed_at))) bad()
    const list = result.get(c.provider_id) || []
    list.push({lane: words(c.lane), field: words(c.field), at: c.claimed_at})
    result.set(c.provider_id, list)
  }
  for (const list of result.values()) list.sort((a, b) => Date.parse(a.at) - Date.parse(b.at) || a.lane.localeCompare(b.lane))
  return result
}

export async function loadClaims(client, signal) {
  const {data, error} = await client.rpc('admin_university_claims_v1').abortSignal(signal)
  if (error) throw error
  return readClaims(data)
}

const parts = (at, options) => new Intl.DateTimeFormat('en-AU', {timeZone: 'Australia/Melbourne', ...options}).format(new Date(at))
const day = at => parts(at, {day: 'numeric', month: 'short', year: 'numeric'})
export function since(at, now = new Date()) {
  const time = parts(at, {hour: '2-digit', minute: '2-digit', hourCycle: 'h23'})
  return day(at) === day(now) ? time : parts(at, {day: 'numeric', month: 'short'}) + ', ' + time
}
export const claimText = (c, now) => c.lane + ' · ' + c.field + ' · since ' + since(c.at, now)
