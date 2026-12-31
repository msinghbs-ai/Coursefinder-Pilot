// PR J (APPROVED BY NAME, Platform Admin 10 Dec 2026 15:33 AEDT, RULE 0): "Prove in container, promote in DB".
// The page-local D74 checks for fees and English, run at read time in the reader container against the stored copy it was given.
//   - Every rule comes from the job's proof snapshot (security.d74_proof_snapshot_v1, built from pipeline.reader_rules and the d74 settings when the job
//     is submitted). This file holds no university, address, pattern, word list, amount or year: only how each D74 check reads its rule.
//   - Each check mirrors one D74 SQL check (security.d74_fee_proofs_v2 / security.d74_english_proofs_v2 and the functions they call). The answer is a
//     map of check outcomes, not a verdict: the database orders them with its live checks in D74's own order (security.d74_*_proofs_from_candidates_v1).
//   - The rules are PostgreSQL regular expressions. pgRegex translates one exactly or answers null; a rule it cannot translate makes the row
//     PROOF_NOT_PORTABLE, and D74 judges that row itself. A rule is never approximated.
//   - The equivalence report (security.d74_proof_equivalence_report_v1) compares every outcome with D74 before the promoter may use them.
// Copied byte for byte into the reader container image with the other readers (cloudflare/reader-burst/container/Dockerfile).

export const D74_PROOF_VERSION = "d74-proof-v2"  // PR J part 2: intakes, closing dates, durations

export type ProofSnapshot = {
  v?: number; year?: number; rules_sha?: string; field_shas?: Record<string, string>  // ECB: security.d74_field_shas_v1, one fingerprint a field
  page_heading_chars?: number; calendar_editions?: number[]; year_context?: unknown[]
  domestic_view_patterns?: string[]; registrations?: Record<string, string[]>
  fees?: { allowed_periods?: string[]; basis_rx?: string | null; aud_rx?: string | null; foreign_rx?: string | null; year_sources?: string[]
           year_disclaimer_patterns?: string[]; amount_forms?: string[]; period_patterns?: string[] }
  english?: { year_sources?: string[]; tests_rx?: string | null; band_detail?: string | null; quote_len?: number[] | null; overall_range?: number[] | null
              exclude_rx?: string | null; non_academic_rx?: string | null; overall_rx?: string | null; minimum_rx?: string | null; sources?: string[] }
  ielts_block?: { groups?: string[]; conn?: string | null; skip_rx?: string | null; end_rx?: string | null
                  lead?: string | null; owner_rx?: string | null; every?: string[]; around?: string | null
                  above?: string | null; after?: string | null; list_score?: string | null; alias?: Record<string, string>; stated_stop?: string | null }  // s2336, each only where set: english.score_above_name_patterns, score_after_name_patterns, band_list_score_patterns, band_alias_words; s2354: stated_part_stop_words
  // around: english.score_around_name_patterns (s2310), only where set; universal English reader: english.score_lead_patterns, english.score_lead_owner_patterns, english.every_band_patterns
  // CF-247 s2310 English-OtherTestsInContainer: the tests besides IELTS that the university's english.tests names, with their block words and ranges; absent: no row is made
  english_tests?: TestBlockRules & { codes?: string[]; ranges?: Record<string, { overall?: number[] | null; band?: number[] | null }> }
  // PR J part 2: intakes (and closing dates), durations
  intakes?: { date_formats?: string[]; year_sources?: string[]; calendar?: Record<string, unknown> | null }
  // CF-247 s1996 Engine-IntakeScopedDeadline: present only where the university configures its application-round phrases
  deadline?: { due_phrases?: string[]; audience_markers?: string[] }
  duration?: { patterns?: string[]; unit_words?: string[] }
  // CF-247 s2033 Engine-DeliveryFieldReader: present only where the university sets a delivery pattern (all.delivery_*)
  delivery?: { patterns?: string[]; mode_words?: string[]; exclude?: string[] }
}

class NotPortable extends Error {}

// ---- PostgreSQL ARE to JavaScript ------------------------------------------------------------------------------------------------------------
// PostgreSQL (non newline-sensitive, the default for ~ and regexp_match): "." and [^...] match a newline, ^ and $ are the string's ends. So the
// JavaScript expression takes the "s" flag and never "m". Word edges: \m start, \M end, \y either, \Y neither. POSIX classes inside brackets.
const POSIX: Record<string, string> = { alpha: "A-Za-z", digit: "0-9", alnum: "A-Za-z0-9", upper: "A-Z", lower: "a-z", space: " \\t\\n\\r\\f\\v",
  punct: "!-\\/:-@\\[-`{-~", xdigit: "0-9A-Fa-f", word: "A-Za-z0-9_", blank: " \\t" }
const cache = new Map<string, RegExp | null>()
export function pgRegex(src: string | null | undefined, insensitive: boolean, global = false): RegExp | null {
  if (src == null) return null
  const key = `${insensitive ? "i" : "c"}${global ? "g" : ""}:${src}`
  if (cache.has(key)) { const r = cache.get(key)!; if (r) r.lastIndex = 0; return r }
  let out = "", i = 0, inClass = false, flags = insensitive ? "i" : ""
  try {
    let s = src
    const emb = /^\(\?([a-z]+)\)/.exec(s)
    if (emb) {  // embedded options: only i (case ignored) and c (case kept) translate exactly
      for (const f of emb[1]) { if (f === "i") flags = "i"; else if (f === "c") flags = ""; else throw new NotPortable(f) }
      s = s.slice(emb[0].length)
    }
    if (s.startsWith("***")) throw new NotPortable("director")
    while (i < s.length) {
      const ch = s[i]
      if (ch === "\\") {
        const n = s[i + 1]
        if (n === undefined) throw new NotPortable("trailing backslash")
        if (!inClass && n === "m") { out += "\\b(?=\\w)"; i += 2; continue }
        if (!inClass && n === "M") { out += "\\b(?<=\\w)"; i += 2; continue }
        if (!inClass && n === "y") { out += "\\b"; i += 2; continue }
        if (!inClass && n === "Y") { out += "\\B"; i += 2; continue }
        if (!inClass && n === "A") { out += "^"; i += 2; continue }
        if (!inClass && n === "Z") { out += "$"; i += 2; continue }
        if ("dDwWsS".includes(n)) { out += n === "s" ? (inClass ? " \\t\\n\\r\\f\\v" : "[ \\t\\n\\r\\f\\v]") : n === "S" ? (inClass ? (() => { throw new NotPortable("\\S in class") })() : "[^ \\t\\n\\r\\f\\v]") : "\\" + n; i += 2; continue }
        if (/[0-9]/.test(n) && !inClass) { out += "\\" + n; i += 2; continue }  // a back reference
        if (n === "b") { out += inClass ? "\\b" : "\\x08"; i += 2; continue }  // \b is a backspace in PostgreSQL, never a word edge
        if ("fnrtv".includes(n)) { out += "\\" + n; i += 2; continue }
        if (/[A-Za-z]/.test(n)) throw new NotPortable("escape \\" + n)
        out += "\\" + n; i += 2; continue  // an escaped punctuation character is itself
      }
      if (inClass) {
        if (ch === "[" && s[i + 1] === ":") {
          const end = s.indexOf(":]", i + 2)
          const name = end > 0 ? s.slice(i + 2, end) : ""
          if (!POSIX[name]) throw new NotPortable("class " + name)
          out += POSIX[name]; i = end + 2; continue
        }
        if (ch === "[" && (s[i + 1] === "." || s[i + 1] === "=")) throw new NotPortable("collating element")
        if (ch === "]") { inClass = false; out += "]"; i++; continue }
        out += ch === "/" ? "\\/" : ch; i++; continue
      }
      if (ch === "[") {
        inClass = true; out += "["; i++
        if (s[i] === "^") { out += "^"; i++ }
        if (s[i] === "]") { out += "\\]"; i++ }  // a leading "]" is a literal in PostgreSQL
        continue
      }
      if (ch === "(" && s[i + 1] === "?") {
        const k = s[i + 2]
        if (k === ":" || k === "=" || k === "!") { out += "(?" + k; i += 3; continue }
        if (k === "<" && (s[i + 3] === "=" || s[i + 3] === "!")) { out += "(?<" + s[i + 3]; i += 4; continue }
        throw new NotPortable("group (?" + k)
      }
      out += ch; i++
    }
    if (inClass) throw new NotPortable("open class")
    const r = new RegExp(out, flags + "s" + (global ? "g" : ""))
    cache.set(key, r); return r
  } catch {
    cache.set(key, null); return null
  }
}
function rx(src: string | null | undefined, insensitive: boolean): RegExp {
  const r = pgRegex(src, insensitive); if (!r) throw new NotPortable(String(src)); return r
}
const test = (src: string | null | undefined, text: string, insensitive: boolean) => src == null ? null : rx(src, insensitive).test(text)
function match(text: string, src: string, insensitive: boolean): string[] | null {
  const m = rx(src, insensitive).exec(text); return m ? [...m] : null
}
function matchAll(text: string, src: string, insensitive: boolean): string[][] {
  const r = pgRegex(src, insensitive, true); if (!r) throw new NotPortable(src)
  r.lastIndex = 0; const all: string[][] = []
  for (let m = r.exec(text); m; m = r.exec(text)) { all.push([...m]); if (m[0] === "") r.lastIndex++ }
  return all
}
const esc = (x: string) => x.replace(/[.^$*+?()[\]{}|\\]/g, "\\$&")

// ---- shared checks ---------------------------------------------------------------------------------------------------------------------------
// security.gdam_printed_v1(page, words): the words, commas removed and spaces folded, are printed in the page (case ignored)
const fold = (x: string) => x.replace(/,/g, "").replace(/[ \t\n\r\f\v]+/g, " ").toLowerCase()
export function printedOn(page: string | null | undefined, words: string | null | undefined): boolean {
  const w = String(words ?? "").trim()
  return w !== "" && fold(String(page ?? "")).includes(fold(w))
}
// security.d74_domestic_course_url_v2: a domestic view by the provider's (else the global) domestic page address patterns
export function domesticView(url: string | null | undefined, s: ProofSnapshot): boolean {
  const u = String(url ?? "").split("#")[0]
  return (s.domestic_view_patterns || []).some((x) => x.trim() !== "" && !!test(x, u, true))
}
// security.d74_mapping_year_context_v1 over the snapshot's entries
function yearContext(s: ProofSnapshot, year: number, url: string, printed: string): boolean {
  for (const x of (Array.isArray(s.year_context) ? s.year_context : []) as any[]) {
    if (!x || typeof x !== "object" || !String(x.re ?? "").includes("{year}")) continue
    const pattern = String(x.re).split("{year}").join(String(year))
    const target = x.source === "url" ? url : x.source === "text" || x.source === "page_label" ? printed : null
    if (target == null) continue
    if (x.source === "page_label" && (String(x.quote ?? "").trim() === "" || !printed.includes(String(x.quote).split("{year}").join(String(year))))) continue
    const r = pgRegex(pattern, /i/.test(String(x.flags ?? "")))
    if (r === null) { if (compiles(pattern)) throw new NotPortable(pattern); continue }  // a pattern PostgreSQL cannot compile proves nothing there either
    if (r.test(target)) return true
  }
  return false
}
function compiles(p: string): boolean { try { new RegExp(p); return true } catch { return false } }
// security.d74_year_source_v2: the first listed source that proves the year
// withJob false: security.d74_year_source_v1 (no reader job), where mapping_year_context proves nothing (English)
export function yearSource(s: ProofSnapshot, sources: string[] | undefined, year: number, quote: string | null, url: string | null, printed: string | null, withJob = true): string | null {
  const y = String(year), around = new RegExp(`(^|[^0-9])${y}([^0-9]|$)`, "s")
  for (const src of Array.isArray(sources) ? sources : []) {
    const ok = src === "quote" ? quote != null && around.test(quote)
      : src === "url_path" ? url != null && new RegExp(`/${y}([/?#]|$)`, "s").test(url)
      : src === "page_heading" ? printed != null && around.test(printed.slice(0, Math.max(1, Number(s.page_heading_chars) || 300)))
      : src === "calendar_edition" ? (s.calendar_editions || []).includes(year)
      : src === "mapping_year_context" ? withJob && url != null && printed != null && yearContext(s, year, url, printed)
      : false
    if (ok) return src
  }
  return null
}

