// Engine-AdmissionShadowPreview · proposed meaning-preserving text normalisation for proof checks (P0 brief §7). Isolated; not wired in.
// Compared against the production checks it would replace: security.gdam_printed_v1 (SQL, used by the D74 fee, English and intake writers) and
// printedOn in supabase/functions/coverage-sweep/d74-proof.ts (its TS port). Both fold ASCII white space, drop EVERY comma and lower-case.
// Principles: the stored evidence and its hash are never changed (this only builds comparison keys); a number keeps its meaning (a decimal comma
// is not a thousands separator); nothing is invented (no date, amount, qualification or year is ever produced here).

const ENTITIES: Record<string, string> = { nbsp: " ", amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", rsquo: "’", lsquo: "‘",
  rdquo: "”", ldquo: "“", ndash: "–", mdash: "—", thinsp: " ", ensp: " ", emsp: " ", hellip: "…", shy: "­" }

export function decodeEntities(s: string): string {
  return s.replace(/&(#x[0-9a-f]+|#[0-9]+|[a-z]+);/gi, (m, e: string) => {
    if (e[0] === "#") {
      const cp = e[1] === "x" || e[1] === "X" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10)
      return Number.isFinite(cp) && cp > 0 && cp <= 0x10ffff ? String.fromCodePoint(cp) : m
    }
    return ENTITIES[e.toLowerCase()] ?? m
  })
}

// Unicode space separators that pages use where a reader (or a person) types an ordinary space
const SPACE = /[   -   　]/g
const ZERO_WIDTH = /[​-‍⁠﻿­]/g
const DIGIT_GROUP_NONASCII = /(\d)[    ](?=\d{3}(?!\d))/g   // 38 905 with a thin or no-break space
const DIGIT_GROUP_COMMA = /(\d),(?=\d{3}(?!\d))/g                                  // 38,905 ; never 13,5 or 6,5

/** The comparison key: entities decoded, invisible characters removed, typographic variants unified, thousands separators removed only where
 *  they are thousands separators, other punctuation commas removed (as production does), white space folded, lower case. */
