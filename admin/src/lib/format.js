// Display helpers. Instants show in Melbourne time (the platform's operating zone), labelled.
const ZONE = 'Australia/Melbourne' // fixed: display zone for operators, not an operating value

export function when(value) {
  if (!value) return '—'
  const d = new Date(value)
  if (Number.isNaN(d.getTime())) return '—'
  return new Intl.DateTimeFormat('en-AU', { timeZone: ZONE, day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit', hour12: false }).format(d)
}

export function ago(value, nowMs = Date.now()) {
  if (!value) return '—'
  const s = Math.max(0, Math.round((nowMs - new Date(value).getTime()) / 1000))
  if (!Number.isFinite(s)) return '—'
  if (s < 90) return `${s} s ago`
  if (s < 5400) return `${Math.round(s / 60)} min ago`
  if (s < 129600) return `${Math.round(s / 3600)} h ago`
  return `${Math.round(s / 86400)} d ago`
}

export const num = v => (v === null || v === undefined || v === '' || Number.isNaN(Number(v)) ? '—' : new Intl.NumberFormat('en-AU').format(Number(v)))
export const usd = v => (v === null || v === undefined || Number.isNaN(Number(v)) ? '—' : `US$${Number(v).toFixed(2)}`)
export const pct = v => (v === null || v === undefined || Number.isNaN(Number(v)) ? '—' : `${(Number(v) * (Number(v) <= 1 ? 100 : 1)).toFixed(0)}%`)

export function duration(ms) {
  const n = Number(ms)
  if (!Number.isFinite(n) || n <= 0) return '—'
  const m = Math.round(n / 60000)
  if (m < 1) return `${Math.round(n / 1000)} s`
  return m < 90 ? `${m} min` : `${(m / 60).toFixed(1)} h`
}