// ---- fees: security.d74_fee_proofs_v2, page-local checks ------------------------------------------------------------------------------------
// security.fee_amount_forms_rx_v1: the printed forms of the amount (reader rule fees.amount_forms)
const trimScale = (a: string) => a.includes(".") ? a.replace(/0+$/, "").replace(/\.$/, "") : a
export function amountFormsRx(amount: string, forms: string[] | undefined): string | null {
  const SEP = "\u0001"
  const trimG = trimScale(amount).replace(/(?<![.][0-9]{0,20})([0-9])(?=(?:[0-9]{3})+(?![0-9]))/g, "$1" + SEP)
  const whole = amount.split(".")[0].replace(/^0+(?=[0-9])/, "")
  const wholeG = whole.replace(/([0-9])(?=(?:[0-9]{3})+(?![0-9]))/g, "$1" + SEP)
  const cents = amount.includes(".") ? (amount.split(".")[1] + "00").slice(0, 2) : "00"
  const parts = (Array.isArray(forms) ? forms : []).filter((f) => f.includes("{trim}") || f.includes("{whole}"))
    .map((f) => esc(f.split("{trim}").join(trimG).split("{whole}").join(wholeG).split("{cents2}").join(cents)).split(SEP).join("[   ]?"))
  return parts.length ? `(?:${parts.join("|")})(?![0-9.])` : null
}
const ANNUAL = ["annual", "year", "per_year", "indicative_annual", "current indicative annual international tuition"]  // s1967: first_year is its own family
const TOTAL = ["total", "course", "total_indicative"]
export function basisFamily(b: string | null | undefined): string | null {
  const x = String(b ?? "").trim().toLowerCase()
  return ANNUAL.includes(x) ? "annual" : TOTAL.includes(x) ? "total" : x === "" ? null : x
}
// security.d74_fee_period_proved_v1: an entry "period=pattern" of fees.period_patterns matches the quote or the period quote
// s1967 (S3-Release-QA #3218 F8): a dash is a dash and a space a space, whichever character the page prints ("first\u2013year"). Twin: security.d74_plain_marks_v1
const plainMarks = (t: string) => t.replace(/[\u2010-\u2015\u2212]/g, "-").replace(/[\u00A0\u2007\u2009\u202F]/g, " ")
function periodProved(s: ProofSnapshot, period: string, quote: string | null, periodQuote: string | null): boolean {
  const v = period.trim().toLowerCase(), text = plainMarks(`${quote ?? ""} ${periodQuote ?? ""}`)
  if (v === "") return false
  for (const x of s.fees?.period_patterns || []) {
    const at = x.indexOf("=")
    if (at < 1 || x.slice(0, at).trim().toLowerCase() !== v || x.slice(at + 1).trim() === "") continue
    const p = `\\m(${x.slice(at + 1)})\\M`, r = pgRegex(p, true)
    if (r === null) { if (compiles(x.slice(at + 1))) throw new NotPortable(p); continue }
    if (r.test(text)) return true
  }
  return false
}

// s1967 Engine-FirstYearFeeBasis step 1, twin of security.d74_fee_other_period_v1: the quote or period quote prints the wording of a period outside
// the annual family (an entry "period=pattern" of fees.period_patterns: the snapshot carries the university's entries beside the platform's)
export function otherPeriodWording(s: ProofSnapshot, quote: string | null, periodQuote: string | null): boolean {
  const text = plainMarks(`${quote ?? ""} ${periodQuote ?? ""}`)
  for (const x of s.fees?.period_patterns || []) {
    const at = x.indexOf("=")
    if (at < 1 || x.slice(at + 1).trim() === "") continue
    if (basisFamily(x.slice(0, at).trim().toLowerCase()) === "annual") continue
    const p = `\\m(${x.slice(at + 1)})\\M`, r = pgRegex(p, true)
    if (r === null) { if (compiles(x.slice(at + 1))) throw new NotPortable(p); continue }
    if (r.test(text)) return true
  }
  return false
}

// s1967 (S3-Release-QA #3291 F10), twin of security.d74_period_quote_owned_v1: the period words belong to this fee's own amount, not to another
// amount on the page. They are inside the quote; or before it, with no amount and no sentence end between, and not closing an earlier amount's clause;
// or after it in the same clause, with no amount of their own. Anything else is unproved. Positions are the same in both folded texts.
const CLAUSE_END = /\u0001|[.!?](?= |\u0001|$)|[;:|]/, SENTENCE_END = /[.!?](?= |\u0001|$)|;/
// s1967 (SS-Programme-Control #3317, #3323, F12 rows): a label on an earlier line is this fee's own only as a heading. A label line that is a table row
// (it prints a cell separator "|") may be another row's label ("Arts | Fees per year" above "Science | ... A$30,000"); ownership is unclear, so it
// proves nothing (fail closed). Twin: the same test in security.d74_period_quote_owned_v1
function peerRow(marked: string, ps: number, pe: number, _qs: number, gap: string): boolean {
  if (!gap.includes("\u0001")) return false
  const line = marked.slice(0, ps).replace(/^[^]*\u0001/, "") + marked.slice(ps, pe) + marked.slice(pe).replace(/\u0001[^]*$/, "")
  return line.includes("|")
}
export function periodQuoteOwned(page: string | null | undefined, quote: string | null, periodQuote: string | null, audRx: string | null | undefined): boolean {
  const marked = String(page ?? "").replace(/,/g, "").replace(/[ \t\r\f\v]*\n[ \t\n\r\f\v]*/g, "\u0001").replace(/[ \t\r\f\v]+/g, " ").toLowerCase()
  const flat = marked.replace(/\u0001/g, " "), q = fold(String(quote ?? "").trim()), p = fold(String(periodQuote ?? "").trim())
  if (q === "" || p === "") return false
  const amount = rx((audRx ? "(" + audRx + ")[0-9]|" : "") + "[$] ?[0-9]|(^|[^0-9a-z])[0-9]{5,}([^0-9a-z]|$)|(^|[^0-9])[0-9]{1,3} [0-9]{3}([^0-9]|$)", true)
  const has = (t: string) => amount.test(t), W = 200  // fixed: the reader's own label window (periodByLabel)
  for (let qs = flat.indexOf(q), n = 0; qs >= 0 && n < 50; qs = flat.indexOf(q, qs + 1), n++) {  // fixed: bound on repeats of one quote
    const qe = qs + q.length
    for (let ps = flat.indexOf(p, Math.max(0, qs - W - p.length)); ps >= 0 && ps <= qe + W; ps = flat.indexOf(p, ps + 1)) {
      const pe = ps + p.length
      if (pe > qs && ps < qe) return true
      if (pe <= qs) {
        const gap = marked.slice(pe, qs), head = marked.slice(Math.max(0, ps - W), ps).split(new RegExp(CLAUSE_END.source, "g")).at(-1) ?? ""
        if (!has(gap) && !SENTENCE_END.test(gap) && !has(head) && !peerRow(marked, ps, pe, qs, gap)) return true
      } else {
        const gap = marked.slice(qe, ps), tail = marked.slice(pe, pe + W).split(new RegExp(CLAUSE_END.source + "|[)]"))[0]
        if (!has(gap) && !CLAUSE_END.test(gap) && !has(tail)) return true
      }
    }
  }
  return false
}

export type FeeChecks = { field: "fees"; portable: boolean; why?: string; amount: string | null; quote: string | null; period: string; year_source: string | null
  checks: { domestic_view: boolean; international_view: boolean; target_year: boolean; year_disclaimer: boolean; quote_on_page: boolean; aud_value: boolean
            period_allowed: boolean; basis_proved: boolean }; quote_start: number | null }
export function feeChecks(fields: any, printed: string | null, url: string | null, year: number, s: ProofSnapshot): FeeChecks | null {
  const fee = fields?.fee
  if (!fee || typeof fee !== "object" || Array.isArray(fee)) return null
  const quote: string | null = fee.quote == null ? null : String(fee.quote)
  const amtText = fee.amount == null ? "" : String(fee.amount)
  const amount = /^[0-9]{1,9}([.][0-9]{1,2})?$/.test(amtText) ? amtText : null
  const period = String(fee.period ?? fields?.fee_period ?? "")
  const pq: string | null = fee.period_quote == null ? null : String(fee.period_quote)
  const f = s.fees || {}
  const base = { field: "fees" as const, amount, quote, period, quote_start: printed && quote ? fold(printed).indexOf(fold(quote)) : null }
  try {
    // s1959 F, mirror of security.d74_quote_other_year_only_v1 in security.d74_fee_proofs_v2: a fee quote that prints a year, but not the target year,
    // never proves the target year from another source
    const otherYearOnly = quote != null && /(^|[^0-9])20[0-9]{2}([^0-9]|$)/s.test(quote) && !new RegExp(`(^|[^0-9])${year}([^0-9]|$)`, "s").test(quote)
    const ys = otherYearOnly ? null : yearSource(s, f.year_sources, year, quote, url, printed)
    const disclaimer = (f.year_disclaimer_patterns || []).some((dx) => !!test(dx.split("{year}").join(String(year)), printed ?? "", true))
    const qNoComma = (quote ?? "").replace(/,/g, "")
    const forms = amount ? amountFormsRx(amount, f.amount_forms) : null
    const foreign = f.foreign_rx != null && quote != null && !!test(f.foreign_rx, quote, true)
    const aud = amount != null && Number(amount) > 0 && !foreign && f.aud_rx != null && forms != null && quote != null && !!test(f.aud_rx + forms, qNoComma, true)
    const fam = basisFamily(period)
    const basis = fam === "annual"
      ? !otherPeriodWording(s, quote, pq)  // s1967 step 1: an annual reading of another period's wording is unproved
        && ((quote != null && f.basis_rx != null && !!test(f.basis_rx, quote, true)) || (pq != null && f.basis_rx != null && !!test(f.basis_rx, pq, true) && printedOn(printed, pq) && periodQuoteOwned(printed, quote, pq, f.aud_rx)))  // #3291 F12: this fee's own words here too
      // s1967 (#3218 F2, F3; #3291 F10): a period quote proves the period only when it belongs to this fee's own amount on the page and the fee's own quote does not name a yearly fee
      : periodProved(s, period, quote, pq != null && printedOn(printed, pq) && periodQuoteOwned(printed, quote, pq, f.aud_rx) && !(quote != null && f.basis_rx != null && !!test(f.basis_rx, quote, true)) ? pq : null)
    return { ...base, portable: true, year_source: ys,
      checks: { domestic_view: domesticView(url, s), international_view: fields?.international_view === true,
                target_year: String(fee.year ?? "") === String(year) && ys !== null, year_disclaimer: disclaimer,
                quote_on_page: printed != null && printedOn(printed, quote), aud_value: aud,
                period_allowed: (f.allowed_periods || []).includes(period), basis_proved: basis } }
  } catch (e) {
    return { ...base, portable: false, why: String((e as Error).message).slice(0, 200), year_source: null,
      checks: { domestic_view: false, international_view: false, target_year: false, year_disclaimer: false, quote_on_page: false, aud_value: false, period_allowed: false, basis_proved: false } }
  }
}