export function proofKey(s: string | null | undefined): string {
  let t = decodeEntities(String(s ?? "")).normalize("NFC")
  t = t.replace(ZERO_WIDTH, "")
  t = t.replace(DIGIT_GROUP_NONASCII, "$1").replace(DIGIT_GROUP_COMMA, "$1")
  t = t.replace(/(\d),(\d)/g, "$1\u0001$2")          // a decimal comma survives as a marker, so 13,5 never equals 135
  t = t.replace(/,/g, "")                              // punctuation commas, as production
  t = t.replace(/\u0001/g, ",")
  t = t.replace(SPACE, " ")
  t = t.replace(/[‘’‚‛′´`]/g, "'").replace(/[“”„‟″]/g, '"')
  t = t.replace(/[‐-―−]/g, "-")
  t = t.replace(/\s+/g, " ").trim()
  return t.toLowerCase()
}

/** Proposed replacement for printedOn / gdam_printed_v1: the words are printed on the page, by comparison key. */
export function printedOnV2(page: string | null | undefined, words: string | null | undefined): boolean {
  const w = proofKey(words)
  if (w === "") return false
  const p = proofKey(page), digit = /[0-9]/
  // a number is never found inside a larger number: "38905" is not printed in "138905" or "389050"
  for (let i = p.indexOf(w); i >= 0; i = p.indexOf(w, i + 1)) {
    const before = i > 0 ? p[i - 1] : "", after = p[i + w.length] ?? ""
    if (digit.test(w[0]) && digit.test(before)) continue
    if (digit.test(w[w.length - 1]) && digit.test(after)) continue
    return true
  }
  return false
}

/** Markup to text for comparison only: tags become boundaries, table cells become separated, scripts and styles are dropped. */
export function markupText(html: string): string {
  return decodeEntities(html.replace(/<(script|style)\b[\s\S]*?<\/\1>/gi, " ").replace(/<\/(td|th)>/gi, " | ").replace(/<br\s*\/?>|<\/(p|div|li|tr|h[1-6])>/gi, "\n")
    .replace(/<[^>]+>/g, "")).replace(SPACE, " ").replace(ZERO_WIDTH, "").replace(/[ \t]+/g, " ")   // as prepareText (s1584): Unicode spaces are spaces
}

export type Amount = { amount: string; currency: string | null; ambiguous: boolean; why?: string }
/** A printed amount as an exact decimal string (never a float). Ambiguous separators are reported, not guessed. The currency symbol table and
 *  the default currency for a bare "$" are configuration (passed in), never written here (RULE 0 item 7). */
export function parseAmount(raw: string, symbols: Record<string, string>, defaultCurrency: string | null = null): Amount | null {
  const t = decodeEntities(raw).replace(SPACE, " ").replace(ZERO_WIDTH, "")
  const keys = Object.keys(symbols).sort((a, b) => b.length - a.length).map((k) => k.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
  const sym = keys.length ? `(${keys.join("|")})?` : "()?"
  const m = t.match(new RegExp(`${sym}\\s?(\\d{1,3}(?:[,\u00a0\u2009\u202f. ]\\d{3})+(?:[.,]\\d{1,2})?|\\d+(?:[.,]\\d{1,2})?)(?!\\d)`, "i"))
  if (!m) return null
  const found = m[1] ? Object.keys(symbols).find((k) => k.toUpperCase() === m[1].toUpperCase()) : undefined
  const cur = found ? symbols[found] : defaultCurrency
  const bareDollar = found !== undefined && symbols[found] === "" // a configured bare symbol maps to "" = use the default
  const currency = bareDollar ? defaultCurrency : cur
  let n = m[2]
  const groups = n.match(/^\d{1,3}((?:[,\u00a0\u2009\u202f. ]\d{3})+)([.,]\d{1,2})?$/)
  if (groups) {
    const seps = new Set(groups[1].replace(/\d/g, "").split(""))
    const dec = groups[2] ? groups[2][0] : null
    if (seps.size > 1 || (dec && seps.has(dec))) return { amount: n, currency, ambiguous: true, why: "mixed separators" }
    const intPart = n.slice(0, n.length - (groups[2]?.length ?? 0)).replace(/[^\d]/g, "")
    n = intPart + (groups[2] ? "." + groups[2].slice(1) : "")
    if (seps.has(".") && !groups[2]) return { amount: n, currency, ambiguous: true, why: "dot as thousands separator" }
  } else if (/^\d+,\d{1,2}$/.test(n)) return { amount: n.replace(",", "."), currency, ambiguous: true, why: "decimal comma" }
  if (currency == null) return { amount: n, currency: null, ambiguous: true, why: "currency not printed and no default configured" }
  return { amount: n, currency, ambiguous: false }
}

const MONTHS = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
const MON = (w: string) => { const i = MONTHS.findIndex((m) => m.startsWith(w.toLowerCase().slice(0, 3))); return w.length >= 3 && i >= 0 && MONTHS[i].startsWith(w.toLowerCase().replace(/\.$/, "")) ? i + 1 : 0 }
export type ExactDate = { date: string } | { date: null; why: string }
/** An exact commencement date, or the reason there is none. A month without a day, a period name or a missing year never becomes a date.
 *  Numeric dates are read day-first (AU/NZ convention) and refused when the order is ambiguous unless dayFirst is true. */
export function parseExactDate(raw: string, dayFirst = true): ExactDate {
  const t = proofKey(raw)
  let m = t.match(/\b(\d{1,2})(?:st|nd|rd|th)? ([a-z]{3,9})\.? (\d{4})\b/)
  if (m && MON(m[2])) return valid(+m[3], MON(m[2]), +m[1])
  m = t.match(/\b([a-z]{3,9})\.? (\d{1,2})(?:st|nd|rd|th)? (\d{4})\b/)
  if (m && MON(m[1])) return valid(+m[3], MON(m[1]), +m[2])
  m = t.match(/\b(\d{4})-(\d{2})-(\d{2})\b/)
  if (m) return valid(+m[1], +m[2], +m[3])
  m = t.match(/\b(\d{1,2})\/(\d{1,2})\/(\d{4})\b/)
  if (m) {
    const a = +m[1], b = +m[2]
    if (a <= 12 && b <= 12 && a !== b && !dayFirst) return { date: null, why: "day and month order ambiguous" }
    return dayFirst ? valid(+m[3], b, a) : valid(+m[3], a, b)
  }
  if (/\b(\d{1,2})(?:st|nd|rd|th)? ([a-z]{3,9})\b/.test(t) && !/\b\d{4}\b/.test(t)) return { date: null, why: "day and month without a year" }
  if (/\b(semester|trimester|term|study period|research period|session|teaching period)\b/.test(t)) return { date: null, why: "academic period name, not a date" }
  if (MONTHS.some((x) => t.includes(x)) || /\b(jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec)\b/.test(t)) return { date: null, why: "month without a day" }
  return { date: null, why: "no date printed" }
}
function valid(y: number, mo: number, d: number): ExactDate {
  const dt = new Date(Date.UTC(y, mo - 1, d))
  if (mo < 1 || mo > 12 || dt.getUTCMonth() !== mo - 1 || dt.getUTCDate() !== d) return { date: null, why: "not a calendar date" }
  return { date: `${y}-${String(mo).padStart(2, "0")}-${String(d).padStart(2, "0")}` }
}

/** "2026-27" or "2026/27" is a financial or academic span, never the target year by itself. */
export function yearSpan(raw: string): { from: number; to: number } | null {
  const m = proofKey(raw).match(/\b(20\d{2}) ?[-/] ?(\d{2}|20\d{2})\b/)
  if (!m) return null
  const a = +m[1], b = m[2].length === 2 ? Math.floor(a / 100) * 100 + +m[2] : +m[2]
  return b === a + 1 ? { from: a, to: b } : null
}
