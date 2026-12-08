import { displayZone } from './time.js'  // s1471 S6a
// Plain-language formatting. A value the platform does not hold is "Not recorded"; a value the provider does not state is
// "Not published". The two are never mixed (design decisions, 25 Nov 2026).
export const NOT_RECORDED = 'Not recorded'
export const NOT_PUBLISHED = 'Not published'

export function money(amount, currency) {
  const n = Number(amount)
  if (amount === null || amount === undefined || amount === '' || !Number.isFinite(n)) return null
  const code = String(currency || '').toUpperCase()
  // s1845 (FB-10E.C12-01, "AUD 34,433 shown, official 34,432.50"): an amount with cents keeps them (two places); a whole amount shows none.
  const digits = Math.round(Math.abs(n) * 100) % 100 === 0 ? 0 : 2  // fixed: cents are two places
  const places = { minimumFractionDigits: digits, maximumFractionDigits: digits }
  // s1355: no country's currency is assumed. A value with no stated currency shows the figure alone (never A$), so a fee is never presented in a currency the platform does not hold.
  if (!code) return n.toLocaleString('en-AU', places)
  try {
    // en-US so the dollar of each country is told apart (A$, NZ$, CA$).
    return new Intl.NumberFormat('en-US', { style: 'currency', currency: code, ...places }).format(n)
  } catch { return `${n.toLocaleString('en-AU', places)} ${code}` }
}

// Calendar facts (a year is 52 weeks or 12 months), not operational values.
export function durationInYears(value, unit) {
  const n = Number(value)
  if (!Number.isFinite(n) || n <= 0) return null
  const u = String(unit || '').toLowerCase()
  if (u.startsWith('week')) return n / 52
  if (u.startsWith('month')) return n / 12
  if (u.startsWith('semester')) return n / 2
  if (u.startsWith('year')) return n
  return null
}

export function durationText(value, unit) {
  const n = Number(value)
  if (!Number.isFinite(n) || n <= 0) return NOT_RECORDED
  const u = String(unit || '').toLowerCase()
  const plural = (x, word) => `${x} ${word}${x === 1 ? '' : 's'}`
  if (u.startsWith('year')) return plural(n, 'year')
  if (u.startsWith('semester')) return plural(n, 'semester')
  if (u.startsWith('month')) return n >= 12 && n % 6 === 0 ? plural(n / 12, 'year') : plural(n, 'month')
  if (u.startsWith('week')) {
    if (n < 52) return plural(n, 'week')
    const years = Math.round((n / 52) * 2) / 2
    return plural(years, 'year')
  }
  return NOT_RECORDED
}

const dateParts = (iso, timeZone) => {
  const d = new Date(/^\d{4}-\d{2}-\d{2}$/.test(iso) ? `${iso}T00:00:00Z` : iso)
  return Number.isNaN(d.getTime()) ? null : { d, timeZone: /^\d{4}-\d{2}-\d{2}$/.test(iso) ? 'UTC' : timeZone }
}

// s1471 (S6a): an instant follows the person's display time zone (lib/time.js); a calendar date (YYYY-MM-DD) is never converted
// s1798 (Portal feedback Wave 3 item 9): one month format. A month written in full before a year ("September 2027", as some intake labels hold it)
// is shown as the Portal shows its own dates ("Sep 2027"); a month with no year after it ("March") is left as written.
export const shortMonths = s => String(s ?? '').replace(/\b(January|February|March|April|May|June|July|August|September|October|November|December)\b(?=[\s,]+(?:19|20)\d{2}\b)/gi, m => m.slice(0, 3))

export function dateText(iso, precision) {
  if (!iso) return null
  const p = dateParts(iso, displayZone())
  if (!p) return null
  const fmt = opts => new Intl.DateTimeFormat('en-AU', { timeZone: p.timeZone, ...opts }).format(p.d)
  const kind = String(precision || 'day').toLowerCase()
  if (kind === 'year') return fmt({ year: 'numeric' })
  if (kind === 'month') return fmt({ month: 'short', year: 'numeric' })
  return fmt({ day: 'numeric', month: 'short', year: 'numeric' })
}

export function initials(name) {
  const words = String(name || '').replace(/\(.*?\)/g, '').split(/\s+/).filter(w => /^[A-Za-z]/.test(w) && !/^(of|the|and|for)$/i.test(w))
  return (words.slice(0, 2).map(w => w[0]).join('') || '?').toUpperCase()
}

const FEE_TYPE_WORDS = { tuition: 'tuition', tuition_fee: 'tuition' }

// The scholarship value is built from the structured award fields. The free-text value is not shown: it often holds page text.
export function awardValue(s) {
  const maximum = s.award_value_is_maximum ? 'Up to ' : ''
  const of = FEE_TYPE_WORDS[s.award_applies_to_fee_type] || ''
  if (s.award_value_type === 'percentage' && Number(s.award_percentage) > 0) {
    return `${maximum}${Number(s.award_percentage)}%${of ? ` of ${of}` : ''}`
  }
  if (s.award_value_type === 'fixed_amount' && Number(s.award_amount) > 0) {
    const m = money(s.award_amount, s.award_currency_code)
    return m ? `${maximum}${m}${of ? ` towards ${of}` : ''}` : NOT_RECORDED
  }
  return NOT_RECORDED
}

// State codes are held as AU-QLD, CA-ON; people read QLD, ON.
export const stateShort = code => String(code || '').replace(/^[A-Z]{2}-/, '')

// s1275: where a course is taught. A course with campuses in several cities and no primary campus is sent with place_label ("Multiple campuses",
// or "Multiple campuses (VIC)"); the card says that instead of leaving the place blank. A campus is never guessed.
// s1479 (FB-3.5-01, found by the read-back: "VIC · MELBOURNE", "VIC · CHIRNSIDE PARK"): a city held in capitals is shown in title case; a city held
// in mixed case (McKinnon, Port Melbourne) is shown exactly as held
export const cityText = t => { const s = String(t || '').trim(); return s && s === s.toUpperCase() && /[A-Z]{2}/.test(s) ? s.toLowerCase().replace(/(^|[\s'-])([a-z])/g, (_, a, b) => a + b.toUpperCase()) : s }
export const placeText = (c, sep = ' · ', cityFirst = false) => c?.place_label || (cityFirst ? [cityText(c?.city), stateShort(c?.state_code)] : [stateShort(c?.state_code), cityText(c?.city)]).filter(Boolean).join(sep)