// ---- English: security.ielts_named_block_v1 and security.d74_english_proofs_v2, page-local checks -----------------------------------------
// D74 fixes (11 Dec 2026, approved by name 07:10): a band score may end a sentence ("no band less than 6.0."), as security.ielts_named_block_v2
const B = "([4-9](?:[.][05])?)(?!\\.?[0-9])", COMP = "(listening|reading|writing|speaking)", CNC = "(?:listening|reading|writing|speaking)"
const SKILLS = CNC.slice(3, -1).split("|")
const SKILL_TALK = "\\m(listening|reading|writing|speaking|band|component|section|sub-?test|skill)s?\\M"  // words about the skills in a statement
// Engine-EnglishBandPhrases: a value followed by "in <band>" belongs to the bands named there, never to every band
const NOT_SUBSET = "(?!\\s+(?:in|for)\\s+(?:the\\s+)?" + CNC + ")"
const num = (x: string) => Number(x)
// Engine-EnglishBandPhrases, window fence (S3-Release-QA 10:19 B2 to B5; COORD-S1 10:41): after the block's own minimum, the rest of its window is read
// up to the first clean boundary of another test: a test name that is not inside an open bracket on its line and that prints a score in the same
// sentence. A test only mentioned ("rather than PTE", "PTE is not accepted") is no boundary. A band named before that boundary holds an every-band
// value; so does the block's own test named again after it with a band (re-entry). Structure only: no word list.
// CF-247 s2336 English-SpeakingWord: "speaking" inside "English-speaking" (any hyphen) names no band. Its first letter is put aside for the reading (one character for one, so every
// position stays) and put back in the quote; twin of security.english_speakers_masked_v1 and security.english_speakers_shown_v1
export const maskSpeakers = (x: string) => x.replace(/((?:[Ee]nglish|ENGLISH)[-\u2010-\u2013])s(peaking)/g, "$1\ue000$2").replace(/((?:[Ee]nglish|ENGLISH)[-\u2010-\u2013])S(peaking|PEAKING)/g, "$1\ue001$2")
export const showSpeakers = (x: string) => x.replace(/\ue000/g, "s").replace(/\ue001/g, "S")
// CF-247 s2336 English-ComponentAliasWords: another word for a band (english.band_alias_words, word to band) beside a band score reads as the band; twin of security.english_band_aliases_v1.
// Only beside a score: the same word anywhere else on the page stays what it is
export function bandAliases(x: string, alias: Record<string, string> | null | undefined): string {
  for (const w of Object.keys(alias ?? {}).sort((a, b) => (a < b ? -1 : a > b ? 1 : 0))) {
    const band = alias![w]
    const before = pgRegex("\\m(?:" + w + ")\\M(?=\\s*(?:bands?|scores?|sections?|components?|sub-?tests?|skills?)?\\s*(?:[:=-]|of|at\\s+least|minimum)?\\s*[0-9]{1,3}(?:[.][05])?(?!\\.?[0-9]))", true, true)
    const behind = pgRegex("([0-9]\\s+(?:in|for)\\s+(?:the\\s+)?)(?:" + w + ")\\M", true, true)
    if (!before || !behind) throw new NotPortable(w)
    before.lastIndex = 0; behind.lastIndex = 0
    x = x.replace(before, band).replace(behind, "$1" + band)
  }
  return x
}
export function laterBandHolds(after: string, endRx: string | null, self: string, insensitive = false): boolean {  // CF-247 s2310: the other tests read their end names in any case
  const band = "\\m" + COMP + "\\M"
  after = maskSpeakers(after)  // CF-247 s2336
  let boundary = after.length
  if (endRx != null) {
    const r = pgRegex(endRx, insensitive, true); if (!r) throw new NotPortable(endRx)
    r.lastIndex = 0
    for (let m = r.exec(after); m; m = r.exec(after)) {
      const name = m[1] ?? m[0], idx = m.index + m[0].indexOf(name)
      // digit fence (S3-Release-QA 11:19 D1 to D10): inside a round or square bracket opened anywhere earlier in the window, a test name is only mentioned
      const pre = after.slice(0, idx), cnt = (c: string) => pre.split(c).length - 1
      const open = cnt("(") > cnt(")") || cnt("[") > cnt("]")
      // the test's own score straight after its name, in the same sentence: capitalised qualifiers ("Academic", "iBT"), an optional "overall ... score",
      // then a two- or three-digit score or a band; a year, a footnote, a count or a bracket after the name is not a score
      let sent = after.slice(idx + name.length); const e = sent.search(/\n|[.](?:\s|$)/); if (e >= 0) sent = sent.slice(0, e)
      if (!open && SCORE_AFTER_NAME.test(sent)) { boundary = idx; break }
      if (m[0] === "") r.lastIndex++
    }
  }
  if (test(band, after.slice(0, boundary), true)) return true
  if (boundary >= after.length) return false
  const post = after.slice(boundary), re = pgRegex("\\m" + self + "\\M", false); if (!re) throw new NotPortable(self)
  const k = post.search(re)
  return k >= 0 && test(band, post.slice(k), true) === true
}
// score shape (S3-Release-QA 13:19 S1 to S4, S10; 14:19 H1 to H6): the score ends its sentence or clause, or leads straight into the test's own terms
// ("with", "overall", "minimum", a band name, optionally after a comma or an opening bracket); anything else after the number ("12 months", "58 applicants",
// "10–90", "58 is not", "58 per cent", "58 and 59", "58 in 2027", "58/90", "58 (applicants", "58, not") is no score: no inference
export const SCORE_AFTER_NAME = /^(?:\s+(?:[A-Z][A-Za-z]*|i[A-Z]+))*(?:\s+overall(?:\s+band)?(?:\s+(?:minimum|min[.]?))?(?:\s+(?:band\s+)?score)?(?:\s+(?:of|is))?)?\s*:?\s*(?:[0-9]{2,3}|[0-9][.][05])(?![0-9.])(?=\s*(?:$|[.;]|(?:[,(]\s*)?(?:with|overall|minimum|min|[Ll]istening|[Rr]eading|[Ww]riting|[Ss]peaking)(?![A-Za-z])))/

// s2192 (COORD-S1 release 227 §2, Untether-Core; S1-UniAdmit 06:01 P0): one statement that prints two or more different overall scores for its test (a
// table row with one column per audience or level, "Overall minimum: 6.0 ... Overall minimum: 6.5") says nothing about which one is the course's. The
// statement is held (AMBIGUOUS_OVERALL) and no proof is recorded: a gap, never the first column. The scores are counted in the forms the reader takes an
// overall from: a score after "overall" first; only when there is none, a score before it. The same score printed twice ("7.0" and "7") is one score.
// Structure only: no word list, page, test score or university.
const OVERALL_AFTER = "overall(?:\\s+band)?(?:\\s+(?:minimum|min[.]?))?(?:\\s+(?:band\\s+)?score)?(?:\\s+(?:of|is))?\\s*:?\\s*" + B
export function overallScores(statement: string | null | undefined): number[] {
  const q = String(statement ?? "")
  let hits = matchAll(q, OVERALL_AFTER, true)
  if (!hits.length) hits = matchAll(q, B + "\\s*(?:[(]\\s*)?overall", true)
  return [...new Set(hits.map((x) => num(x[1])))]
}
export const ambiguousOverall = (statement: string | null | undefined) => overallScores(statement).length > 1

// CF-247 s2343 English-ScoreOnNextLine (COORD-S1 release 582 section 7): the scores printed one below the other under a test's name; text begins at the name. Null: not this form.
// Twin of security.english_stacked_scores_v1, statement for statement. Structure only: no value, no list of a university's words
const STACK_TAIL = "(?:\\s+(?:band|score|requirement|required|minimum))*\\s*:?"
export function stackedScores(text: string, score: string, next: string | null, nextInsensitive: boolean, needsOverall: boolean, alias: Record<string, string> | null):
  { complete: boolean; overall: number | null; vals: Record<string, number>; quote: string } | null {
  const own = text.slice(0, 500).split("\n")  // fixed: the words that follow the name (one block)
  if (test("[0-9]|\\m(?:overall|listening|reading|writing|speaking)\\M", own[0], true)) return null
  const lines = alias == null ? own : bandAliases(text.slice(0, 500), alias).split("\n"), trim = (x: string) => x.replace(pgRegex("^\\s+|\\s+$", false, true)!, "")
  let i = 1, last = -1, pend: string | null = null, overall: number | null = null, twice = false, broken = false, skilled = false
  const vals: Record<string, number> = {}, empty = () => Object.keys(vals).length === 0
  while (i < lines.length) {
    const x = trim(lines[i]); let what: string | null = null, m: string[] | null
    if (x === "") { i++; continue }
    if (pend !== null) {
      m = match(x, "^" + score + "$", false)
      if (!m) { broken = true; break }
      what = pend; pend = null
    } else {
      m = match(x, "^(?:minimum\\s+)?(?:(overall)|" + COMP + ")" + STACK_TAIL + "$", true)
      if (m) { pend = (m[1] ?? m[2]).toLowerCase(); skilled = skilled || pend !== "overall"; i++; continue }
      m = match(x, "^(?:minimum\\s+)?(?:(overall)|" + COMP + ")" + STACK_TAIL + "\\s*" + score + "$", true)
      if (m) { what = (m[1] ?? m[2]).toLowerCase(); m = ["", m[3]] }
      else if (overall === null && empty()) { m = match(x, "^" + score + "$", false); if (m) what = "overall" }
      else if (overall !== null && empty() && test("^(?:with\\s+)?(?:" + COMP + "\\s*:?\\s*" + score + "\\s*(?:[;,]\\s*(?:and\\s+)?|\\mand\\s+|$)){4}$", x, true)) {
        for (const y of matchAll(x, COMP + "\\s*:?\\s*" + score, true)) {
          if (y[1].toLowerCase() in vals) twice = true
          vals[y[1].toLowerCase()] = num(y[2])
        }
        last = i; i++; continue
      }
      if (what === null) break
    }
    if (what === "overall") { if (overall !== null) twice = true; else overall = num(m![1]) }
    else { if (what! in vals) twice = true; vals[what!] = num(m![1]) }
    last = i; i++
  }
  if ((!skilled && empty()) || last < 0) return null
  // the same test named with a score again before the next test's name (a second scale, a second audience): held
  let after = lines.slice(last + 1).join("\n")
  const cut = next == null ? null : match(after, next, nextInsensitive)
  if (cut && after.includes(cut[1] ?? cut[0])) after = after.slice(0, after.indexOf(cut[1] ?? cut[0]))
  if (test("\\n\\s*(?:minimum\\s+)?(?:overall|" + COMP + ")" + STACK_TAIL + "\\s*(?:" + score + ")?\\s*\\n", "\n" + after + "\n", true)) twice = true
  return { complete: !twice && !broken && pend === null && (overall !== null || !needsOverall) && Object.keys(vals).length === 4, overall, vals,
    quote: own.slice(0, last + 1).join("\n").replace(pgRegex("\\s+$", false, true)!, "") }
}
// CF-247 s2354 English-OverallWithStatedParts: may this statement stand with the skills it names and no others? One to three skills, each named one with its own score; no every-skill value and
// no skill named further on before the next test (more); none of the university's stop words; and no number but the overall score and those skills' own, so a range, a second scale or a second column holds.
// Twin: security.english_stated_parts_ok_v1
export function statedPartsOk(words: string, overall: number | null, vals: Record<string, number>, stop: string | null, more: boolean): boolean {
  const n = Object.keys(vals).length
  if (stop == null || overall == null || more || n < 1 || n > 3) return false
  if (matchAll(words, "\\m" + COMP + "\\M", true).some((x) => !(x[1].toLowerCase() in vals)) || test("\\m" + stop + "\\M", words, true)) return false
  const numbers = matchAll(words, "([0-9]+(?:[.][0-9]+)?)", false).map((x) => Number(x[1])), own = Object.values(vals)
  return numbers.length <= 1 + n && numbers.every((x) => x === overall || own.includes(x))
}
// S1-Acceptance, 31 Dec 2026 16:52: do the words behind a statement, up to the next test's name, ask for more than it says? Near (the block's window): a stop word, or a score that stands alone. Anywhere up to the
// next test's name (rest): a word for a skill's score beside a number, on one line. Twin: security.english_more_asked_v1
const SCORE_TALK = "\\m(band|component|section|sub-?score|score|sub-?test|skill)s?\\M"
export function moreAsked(near: string, rest: string, stop: string, score: string, loose: string): boolean {
  return test("\\m" + stop + "\\M", near, true) === true || test(loose, near, false) === true
    || test(SCORE_TALK + "[^0-9\\n]{0,40}" + score + "|" + score + "[^0-9\\n]{0,40}" + SCORE_TALK, rest, true) === true
}
export type StatedSeen = { overall?: number | null; vals?: Record<string, number>; quote?: string; words: boolean; ok?: boolean }
// the statement of a page that stands with some skills only, or null: another one with another overall score, other skills or words about the skills leaves it in doubt; a bare repeat of
// the same overall score does not. Twin: security.english_stated_parts_pick_v1
export function statedPartsPick(seen: StatedSeen[]): Record<string, unknown> | null {
  const f = seen.find((x) => x.ok === true)
  if (!f) return null
  const key = (x: StatedSeen) => JSON.stringify([x.overall, Object.entries(x.vals ?? {}).sort(([a], [b]) => (a < b ? -1 : 1))])
  if (seen.some((z) => !(z.ok === true && key(z) === key(f)) && !(z.words === false && z.overall === f.overall))) return null
  return { complete: true, stated_only: true, overall: f.overall, lowest: Math.min(...Object.values(f.vals!)), quote: f.quote, ...f.vals }
}

export function ieltsNamedBlock(text: string | null | undefined, s: ProofSnapshot): Record<string, unknown> | null {
  const g = s.ielts_block || {}, groups = g.groups || [], conn = g.conn ?? null, skip = g.skip_rx ?? null, endRx = g.end_rx ?? null
  const lead = g.lead ?? null, owner = g.owner_rx ?? null  // universal English reader: english.score_lead_patterns, english.score_lead_owner_patterns
  const above = g.above ?? null, afterName = g.after ?? null, listScore = g.list_score ?? null, alias = g.alias ?? null  // CF-247 s2336
  const stop = g.stated_stop ?? null, seen: StatedSeen[] = []  // CF-247 s2354: absent unless english.stated_part_stop_words is set
  const rest = maskSpeakers(String(text ?? "")); let at = 0, partial: Record<string, unknown> | null = null
  for (;;) {
    const j = rest.indexOf("IELTS", at)
    if (j < 0) break
    at = j + 1
    let win = rest.substr(j, 400)
    const full = win
    if (skip != null && test("^IELTS[- ]?" + skip, win, true)) continue
    // CF-247 s2343 English-ScoreOnNextLine: the scores printed one below the other under the name; a block of this form is taken whole or holds the page's reading
    const st = stackedScores(rest.slice(j), B, endRx, false, true, alias)
    if (st) {
      const low = Math.min(...Object.values(st.vals)), o = st.overall, quote = showSpeakers(st.quote)
      if (st.complete && o !== null && o >= 4 && o <= 9 && low >= 4 && low <= o) return { complete: true, overall: o, lowest: low, quote, ...st.vals }
      return { complete: false, reason: "IELTS_BLOCK_INCOMPLETE", overall: o, quote, named: st.vals }
    }
    const lines = win.split("\n"); win = lines[0]
    // CF-247 s2336 English-ScoreForms: a table row of five scores under a line that names the overall score and each of the four skills once, in the header's own order. Structure only
    const row = match(lines[0], "^IELTS[^0-9]{0,60}" + B + "\\s+" + B + "\\s+" + B + "\\s+" + B + "\\s+" + B + "\\s*$", false)
    const head = row ? match(rest.slice(Math.max(0, j - 300), j), "\n([^\n]*[^ \t\n\r\f\v][^\n]*)\n[^A-Za-z0-9]*$", false) : null
    if (row && head && !test("[0-9]", head[1], false)) {
      const cols = matchAll(head[1], "\\m(overall|listening|reading|writing|speaking)\\M", true).map((x) => x[1].toLowerCase())
      if (cols.length === 5 && new Set(cols).size === 5) {
        const v: Record<string, number> = {}
        cols.forEach((c, i) => { v[c] = num(row[i + 1]) })
        const { overall: o, ...bands } = v, low = Math.min(...Object.values(bands))
        if (o >= 4 && o <= 9 && low >= 4 && low <= o) return { complete: true, overall: o, lowest: low, quote: showSpeakers(head[0].slice(1) + lines[0]).replace(/^[ ]+|[ ]+$/g, ""), ...bands }
      }
    }
    let nextLine = 1  // Engine-EnglishBandPhrases (QA3/QA12): the first line the block did not take
    if (test("^IELTS\\s+(?:Academic\\s+)?(?:Overall|Listening|Reading|Writing|Speaking)(?:\\s+(?:band|score))?\\s*:?\\s*" + B + "\\s*$", lines[0], true)) {
      let i = 1
      while (i <= lines.length - 2 && test("^\\s*(?:IELTS\\s+)?(?:Academic\\s+)?(?:Overall|Listening|Reading|Writing|Speaking)(?:\\s+(?:band|score))?\\s*:?\\s*" + B + "\\s*$", lines[i], true)) {
        win += "\n" + lines[i]; i++
      }
      nextLine = i
    }
    let m = endRx == null ? null : match(win.slice(5), endRx, false)
    if (m) { const k = win.slice(5).indexOf(m[1]); win = win.slice(0, 5 + k) }
    // CF-247 s2336 English-ListBehindSemicolon: a skill with its score behind the semicolon continues the list ("overall 6.5; reading 6; writing 6"); any other semicolon ends the block.
    // In a list that goes on this way each skill needs its own score: no every-band value fills one (fail closed)
    let listed = false
    for (let k = win.indexOf(";"); k >= 0; ) {
      if (!test("^;\\s*(?:and\\s+)?" + CNC + "\\s*(?:band|score)?\\s*:?\\s*" + B, win.slice(k), true)) { win = win.slice(0, k); break }
      listed = true; k = win.indexOf(";", k + 1)
    }
    m = match(win, "^(.*?[.])\\s+[A-Z]", false)
    if (m) win = m[1]
    // the same line after the cut, up to the next test: a band given its own score there is not covered by this block's every-band value
    // window fence: everything after the block's own minimum, to the end of the text (B7, S3-Release-QA 11:19; COORD-S1 11:41): a band named past the
    // 400-character window, before the next clean boundary of another test, holds the every-band value too (fail closed)
    const windowRest = rest.slice(j + win.length)
    let tail = full.split("\n")[0].slice(win.length), tailEnded = false
    if (endRx != null) { const tm = match(tail, endRx, false); if (tm) { tail = tail.slice(0, tail.indexOf(tm[1])); tailEnded = true } }
    // Engine-EnglishBandPhrases (QA3/QA12): the one line straight after the block, up to the next test, continues it; a band scored there holds an
    // every-band value (fail closed). Only that line: no wider search. Not when the block's own line already reached another test.
    while (nextLine < lines.length && !/\S/.test(lines[nextLine])) nextLine++  // a line with no words is not a line of the page
    let cont = !tailEnded && nextLine < lines.length ? lines[nextLine] : "", contEnded = false
    if (endRx != null) { const cm = match(cont, endRx, false); if (cm) { cont = cont.slice(0, cont.indexOf(cm[1])); contEnded = true } }
    // QA 07:19 (E1 to E10, N10): the rest of this window after that line, up to the next test, is a fence: a band scored there holds too
    let after = !tailEnded && !contEnded && nextLine < lines.length ? lines.slice(nextLine + 1).join("\n") : ""
    if (endRx != null) { const rm = match(after, endRx, false); if (rm) after = after.slice(0, after.indexOf(rm[1])) }
    win = win.replace(/^[ ]+|[ ]+$/g, "")
    const shown = win  // CF-247 s2336: the quote is the page's own words
    if (alias != null) { win = bandAliases(win, alias); tail = bandAliases(tail, alias); cont = bandAliases(cont, alias); after = bandAliases(after, alias) }
    let uniform: number | null = null
    const vals: Record<string, number> = {}
    m = match(win, "overall(?:\\s+band)?(?:\\s+(?:minimum|min[.]?))?(?:\\s+(?:band\\s+)?score)?(?:\\s+(?:of|is))?\\s*:?\\s*" + B, true)
    if (!m) m = match(win, B + "\\s*(?:[(]\\s*)?overall", true)
    if (!m) m = match(win, "^IELTS(?:\\s*[(]?(?:Academic)[)]?)?\\s*:?\\s*(?:of\\s*)?" + B + "\\s*(?:[(,;]|$|\\s+with|\\s+and|\\s+overall)", true)
    // universal English reader (APPROVED BY NAME, Platform Admin 10 Dec 2026 23:08 AEDT): no overall after the name, so the score printed just before it on
    // its line, in a form english.score_lead_patterns names, unless what precedes that score owns it (english.score_lead_owner_patterns)
    let leadTxt: string | null = null
    // CF-247 s2336 English-ScoreForms: the words between the name and its overall score, in a form of english.score_after_name_patterns; it starts at the name
    if (!m && afterName != null) {
      const x = match(win, "^IELTS" + afterName.split("{n}").join("(?<![0-9.])" + B), true)
      if (x) m = [x[0], x.slice(2).find((y) => y != null) as string]
    }
    // CF-247 s2336 English-ScoreLineAbove: the line above holds a score and nothing else, and the words before the name on its own line are a form of english.score_above_name_patterns
    if (!m && above != null) {
      const x = match(rest.slice(Math.max(0, j - 160), j), "\n[ \t]*(" + B + "[ \t\r]*\n\\s*" + above + "\\s*)$", true)  // fixed: the line above and the words before the label
      if (x) { leadTxt = x[1]; m = [x[1], x[2]] }
    }
    // CF-247 s2310 (release 492 §3): no overall after the name, so a form of english.score_around_name_patterns whose words stand on both sides of it on one line; {n} is the
    // score. The form must begin before the name and end after it. No row: nothing here changes
    if (!m && g.around != null) {
      const before = rest.slice(Math.max(0, j - 120), j), line = before.slice(before.lastIndexOf("\n") + 1), ctx = line + win  // fixed: the words before the label (one line)
      const re = pgRegex(g.around.split("{n}").join("(?<![0-9.])" + B), true, true); if (!re) throw new NotPortable(g.around)
      re.lastIndex = 0
      for (let x = re.exec(ctx); x; x = re.exec(ctx)) {
        if (x.index < line.length && x.index + x[0].length > line.length) { leadTxt = line.slice(x.index); m = [x[0], x.slice(2).find((y) => y != null) as string]; break }  // group 1 is the whole list of forms, as for the lead form
        if (x[0] === "") re.lastIndex++
      }
    }
    if (!m && lead != null && owner != null) {
      let pre = rest.slice(Math.max(0, j - 120), j)  // fixed: the words before the label (one line)
      const nl = pre.lastIndexOf("\n")
      if (nl >= 0) pre = pre.slice(nl + 1)
      const lm = match(pre, lead.split("{n}").join("(?<![0-9.])" + B) + "$", true)
      if (lm && !test(owner + "$", pre.slice(0, pre.length - lm[1].length), true)) {
        leadTxt = lm[1]
        m = [lm[0], lm.slice(2).find((x) => x != null) as string]
      }
    }
    // CF-247 s2354: a statement that names a skill and no overall score leaves the page's other statement in doubt
    if (!m && stop != null && test("\\m" + COMP + "\\M", win, true) && test("[0-9]", win, false)) seen.push({ words: true })
    if (!m) continue
    const overall = num(m[1])
    // s2192: two different overall scores in the block's own statement hold the page's English read (fail closed): no later statement is taken instead
    if (ambiguousOverall(win)) return { complete: false, reason: "AMBIGUOUS_OVERALL", overall: null, quote: showSpeakers((leadTxt ?? "") + shown), scores: overallScores(win) }
    m = match(win, "(?:no\\s+(?:individual\\s+)?(?:band|sub-?score|component|section|skill|sub-?test)(?:\\s+score)?s?\\s+(?:less|lower|below)(?:\\s+than)?|with\\s+no\\s+band(?:\\s+score)?\\s+below|\\m(?:each|all)\\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?:\\s+(?:score|at|of|minimum|at\\s+least))*\\s*:?)\\s*" + B + NOT_SUBSET, true)
    if (!m) m = match(win, B + "\\s+in\\s+(?:each|all|every)(?:\\s+(?:four|4))?\\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?!\\s+of)", true)
    // the forms named by the reader rule english.every_band_patterns ({n} is the score); no row: the forms above only
    if (!m) for (const p of g.every || []) { m = match(win, p.split("{n}").join(B + NOT_SUBSET), true); if (m) break }
    if (m) uniform = num(m[1])
    const said = uniform != null  // CF-247 s2354
    if (conn != null) for (const gp of groups) {
      for (const mm of matchAll(win, gp.split("{n}").join(B) + "(" + CNC + "(?:" + conn + CNC + ")+)", true)) {
        for (const c of matchAll(mm[2], COMP, true)) vals[c[1].toLowerCase()] = num(mm[1])
      }
    }
    for (const mm of matchAll(win, B + "\\s+in\\s+the\\s+" + COMP + "\\s+(?:component|band|section|sub-?test|skill)", true)) vals[mm[2].toLowerCase()] = num(mm[1])
    for (const mm of matchAll(win, B + "\\s+(?:in|for)\\s+(?:the\\s+)?" + COMP, true)) if (!(mm[2].toLowerCase() in vals)) vals[mm[2].toLowerCase()] = num(mm[1])
    if (conn != null) for (const mm of matchAll(win, "(?<![0-9]\\s)\\m(" + CNC + "(?:" + conn + CNC + ")+)\\s*(?:bands?|scores?|sections?)?\\s*(?:[:=-]|of|at\\s+least|minimum)?\\s*" + B + NOT_SUBSET, true)) {
      const last = mm.length - 1
      for (const c of matchAll(mm[1], COMP, true)) if (!(c[1].toLowerCase() in vals)) vals[c[1].toLowerCase()] = num(mm[last])
    }
    for (const mm of matchAll(win, "\\m" + COMP + "\\s*(?:band|score|section)?\\s*(?:[:=-]|of|at\\s+least|minimum)?\\s*" + B + NOT_SUBSET, true)) {
      if (!(mm[1].toLowerCase() in vals)) vals[mm[1].toLowerCase()] = num(mm[2])
    }
    // CF-247 s2336 English-ScoreForms: skills named before their score with the words of english.band_list_score_patterns between ("Writing and Reading no band less than 7.0"). The
    // score is theirs alone, so it is no every-band value
    if (listScore != null) for (const mm of matchAll(win, "\\m(" + CNC + (conn != null ? "(?:" + conn + CNC + ")*" : "") + ")\\s+" + listScore + "\\s*" + B + NOT_SUBSET, true)) {
      for (const c of matchAll(mm[1], COMP, true)) if (!(c[1].toLowerCase() in vals)) vals[c[1].toLowerCase()] = num(mm[mm.length - 1])
      uniform = null
    }
    // an every-band value fills a band only when the block gives no other band its own words: a band named with no score read for it holds the block
    // (all four named with one value is the every-band rule spelt out); a band scored on the same line after the block holds it too
    const named = new Set(matchAll(win, "\\m" + COMP + "\\M", true).map((x) => x[1].toLowerCase())), unread = [...named].filter((k) => !(k in vals))
    if (unread.length && !(named.size === 4 && Object.keys(vals).length === 0)) uniform = null
    const laterBand = "\\m" + COMP + "[^0-9]{0,30}" + B + "|" + B + "\\s+(?:in|for)\\s+(?:the\\s+)?" + COMP
    // fail closed (COORD 08:21): the line straight after the block naming any band holds the every-band value, whatever the wording of its score
    const bandOnLine = "\\m" + COMP + "\\M[^\\n]*" + B + "|" + B + "[^\\n]*\\m" + COMP + "\\M"  // a band and a band score on one line, in any wording
    // SR-7 (S2-Reader #3094, S3-Release-QA 09:19): a band named anywhere later in the same test, on the block's own line or below, before the next
    // test, holds it too, with or without a score ("Additional requirements apply for Writing.")
    const bandWord = "\\m" + COMP + "\\M"
    if (test(laterBand, tail, true) || test(bandWord, tail, true) || test(bandWord, cont, true) || test(bandOnLine, after, true) || test(bandWord, after, true)) uniform = null
    if (listed) uniform = null  // CF-247 s2336: a list behind a semicolon
    if (laterBandHolds(bandAliases(windowRest, alias), endRx, "IELTS")) uniform = null  // window fence (QA 10:19 B2 to B5)
    // CF-247 s2336 English-ComponentAliasWords, fail closed: a score in the block that is not the overall, not the every-band value and not a named skill's belongs to words the reader
    // does not know ("with written 7.0 and no band less than 6.5"): the page's reading is held, and no later statement is taken instead
    if (uniform != null && matchAll((leadTxt ?? "") + win, "(?<![0-9.])[4-9][.][05](?![0-9])", false).length > 2 + Object.keys(vals).length)
      return { complete: false, reason: "IELTS_BLOCK_INCOMPLETE", overall, quote: showSpeakers((leadTxt ?? "") + shown), named: vals }
    if (uniform != null) for (const k of ["listening", "reading", "writing", "speaking"]) if (!(k in vals)) vals[k] = uniform
    if (stop != null) {  // CF-247 s2354 English-OverallWithStatedParts
      const own = bandAliases(windowRest, alias), next = endRx == null ? null : match(own, endRx, false)
      const until = next ? own.slice(0, own.indexOf(next[1])) : own
      const more = said || moreAsked([tail, cont, after].join("\n"), until, stop, B, "(?<![0-9.])[4-9][.][05](?![0-9])") || test(bandWord, tail, true) || test(bandWord, cont, true) || test(bandWord, after, true) || laterBandHolds(until, endRx, "IELTS")
      seen.push({ overall, vals: { ...vals }, quote: showSpeakers((leadTxt ?? "") + shown), words: test(SKILL_TALK, win, true) === true,
        ok: statedPartsOk((leadTxt ?? "") + win, overall, vals, stop, more === true) })
    }
    if (Object.keys(vals).length === 4) {
      const lowest = Math.min(...Object.values(vals))
      if (overall >= 4 && overall <= 9 && lowest >= 4 && lowest <= overall) return { complete: true, overall, lowest, quote: showSpeakers((leadTxt ?? "") + shown), ...vals }
    } else if (partial === null && test(SKILL_TALK, win, true)) {
      partial = { complete: false, reason: "IELTS_BLOCK_INCOMPLETE", overall, quote: showSpeakers((leadTxt ?? "") + shown), named: vals }
    }
  }
  return statedPartsPick(seen) ?? partial  // CF-247 s2354
}
// CF-247 s2310 English-OtherTestsInContainer (approved by COORD-S1, release 488 §5 (c)): the first complete named PTE, TOEFL iBT or OET score block of a page, the twin of
// security.english_test_named_block_v2, statement for statement. A band takes a value only from words naming it, or from a rule the block states for every band; no default is ever
// copied. OET has no overall score, so its four bands alone make it complete. Every word comes from the snapshot's rules; no test name, score or university is written here.
const TN = "([0-9]{1,3}(?:[.][05])?)(?!\\.?[0-9])"
export type TestBlockRules = { labels?: Record<string, string | null>; end_rx?: string | null; skip_rx?: string | null; lead?: string | null; owner_rx?: string | null; conn?: string | null
  every?: string[]; groups?: string[]; no_overall?: string[]; alias?: Record<string, string>; stated_stop?: string | null }  // only where set: alias, english.band_alias_words (s2336); stated_stop, english.stated_part_stop_words (s2354)
export function testNamedBlock(text: string | null | undefined, code: string, g: TestBlockRules): Record<string, unknown> | null {
  const lab = g.labels?.[code] ?? null
  if (lab == null) return null
  const t = maskSpeakers(String(text ?? "")), nxt = g.end_rx ?? null, conn = g.conn ?? null, lead = g.lead ?? null, owner = g.owner_rx ?? null
  const stop = g.stated_stop ?? null, seen: StatedSeen[] = []  // CF-247 s2354: absent unless english.stated_part_stop_words is set
  const label = pgRegex(lab, true, true); if (!label) throw new NotPortable(lab)
  const cutAt = (x: string) => { if (nxt == null) return -1; const m = rx(nxt, true).exec(x); return m ? m.index : -1 }
  let start = 0, partial: Record<string, unknown> | null = null
  for (;;) {
    label.lastIndex = start
    const lm0 = label.exec(t)
    if (!lm0) break
    const pos = lm0.index, len = lm0[0].length
    start = pos + len
    const full = t.substr(pos, 500)  // fixed: the words that follow the label (one block)
    let win = full
    if (g.skip_rx != null && test("^\\s+" + g.skip_rx + "\\M", win.slice(len), true)) continue
    // CF-247 s2343 English-ScoreOnNextLine: as for IELTS; a test with no overall score needs its four skills once
    const st = stackedScores(t.slice(pos), TN, nxt, true, !(g.no_overall || []).includes(code), g.alias ?? null)
    if (st) {
      const quote = showSpeakers(st.quote)
      return st.complete ? { test: code, complete: true, overall: st.overall, quote, ...st.vals, start: pos } : { test: code, complete: false, overall: st.overall, quote, named: st.vals }
    }
    // the block ends at the next test, the end of its line, or a semicolon
    let cut = cutAt(win.slice(len))
    if (cut >= 0) win = win.slice(0, len + cut)
    if (win.includes("\n")) win = win.slice(0, win.indexOf("\n"))
    if (win.includes(";")) win = win.slice(0, win.indexOf(";"))
    // what follows the block on its line, the next line with words and the rest of the window, each up to the next test
    let cont = full.slice(win.length)
    const windowRest = t.slice(pos + win.length)
    let tail = cont.split("\n")[0]
    cont = cont.replace(/^[^\n]*(\n[ \t\n\r\f\v]*)?/, "")
    let next = cont.split("\n")[0], after = cont.includes("\n") ? cont.slice(cont.indexOf("\n") + 1) : ""
    cut = cutAt(tail); if (cut >= 0) { tail = tail.slice(0, cut); next = ""; after = "" }
    cut = cutAt(next); if (cut >= 0) { next = next.slice(0, cut); after = "" }
    cut = cutAt(after); if (cut >= 0) after = after.slice(0, cut)
    const untrimmed = win
    win = win.replace(/^[ ]+|[ ]+$/g, "")
    const shown = win  // CF-247 s2336: the quote is the page's own words
    if (g.alias != null) { win = bandAliases(win, g.alias); tail = bandAliases(tail, g.alias); next = bandAliases(next, g.alias); after = bandAliases(after, g.alias) }
    let overall: number | null = null, uniform: number | null = null, leadTxt: string | null = null
    const vals: Record<string, number> = {}
    let m = match(win, "(?:overall|total)(?:\\s+(?:band|score))?(?:\\s+score)?(?:\\s+(?:of|is))?\\s*:?\\s*" + TN, true)
    if (!m) m = match(win, TN + "\\s*(?:[(]\\s*)?(?:overall|total)", true)
    if (!m) m = match(win.slice(len), "^\\s*(?:[(]?Academic[)]?)?\\s*[:-]?\\s*(?:(?:a\\s+)?minimum(?:\\s+score)?(?:\\s+of)?\\s*)?" + TN + "(?!\\s+(?:for|in)\\s)", true)
    // no overall after the name: the score printed just before it on its line, in a form the rule names, unless what precedes that score owns it
    if (!m && lead != null && owner != null) {
      let pre = t.slice(Math.max(0, pos - 120), pos)  // fixed: the words before the label (one line)
      const nl = pre.lastIndexOf("\n")
      if (nl >= 0) pre = pre.slice(nl + 1)
      const lm = match(pre, lead.split("{n}").join("(?<![0-9.])" + TN) + "$", true)
      if (lm && !test(owner + "$", pre.slice(0, pre.length - lm[1].length), true)) { leadTxt = lm[1]; m = [lm[0], lm.slice(2).find((x) => x != null) as string] }
    }
    if (m) overall = num(m[1])
    const set = (k: string, v: string) => { const c = k.toLowerCase(); if (!(c in vals)) vals[c] = num(v) }
    if (conn != null) for (const gp of g.groups || []) for (const mm of matchAll(win, gp.split("{n}").join(TN) + "(" + CNC + "(?:" + conn + CNC + ")+)", true)) {
      for (const c of matchAll(mm[2], COMP, true)) vals[c[1].toLowerCase()] = num(mm[1])
    }
    for (const mm of matchAll(win, TN + "\\s+(?:for|in)\\s+(?:the\\s+)?" + COMP, true)) set(mm[2], mm[1])
    if (conn != null) for (const mm of matchAll(win, "(?<![0-9]\\s)\\m(" + CNC + "(?:" + conn + CNC + ")+)\\s*(?:bands?|scores?|sections?)?\\s*(?:[:=-]|of|at\\s+least|minimum)?\\s*" + TN + NOT_SUBSET, true)) {
      for (const c of matchAll(mm[1], COMP, true)) set(c[1], mm[mm.length - 1])
    }
    for (const mm of matchAll(win, "\\m" + COMP + "(?:\\s+(?:band|score|section|component))?\\s*(?:[:=-]|of|at\\s+least|minimum)?\\s*" + TN + NOT_SUBSET, true)) set(mm[1], mm[2])
    // a rule stated for every band
    m = match(win, "(?:no\\s+(?:individual\\s+)?(?:band|section|component|skill|sub-?score|score|communicative\\s+skill)s?(?:\\s+score)?\\s+(?:less|lower|below)(?:\\s+than)?|\\m(?:each|all|every)\\s+(?:of\\s+the\\s+)?(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\\s+skills?)(?:\\s+(?:score|of|at|minimum|at\\s+least))*\\s*:?)\\s*" + TN + NOT_SUBSET, true)
    if (!m) m = match(win, TN + "\\s+in\\s+(?:each|all|every)(?:\\s+(?:four|4))?\\s+(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\\s+skills?)(?!\\s+of)", true)
    if (!m) for (const p of g.every || []) { m = match(win, p.split("{n}").join(TN + NOT_SUBSET), true); if (m) break }
    if (m) uniform = num(m[1])
    const said = uniform != null  // CF-247 s2354
    const named = new Set(matchAll(win, "\\m" + COMP + "\\M", true).map((x) => x[1].toLowerCase())), unread = [...named].filter((k) => !(k in vals))
    if (unread.length && !(named.size === 4 && Object.keys(vals).length === 0)) uniform = null
    // fail closed, as for IELTS: any band named on the rest of the line, on the next line or later in the window holds the every-band value
    const word = "\\m" + COMP + "\\M"
    if (test(word, tail, true) || test(word, next, true) || test(word, after, true)
      || test("\\m" + COMP + "[^0-9]{0,30}" + TN + "|" + TN + "\\s+(?:in|for)\\s+(?:the\\s+)?" + COMP, tail, true)
      || laterBandHolds(bandAliases(windowRest, g.alias), nxt, code, true)) uniform = null
    if (uniform != null) for (const k of SKILLS) if (!(k in vals)) vals[k] = uniform
    const n = Object.keys(vals).length, quote = showSpeakers((leadTxt ?? "") + shown)
    if (stop != null) {  // CF-247 s2354 English-OverallWithStatedParts, as security.english_test_named_block_v2 since #2755
      const own = bandAliases(windowRest, g.alias), at = cutAt(own), until = at >= 0 ? own.slice(0, at) : own
      const more = said || test(word, tail, true) || test(word, next, true) || test(word, after, true) || laterBandHolds(until, nxt, code, true)
        || moreAsked([tail, next, after].join("\n"), until, stop, TN, "(?<![0-9.,$])[0-9]{2,3}(?![0-9.,])")
      seen.push({ overall, vals: { ...vals }, quote, words: overall == null || n > 0 || test(word, win, true) === true, ok: statedPartsOk((leadTxt ?? "") + " " + win.slice(len), overall, vals, stop, more === true) })
    }
    if (n === 4 && (overall != null || (g.no_overall || []).includes(code))) return { test: code, complete: true, overall, quote, ...vals, start: pos + (untrimmed.length - untrimmed.trimStart().length) }
    if (partial === null && (overall != null || n > 0)) partial = { test: code, complete: false, overall, quote, named: vals }
  }
  const some = statedPartsPick(seen)  // CF-247 s2354
  return some ? { test: code, ...some } : partial
}
const numberRx = (n: number) => { const t = String(n); return t.replace(".", "[.]") + (Number.isInteger(n) ? "([.]0)?" : "") }

export type EnglishChecks = { field: "english"; portable: boolean; why?: string; source: string | null; quote: string | null; overall: number | null; minimum_band: number | null
  components: Record<string, number> | null; year_source: string | null
  checks: { domestic_view: boolean; international_view: boolean; year_not_required: boolean; reporting_year: boolean; source_allowed: boolean; block_incomplete: boolean
            quote_len: boolean; quote_on_page: boolean; excluded: boolean; band_range: boolean; overall_proved: boolean; minimum_proved: boolean; bands_differ: boolean
            ambiguous_overall?: boolean }; quote_start: number | null }
export function englishChecks(fields: any, printed: string | null, url: string | null, year: number, s: ProofSnapshot): EnglishChecks | null {
  const e = s.english || {}
  const empty = { domestic_view: false, international_view: false, year_not_required: false, reporting_year: false, source_allowed: false, block_incomplete: false,
    quote_len: false, quote_on_page: false, excluded: false, band_range: false, overall_proved: false, minimum_proved: false, bands_differ: false }
  try {
    const block = ieltsNamedBlock(printed, s) as any
    const ie = fields?.ielts
    const readerOk = ie && typeof ie === "object" && !Array.isArray(ie) && /^[0-9]([.][05])?$/.test(String(ie.overall ?? "")) && /^[0-9]([.][05])?$/.test(String(ie.lowest_band ?? ""))
      && !Object.values(ie.bands || {}).some((x) => Number(x) !== Number(ie.lowest_band))  // mixed bands are never written as the lowest one
    // s2192: a block held AMBIGUOUS_OVERALL, or a reader quote with two different overall scores, is never proved from the reader's single value
    const ambiguous = block?.reason === "AMBIGUOUS_OVERALL" || (!!readerOk && ambiguousOverall(ie.quote == null ? null : String(ie.quote)))
    const source = ambiguous ? "incomplete" : block?.complete === true ? "block" : readerOk ? "reader" : (block != null || (ie && typeof ie === "object" && !Array.isArray(ie))) ? "incomplete" : null
    if (source === null) return null
    const quote: string | null = source === "block" ? String(block.quote) : source === "reader" ? (ie.quote == null ? null : String(ie.quote))
      : ambiguous && block?.reason !== "AMBIGUOUS_OVERALL" ? (ie?.quote ?? null) : (block?.quote ?? ie?.quote ?? null)
    const overall = source === "block" ? Number(block.overall) : source === "reader" ? Number(ie.overall) : null
    const minimum = source === "block" ? Number(block.lowest) : source === "reader" ? Number(ie.lowest_band) : null
    const components = source === "block" ? Object.fromEntries(SKILLS.filter((k) => block[k] != null).map((k) => [k, block[k]]))  // CF-247 s2354: a skill the page does not state is no key
      : source === "reader" ? { listening: minimum!, reading: minimum!, writing: minimum!, speaking: minimum! } : null
    const notRequired = (e.year_sources || []).includes("not_required")
    const ys = notRequired ? null : yearSource(s, e.year_sources, year, quote, url, printed, false)
    const q = quote ?? "", ql = e.quote_len, or = e.overall_range
    const inRange = !!or && overall != null && minimum != null && overall >= Number(or[0]) && overall <= Number(or[1]) && minimum >= Number(or[0]) && minimum <= overall
    const overallOk = source === "reader"
      ? quote != null && overall != null && e.tests_rx != null && !!test(e.tests_rx, q, true) && !(e.non_academic_rx != null && !!test(e.non_academic_rx, q, true))
        && e.overall_rx != null && !!test(e.overall_rx.split("{n}").join(numberRx(overall)), q, true)
      : true
    const minimumOk = source === "reader" ? quote != null && minimum != null && e.minimum_rx != null && !!test(e.minimum_rx.split("{n}").join(numberRx(minimum)), q, true) : true
    return { field: "english", portable: true, source, quote, overall, minimum_band: minimum, components, year_source: ys,
      quote_start: printed && quote ? fold(printed).indexOf(fold(quote)) : null,
      checks: { domestic_view: domesticView(url, s), international_view: fields?.international_view === true, year_not_required: notRequired,
                reporting_year: notRequired || ys !== null, source_allowed: (e.sources || []).includes("course_page") && ["lowest_only", "per_band"].includes(String(e.band_detail ?? "")),
                block_incomplete: source === "incomplete", quote_len: !!ql && q.length >= Number(ql[0]) && q.length <= Number(ql[1]),
                quote_on_page: printed != null && printedOn(printed, quote), excluded: quote != null && e.exclude_rx != null && !!test(e.exclude_rx, quote, true),
                band_range: inRange, overall_proved: overallOk, minimum_proved: minimumOk,
                bands_differ: e.band_detail === "lowest_only" && components != null && new Set(Object.values(components).map(Number)).size > 1,
                ambiguous_overall: ambiguous } }
  } catch (err) {
    return { field: "english", portable: false, why: String((err as Error).message).slice(0, 200), source: null, quote: null, overall: null, minimum_band: null,
      components: null, year_source: null, quote_start: null, checks: empty }
  }
}

// CF-247 s2310: one row for each test the page prints a score for, with the page checks of security.d74_english_test_proofs_v1; the binding, the copy's hash and an already
// filled value stay the database's checks, as for IELTS
export type EnglishTestChecks = { field: "english_tests"; portable: boolean; why?: string; rows: { ordinal: number; fact: Record<string, unknown>; checks: Record<string, boolean> }[]; checks: Record<string, boolean> }
export function englishTestChecks(fields: any, printed: string | null, url: string | null, year: number, s: ProofSnapshot): EnglishTestChecks | null {
  const g = s.english_tests, e = s.english || {}
  if (!g || !(g.codes || []).length) return null
  try {
    const notRequired = (e.year_sources || []).includes("not_required"), ql = e.quote_len
    const inside = (x: number, r: number[] | null | undefined) => !!r && x >= Number(r[0]) && x <= Number(r[1])
    const rows = (g.codes || []).map((code, i) => ({ code, ordinal: i + 1, b: testNamedBlock(printed, code, g) as any })).filter((x) => x.b !== null).map(({ code, ordinal, b }) => {
      const quote = String(b.quote ?? ""), rg = g.ranges?.[code] ?? {}, noOverall = (g.no_overall || []).includes(code)
      const components: Record<string, number> | null = b.complete === true ? Object.fromEntries(SKILLS.filter((k) => b[k] != null).map((k) => [k, b[k]])) : null  // CF-247 s2354: a skill the page does not state is no key
      const bands = components ? Object.values(components) : []
      const ys = notRequired ? null : yearSource(s, e.year_sources, year, quote, url, printed, false)
      return { ordinal, fact: { test: code, overall: b.overall ?? null, components, quote, quote_start: printed ? fold(printed).indexOf(fold(quote)) : null, year_source: ys },
        checks: { reporting_year: notRequired || ys !== null, block_incomplete: b.complete !== true,
          quote_len: !!ql && quote.length >= Number(ql[0]) && quote.length <= Number(ql[1]), quote_on_page: printed != null && printedOn(printed, quote),
          excluded: e.exclude_rx != null && !!test(e.exclude_rx, quote, true),
          band_range: !!rg.band && bands.every((x) => inside(x, rg.band)) && (noOverall || (b.overall != null && inside(Number(b.overall), rg.overall))),
          bands_differ: e.band_detail === "lowest_only" && new Set(bands).size > 1 } }
    })
    return { field: "english_tests", portable: true, rows, checks: { domestic_view: domesticView(url, s), international_view: fields?.international_view === true, year_not_required: notRequired,
      source_allowed: (e.sources || []).includes("course_page") && ["lowest_only", "per_band"].includes(String(e.band_detail ?? "")) } }
  } catch (err) {
    return { field: "english_tests", portable: false, why: String((err as Error).message).slice(0, 200), rows: [], checks: {} }
  }
}

// ---- PR J part 2: intakes, closing dates and durations ---------------------------------------------------------------------------------------
// PostgreSQL to_char for a date, for the formats the reader rule intakes.date_formats may hold: YYYY, MM, DD, Month, Mon, MON, Day, Dy, each optionally
// after FM (fill mode: no padding); other characters print as themselves. A format with any other letter pattern is not translated (NotPortable).
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
export function toChar(isoDate: string, fmt: string): string {
  const m = /^([0-9]{4})-([0-9]{2})-([0-9]{2})$/.exec(isoDate)
  if (!m) throw new NotPortable("date " + isoDate)
  const y = Number(m[1]), mo = Number(m[2]), d = Number(m[3]), dow = new Date(Date.UTC(y, mo - 1, d)).getUTCDay()
  let out = "", i = 0
  while (i < fmt.length) {
    let fm = false
    if (fmt.startsWith("FM", i)) { fm = true; i += 2 }
    const rest = fmt.slice(i)
    const tok = ["YYYY", "Month", "MONTH", "month", "Mon", "MON", "mon", "Day", "DAY", "day", "Dy", "DY", "dy", "MM", "DD"].find((t) => rest.startsWith(t))
    if (tok) {
      const pad = (x: string, n: number) => fm ? x : x.padEnd(n, " ")
      const num = (v: number, n: number) => fm ? String(v) : String(v).padStart(n, "0")
      out += tok === "YYYY" ? String(y).padStart(4, "0") : tok === "MM" ? num(mo, 2) : tok === "DD" ? num(d, 2)
        : tok === "Month" ? pad(MONTHS[mo - 1], 9) : tok === "MONTH" ? pad(MONTHS[mo - 1].toUpperCase(), 9) : tok === "month" ? pad(MONTHS[mo - 1].toLowerCase(), 9)
        : tok === "Mon" ? MONTHS[mo - 1].slice(0, 3) : tok === "MON" ? MONTHS[mo - 1].slice(0, 3).toUpperCase() : tok === "mon" ? MONTHS[mo - 1].slice(0, 3).toLowerCase()
        : tok === "Day" ? pad(DAYS[dow], 9) : tok === "DAY" ? pad(DAYS[dow].toUpperCase(), 9) : tok === "day" ? pad(DAYS[dow].toLowerCase(), 9)
        : tok === "Dy" ? DAYS[dow].slice(0, 3) : tok === "DY" ? DAYS[dow].slice(0, 3).toUpperCase() : DAYS[dow].slice(0, 3).toLowerCase()
      i += tok.length; continue
    }
    if (/[A-Za-z]/.test(fmt[i] ?? "")) throw new NotPortable("to_char " + fmt)
    if (fmt[i] === '"' || fmt[i] === "\\") throw new NotPortable("to_char quoting " + fmt)
    if (fm) throw new NotPortable("FM before " + fmt.slice(i))
    out += fmt[i]; i++
  }
  return out
}
const validDate = (x: unknown) => { const t = String(x ?? ""); if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(t)) return null; const dt = new Date(t + "T00:00:00Z"); return isNaN(dt.getTime()) || dt.toISOString().slice(0, 10) !== t ? null : t }
// a start or closing date printed in the quote in one of the formats; withYearSource: a start printed without its year passes when another listed source proves the year
function dateInQuote(s: ProofSnapshot, date: string, quote: string | null, year: number, url: string | null, printed: string | null, withYearSource: boolean): boolean {
  const fmts = Array.isArray(s.intakes?.date_formats) ? s.intakes!.date_formats! : []
  if (fmts.some((f) => printedOn(quote, toChar(date, f)))) return true
  if (!withYearSource) return false
  // s1959 F, mirror of security.d74_quote_other_year_only_v1 in security.d74_intake_proofs_v1: a quote that prints a year, but not the target
  // year, never borrows the target year from another source
  if (quote != null && /(^|[^0-9])20[0-9]{2}([^0-9]|$)/s.test(quote) && !new RegExp(`(^|[^0-9])${year}([^0-9]|$)`, "s").test(quote)) return false
  const sources = (s.intakes?.year_sources || []).filter((x) => x !== "quote")
  if (yearSource(s, sources, year, quote, url, printed) === null) return false
  return fmts.some((f) => printedOn(quote, toChar(date, f.replace(/[ \t\n\r\f\v,]*YYYY/g, "").replace(/^ +| +$/g, ""))))
}
// security.d74_calendar_intakes_v1: the page's intakes when one is of the year; else the mapping's calendar defaults; else the page's intakes
function calendarIntakes(cal: any, year: number, fields: any): any[] {
  const intakes = Array.isArray(fields?.intakes) ? fields.intakes : null
  if (intakes && intakes.some((i: any) => String(i?.year ?? "") === String(year))) return intakes
  if (cal && String(cal.default_intakes ?? "") === "true" && cal.periods && typeof cal.periods === "object" && !Array.isArray(cal.periods)) {
    return Object.entries(cal.periods as Record<string, unknown>).map(([k, v]) => ({ k, v: validDate(v) })).filter((x) => x.v && Number(x.v.slice(0, 4)) === year)
      .sort((a, b) => a.v! < b.v! ? -1 : a.v! > b.v! ? 1 : a.k < b.k ? -1 : a.k > b.k ? 1 : 0)
      .map((x) => ({ kind: "calendar_default", period: x.k, date: x.v, year, campus: "", quote: cal.quotes?.[x.k] ?? null,
                     evidence_id: cal.evidence?.[x.k]?.id ?? cal.evidence_id ?? null, year_basis: "calendar" }))
  }
  return intakes || []
}
export function intakeChecks(fields: any, printed: string | null, url: string | null, year: number, s: ProofSnapshot) {
  try {
    const facts = calendarIntakes(s.intakes?.calendar ?? null, year, fields)
    if (!facts.length) return null
    const rows = facts.map((f: any, k: number) => {
      const date = validDate(f?.date), quote = f?.quote == null ? null : String(f.quote)
      return { ordinal: k + 1, fact: f, checks: {
        read_date: date !== null,
        target_year: date !== null && Number(date.slice(0, 4)) === year && String(f?.year ?? "") === String(year),
        quote_on_page: printed != null && printedOn(printed, quote),
        date_in_quote: date !== null && dateInQuote(s, date, quote, year, url, printed, true) } }
    })
    return { field: "intakes" as const, portable: true, rows, checks: { domestic_view: domesticView(url, s), international_view: fields?.international_view === true } }
  } catch (e) {
    return { field: "intakes" as const, portable: false, why: String((e as Error).message).slice(0, 200), rows: [], checks: {} }
  }
}
export function deadlineChecks(fields: any, printed: string | null, url: string | null, year: number, s: ProofSnapshot) {
  const cd = fields?.closing_date
  if (!cd || typeof cd !== "object" || Array.isArray(cd)) return null
  try {
    const date = validDate(cd.date), quote = cd.quote == null ? null : String(cd.quote)
    return { field: "deadline" as const, portable: true, date, quote, checks: { domestic_view: domesticView(url, s), international_view: fields?.international_view === true,
      read_date: date !== null, quote_on_page: printed != null && printedOn(printed, quote), date_in_quote: date !== null && dateInQuote(s, date, quote, year, url, printed, false) } }
  } catch (e) {
    return { field: "deadline" as const, portable: false, why: String((e as Error).message).slice(0, 200), date: null, quote: null, checks: {} }
  }
}
// CF-247 s1996 Engine-IntakeScopedDeadline (Platform Admin approval, PC #3471): every application-round clause that names its own intake, read as one
// row: "<label> (<intake month> [year] [word]) [qualifier] <due phrase>[:] <day> <month> <year>". The intake year must be printed exactly once, before
// the label, between the label and the brackets or inside them; a clause with no intake year, or two different ones, is not read. A qualifier between
// the brackets and the due phrase (an audience such as a domestic fee type) is kept only when it matches the university's audience markers. The due
// phrases and the markers are reader rules (security.d74_proof_snapshot_v1 'deadline'); the month names are the calendar's own. A deadline is never
// chosen by the nearest start: the row carries its intake, and D74 binds it to that intake only (security.d74_deadline_proofs_from_candidates_v1).
const SD_MONTH_FULL = "January|February|March|April|May|June|July|August|September|October|November|December"
const SD_MONTH_ANY = SD_MONTH_FULL + "|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept|Sep|Oct|Nov|Dec"
const SD_MONTH_NO: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 }
export function scopedDeadlineRows(printed: string | null, url: string | null, year: number, s: ProofSnapshot) {
  const due = (s.deadline?.due_phrases || []).map((p) => pgRegex(p, true)).filter((r): r is RegExp => r !== null)
  if (!due.length || printed == null) return []
  const ok = (s.deadline?.audience_markers || []).map((p) => pgRegex(p, true)).filter((r): r is RegExp => r !== null)
  const re = new RegExp(`(?:(20[0-9]{2})[ \\t]+)?([A-Za-z][A-Za-z\\- ]{0,30}?)(?:[ \\t]+(20[0-9]{2}))?[ \\t]*\\([ \\t]*(${SD_MONTH_ANY})\\.?(?:[ \\t]+(20[0-9]{2}))?(?:[ \\t]+[A-Za-z]+)?[ \\t]*\\)` +
    `([^\\n()]{0,80}?)(?:${due.map((r) => r.source).join("|")})[ \\t]*:?[ \\t]*([0-9]{1,2})[ \\t]+(${SD_MONTH_FULL})[ \\t]+(20[0-9]{2})`, "gi")
  const rows: { ordinal: number; fact: Record<string, unknown>; checks: Record<string, boolean> }[] = []
  for (const m of printed.matchAll(re)) {
    const years = new Set([m[1], m[3], m[5]].filter((y): y is string => !!y).map(Number))
    if (years.size !== 1) continue  // no intake year printed, or two different years
    const qualifier = (m[6] || "").replace(/^[\s\-\u2013\u2014:,]+|[\s\-\u2013\u2014:,]+$/g, "")
    if (qualifier !== "" && !ok.some((r) => r.test(qualifier))) continue  // an audience the university's markers do not name
    const intake_month = SD_MONTH_NO[m[4].slice(0, 3).toLowerCase()], mo = SD_MONTH_NO[m[8].slice(0, 3).toLowerCase()]
    const date = validDate(`${m[9]}-${String(mo).padStart(2, "0")}-${String(Number(m[7])).padStart(2, "0")}`)
    const quote = m[0].replace(/[ \t\n\r\f\v]+/g, " ").trim().slice(0, 240)
    rows.push({ ordinal: rows.length + 2, fact: { date, quote, intake_month, intake_year: [...years][0], label: m[2].trim(), qualifier: qualifier || null },
      checks: { read_date: date !== null, quote_on_page: printedOn(printed, quote), date_in_quote: date !== null && dateInQuote(s, date, quote, year, url, printed, false) } })
  }
  return rows
}
// the closing-date proof row; where the university configures scoped deadlines, it carries the scoped rows and its own date is never bound by nearest start
export function deadlineProof(fields: any, printed: string | null, url: string | null, year: number, s: ProofSnapshot) {
  const base = deadlineChecks(fields, printed, url, year, s)
  if (!s.deadline) return base
  try {
    const rows = scopedDeadlineRows(printed, url, year, s)
    if (!base && !rows.length) return null
    return { ...(base ?? { field: "deadline" as const, portable: true, date: null, quote: null, legacy: false,
                           checks: { domestic_view: domesticView(url, s), international_view: fields?.international_view === true } }),
             checks: { ...(base?.checks ?? { domestic_view: domesticView(url, s), international_view: fields?.international_view === true }), scoped_config: true }, rows }
  } catch (e) {
    return { field: "deadline" as const, portable: false, why: String((e as Error).message).slice(0, 200), date: null, quote: null, checks: { scoped_config: true }, rows: [] }
  }
}
// security.d74_duration_proofs_v1: every match of the university's duration patterns in the stored text; one value and unit, or ambiguous
export function durationChecks(printed: string | null, url: string | null, s: ProofSnapshot) {
  const pats = Array.isArray(s.duration?.patterns) ? s.duration!.patterns! : []
  if (!pats.length || printed == null) return null
  try {
    const hits: { quote: string; val: number | null; valText: string | null; unit: string | null }[] = []
    for (const pat of pats) for (const g of matchAll(printed, "(" + pat + ")", true)) {
      const numTxt = g[2] ?? null, words = String(g[3] ?? "").replace(/[ \t\n\r\f\v]+/g, " ").trim().toLowerCase()
      const val = numTxt != null && /^[0-9]{1,3}([.][0-9]{1,2})?$/.test(numTxt) ? Number(numTxt) : null
      const w = (s.duration?.unit_words || []).find((x) => x.split("=")[0].replace(/[ \t\n\r\f\v]+/g, " ").trim().toLowerCase() === words)
      hits.push({ quote: g[1], val, valText: val === null ? null : String(val), unit: w ? (w.split("=")[1] ?? "").trim() : null })
    }
    if (!hits.length) return null
    const n = new Set(hits.map((h) => JSON.stringify([h.valText, h.unit]))).size
    const vals = hits.map((h) => h.val).filter((v): v is number => v !== null), units = hits.map((h) => h.unit).filter((u): u is string => u !== null).sort()
    const quote = hits.map((h) => h.quote).sort()[0]
    return { field: "duration" as const, portable: true, n, value: vals.length ? Math.min(...vals) : null, unit: units[0] ?? null, quote,
      checks: { domestic_view: domesticView(url, s), quote_on_page: printedOn(printed, quote) } }
  } catch (e) {
    return { field: "duration" as const, portable: false, why: String((e as Error).message).slice(0, 200), n: 0, value: null, unit: null, quote: null, checks: {} }
  }
}

