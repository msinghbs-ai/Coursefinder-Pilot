// s1471 (S6a, FB-8A.01; S1-Portal-Admin-Config §9 and §24.4): one helper for every time the Portal shows.
// - An instant (a timestamp: saved, updated, last checked) is shown in the person's display time zone, which comes from public.portal_context_v1
//   (their own choice, else the portal.default_timezone setting). No zone name is written in portal/src: the guard spec refuses one.
// - A calendar date (YYYY-MM-DD, or a month or year with its precision: intakes, deadlines, scholarship dates) is never converted.
let zone = 'UTC'  // fixed: shown only until portal_context_v1 has answered (or if it cannot), never a guess of the person's zone

const validZone = tz => { try { new Intl.DateTimeFormat('en-AU', { timeZone: tz }); return true } catch { return false } }
export function setDisplayZone(tz) { if (typeof tz === 'string' && tz && validZone(tz)) zone = tz; return zone }
export const displayZone = () => zone

const DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/
const toDate = v => { const d = v instanceof Date ? v : new Date(v); return Number.isNaN(d.getTime()) ? null : d }
const ampm = s => s.replace(/\s?(am|pm)/i, (_, x) => ` ${x.toLowerCase()}`)

// "9:44 am", "30 Nov 2026", "30 Nov 2026, 9:44 am", "Monday 30 November 2026"; style "datetime_abbr" adds the zone's short name (AEDT, AEST), which tells
// the repeated hour of a daylight saving change apart
export function instantText(iso, tz = zone, style = 'datetime') {
  if (iso === null || iso === undefined || iso === '') return null
  if (typeof iso === 'string' && DATE_ONLY.test(iso)) return dateOnlyText(iso, 'day')
  const d = toDate(iso)
  if (!d) return null
  const z = validZone(tz) ? tz : zone
  const f = opts => new Intl.DateTimeFormat('en-AU', { timeZone: z, ...opts }).format(d)
  const time = ampm(f({ hour: 'numeric', minute: '2-digit', hour12: true }))
  const date = f({ day: 'numeric', month: 'short', year: 'numeric' })
  if (style === 'time') return time
  if (style === 'date') return date
  if (style === 'weekday') return f({ weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }).replace(',', '')
  if (style === 'datetime_abbr') {
    const abbr = (new Intl.DateTimeFormat('en-AU', { timeZone: z, timeZoneName: 'short' }).formatToParts(d).find(p => p.type === 'timeZoneName') || {}).value || ''
    return `${date}, ${time}${abbr ? ` ${abbr}` : ''}`
  }
  return `${date}, ${time}`
}

// a calendar date as the provider published it: never converted, in every zone the same
export function dateOnlyText(iso, precision = 'day') {
  if (!iso) return null
  const d = new Date(DATE_ONLY.test(iso) ? `${iso}T00:00:00Z` : iso)
  if (Number.isNaN(d.getTime())) return null
  const f = opts => new Intl.DateTimeFormat('en-AU', { timeZone: 'UTC', ...opts }).format(d)
  const kind = String(precision || 'day').toLowerCase()
  if (kind === 'year') return f({ year: 'numeric' })
  if (kind === 'month') return f({ month: 'short', year: 'numeric' })
  return f({ day: 'numeric', month: 'short', year: 'numeric' })
}

// s1855: the city of a zone name (its last part, underscores as spaces), for naming the branch default on the picker
export const zoneCity = tz => (typeof tz === 'string' && tz ? tz.split('/').pop().replace(/_/g, ' ') : '')

// "Kathmandu time, UTC+05:45" (the offset in force at the given moment, so daylight saving shows)
export function tzLabel(tz = zone, at = new Date()) {
  const z = validZone(tz) ? tz : zone
  if (z === 'UTC') return 'UTC'
  const city = z.split('/').pop().replace(/_/g, ' ')
  const raw = (new Intl.DateTimeFormat('en-AU', { timeZone: z, timeZoneName: 'longOffset' }).formatToParts(toDate(at) || new Date()).find(p => p.type === 'timeZoneName') || {}).value || 'GMT'
  const m = /GMT([+-])(\d{1,2})(?::(\d{2}))?/.exec(raw)
  const off = m ? `${m[1]}${m[2].padStart(2, '0')}:${m[3] || '00'}` : '+00:00'
  return `${city} time, UTC${off}`
}

// the calendar day (YYYY-MM-DD) and the hour of an instant in a zone, for "today" and the greeting
export function zoneDay(at, tz = zone) { const d = toDate(at); return d ? new Intl.DateTimeFormat('en-CA', { timeZone: validZone(tz) ? tz : zone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(d) : null }
export function zoneHour(at, tz = zone) { const d = toDate(at); return d ? Number(new Intl.DateTimeFormat('en-AU', { timeZone: validZone(tz) ? tz : zone, hour: 'numeric', hour12: false }).format(d)) % 24 : null }
