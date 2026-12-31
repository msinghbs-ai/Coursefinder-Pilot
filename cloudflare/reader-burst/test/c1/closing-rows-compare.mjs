// CF-247 s2311 Deadline-ReadInContainer: the database half of the closing-date reading, written once more here so that the container's rows can be compared with today's answers without a
// database (tests only). It follows security.closing_rows_checked_v1, closing_sections_select_v1 and closing_central_dates_v1: the rows stand at their place, then only dates are compared.
import { isDeepStrictEqual } from 'node:util'
const btrim = (s) => String(s).replace(/^ +| +$/g, ''), tight = (s) => String(s).replace(/[ \t\n\r\f\v]/g, '')
const cut = (chars, [s, e]) => chars.slice(s, e).join('')
/** Every quoted piece stands at its place in the text and carries its own cells; null when one does not, or when the reading was made with another rule. */
export function checked(read, text, rule) {
  if (!read || read.problem || !isDeepStrictEqual(read.rule, rule)) return null
  const chars = [...text]; let ok = true
  const walk = (x) => { if (!x || typeof x !== 'object') return
    if (Array.isArray(x.at)) { if (tight(cut(chars, x.at)) !== tight(x.quote)) ok = false; for (const k of ['term', 'date', 'close', 'start']) if (typeof x[k] === 'string' && k !== 'term' && !x.quote.includes(x[k])) ok = false }
    for (const [k, v] of Object.entries(x)) if (k !== 'at' && k !== 'rule') walk(v) }
  walk(read); return ok ? read : null
}
/** term_rows of the asked year, in the shape term_rows_select_v1 reads. */
export const yearRows = (t, year) => t.hold !== null ? t : { hold: null, marker_note: t.marker_note, rows: t.rows.filter((r) => !('year' in r) || Number(r.year) === year).map(({ at, ...r }) => r) }
export function selectSection(S, L, code, terms, start, fmt, J, N) {
  if (!btrim(code ?? '') || !start || !terms?.length || !['term_date', 'date_term'].includes(L.row_order) || !Array.isArray(fmt)) return { hold: 'invalid_scope' }
  if (terms.some((t) => !(L.terms ?? []).includes(t) || (L.nonTarget ?? []).includes(t)) || new Set(terms).size !== terms.length) return { hold: 'invalid_scope' }
  if (['open', 'close', 'identity', 'table'].some((k) => !btrim(L[k] ?? ''))) return { hold: 'invalid_scope' }
  if (!S.length) return { hold: 'no_section' }
  const P = [], [y, m, d] = start.split('-').map(Number), low = (s) => btrim(s ?? '\0').toLowerCase()
  for (const s of S) {
    if (s.problem) return { hold: s.problem }
    if (s.code?.quote !== code) return { hold: 'identity_or_table' }
    const hit = new Map()
    for (const r of s.rows) {
      if (r.unknown) return { hold: 'unknown_row' }
      if (!terms.includes(r.term)) continue
      let iso = J.configDate(r.date, fmt, N), mo = false
      if (iso === null && Array.isArray(L.month_formats)) {
        if (L.month_formats.some((f) => !/^(FM)?(Month|MONTH|month|Mon|MON|mon)$/.test(f))) return { hold: 'invalid_scope' }
        if (L.month_formats.some((f) => low(J.toChar(y, m, d, f, N)) === low(r.date))) { iso = start; mo = true }
        else if (L.month_formats.some((f) => [...Array(12)].some((_, i) => low(J.toChar(2000, i + 1, 1, f, N)) === low(r.date)))) return { hold: 'different_start' }
      }
      if (iso === null) return { hold: 'unproved_date' }
      if (iso !== start) return { hold: 'different_start' }
      if (!hit.has(r.term)) hit.set(r.term, { term: r.term, line: r.line, quote: r.quote, ...(mo ? { month_only: true } : {}) })
    }
    if (hit.size !== terms.length) return { hold: 'missing_term' }
    P.push({ section: s.quote, code, rows: [...hit.values()].sort((a, b) => a.line - b.line) })
  }
  return P.length === 1 ? { hold: null, proof: P[0] } : { hold: 'ambiguous_section' }
}
export function centralDates(C, year, fmt, J, N) {
  const out = [], date = (s) => J.configDate(s, fmt, N)
  if (C.blocks) {
    for (const b of C.blocks) {
      if (b.year !== null && Number(b.year) !== year) continue
      const v = { deadline: null, start: null }, bad = {}; let q = b.quote
      for (const r of b.rows) { const x = date(r.date); if (x === null) continue; if (v[r.is] !== null || bad[r.is]) { bad[r.is] = true; v[r.is] = null } else v[r.is] = x; q += ' / ' + r.quote }
      if (v.deadline && v.start) out.push({ term: b.term, start_date: v.start, deadline: v.deadline, quote: q })
    }
    return out
  }
  const h = C.headings.find((x) => Number(x.year) === year)
  if (!C.audience || !h) return out
  for (const e of [...new Set(C.closes.map((c) => c.entry))].sort((a, b) => a - b)) {
    const cs = C.closes.filter((c) => c.entry === e), c = cs[0], st = h.starts.filter((s) => s.term === c.term), ds = st.map((s) => date(s.date))
    if (cs.some((x) => x.date !== c.date || x.offset !== c.offset) || !ds.length || ds.some((x) => x === null || x !== ds[0]) || Number(ds[0].slice(0, 4)) !== year) continue
    const dl = date(`${c.date} ${year + c.offset}`)
    if (dl !== null) out.push({ term: c.term, start_date: ds[0], deadline: dl, quote: `${c.quote} / ${h.quote} / ${st[0].quote}` })
  }
  return out
}