// CF-247 s2033 Engine-DeliveryFieldReader: every match of the university's delivery patterns in the stored text (group 1 the printed label); a quote
// matching an exclusion is not evidence; each label is mapped only through the university's own "words=mode" pairs. The answer names how many distinct
// modes and how many unmapped labels the page holds; the database decides (security.d74_delivery_proofs_from_candidates_v1). No word list is held here.
export function deliveryChecks(printed: string | null, url: string | null, s: ProofSnapshot) {
  const pats = Array.isArray(s.delivery?.patterns) ? s.delivery!.patterns! : []
  if (!pats.length || printed == null) return null
  try {
    const flat = (x: string) => x.replace(/[ \t\n\r\f\v]+/g, " ").trim().toLowerCase()
    const excl = (s.delivery?.exclude || []).map((x) => { const r = pgRegex(x, true); if (r === null) throw new NotPortable("exclusion not portable"); return r })
    const words = (s.delivery?.mode_words || []).map((w) => [flat(w.split("=")[0] ?? ""), (w.slice(w.indexOf("=") + 1) || "").trim()] as const).filter((w) => w[0] && w[1])
    const hits: { quote: string; mode: string | null }[] = []
    for (const pat of pats) for (const g of matchAll(printed, "(" + pat + ")", true)) {
      const label = flat(String(g[2] ?? ""))
      if (!label || excl.some((r) => r.test(g[1]))) continue
      hits.push({ quote: g[1], mode: words.find((w) => w[0] === label)?.[1] ?? null })
    }
    if (!hits.length) return null
    const modes = [...new Set(hits.map((h) => h.mode).filter((m): m is string => m !== null))].sort()
    const quote = hits.filter((h) => h.mode !== null).map((h) => h.quote).sort()[0] ?? null
    return { field: "delivery" as const, portable: true, n: modes.length, unknown: hits.filter((h) => h.mode === null).length, value: modes.length === 1 ? modes[0] : null, quote,
      checks: { domestic_view: domesticView(url, s), quote_on_page: quote !== null && printedOn(printed, quote) } }
  } catch (e) {
    return { field: "delivery" as const, portable: false, why: String((e as Error).message).slice(0, 200), n: 0, unknown: 0, value: null, quote: null, checks: {} }
  }
}

// ---- identity: the printed CRICOS code against the snapshot's register (security.d74_course_pages_v1 printed_code) ------------------------------
export function printedIdentity(fields: any, s: ProofSnapshot): { basis: "cricos_code"; code: string; course_ids: string[] } | null {
  const code = String(fields?.cricos ?? "").trim().toUpperCase()
  if (!code) return null
  return { basis: "cricos_code", code, course_ids: (s.registrations?.[code] || []).slice().sort() }
}

// one entry point: the proof block of a fields_v1 result
export function d74Proof(fields: any, printed: string | null, url: string | null, s: ProofSnapshot | null | undefined) {
  if (!s || typeof s !== "object" || !Number(s.year)) return null
  const year = Number(s.year)
  return { version: D74_PROOF_VERSION, rules_sha: s.rules_sha ?? null, ...(s.field_shas ? { field_shas: s.field_shas } : {}), year,
    identity: printedIdentity(fields, s),
    rows: [feeChecks(fields, printed, url, year, s), englishChecks(fields, printed, url, year, s), ...(s.english_tests ? [englishTestChecks(fields, printed, url, year, s)] : []),  // CF-247 s2310
           // PR J part 2: only when the snapshot carries the part 2 rules
           ...(s.intakes ? [intakeChecks(fields, printed, url, year, s), deadlineProof(fields, printed, url, year, s)] : []),
           ...(s.duration ? [durationChecks(printed, url, s)] : []),
           ...(s.delivery ? [deliveryChecks(printed, url, s)] : [])].filter((x) => x !== null) }  // CF-247 s2033
}
