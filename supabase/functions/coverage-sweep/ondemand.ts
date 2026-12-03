// CF-247 s1569 (S1-Build, 3 Dec 2026): OnDemand engine readers (Platform Admin direction 13:15 AEDT, Stage 4b; admin ONDEMAND-ENGINE-DESIGN v0.3).
// Pure functions: apply a university's qualified mapping (pipeline.uni_adapter_mapping_versions) to a stored page's text. Every fee and intake pattern
// names its year (C32); a pattern that does not is refused here as well as in the database check. No network, no AI.

export type Mapping = {
  patterns?: Record<string, string> & { intakes?: IntakePattern[] }
  page_view?: { type?: string; marker?: string }
  fee?: { period?: string; periods_per_year?: number }
  intake_locations?: { keep?: string[]; skip?: string[] }
  calendar?: { year?: number; periods?: Record<string, string> }
}

// s1581: a university's intake patterns, by kind (the pilot's four): dated (the page prints the day, month and year), row (a period, its
// year and a campus on one line), named (a named session with its year). Named groups: period, num, day, month, year, campus. A month-only
// pattern waits for the Platform Admin's decision on dating a month from the official calendar (C32 / Rule B) and is refused by the check.
export type IntakePattern = { kind: "dated" | "row" | "named"; re: string; period?: string }

export function yearize(pattern: string, year: number): string {
  return pattern.replaceAll("{year}", String(year)).replaceAll("{next_year}", String(year + 1))
}

export function anchored(pattern: string | undefined): boolean {
  return !!pattern && /\{year\}|\{next_year\}|20[0-9]{2}/.test(pattern)
}
// s1583: a mapping's pattern is data; one that does not compile is reported (bad_pattern), never a crash of the whole item
export function rx(pattern: string | undefined | null, flags = "i"): RegExp | null {
  if (!pattern) return null
  try { return new RegExp(pattern, flags) } catch { return null }
}

// s1581 (SS-Pilot finding, 3 Dec 17:55): one text preparation for the edge engine, the reader container and the pilot. A table row becomes one line
// (its cells joined by single spaces, whatever block tags sit inside a cell); row breaks, paragraphs and list items keep their line breaks; a
// markdown table row ("| a | b |") becomes "a b" and its rule line is dropped; ** emphasis is removed; entities are decoded.
export const TEXT_PREP = "text-prep-v3"
const ENTITIES: Record<string, string> = { nbsp: " ", amp: "&", quot: '"', "#39": "'", apos: "'", rsquo: "'", lsquo: "'", ldquo: '"', rdquo: '"', ndash: "–", mdash: "—", lt: "<", gt: ">", dollar: "$", "#36": "$" }
export function prepareText(htmlOrMd: string): string {
  const flat = (x: string) => x.replace(/<br\s*\/?>/gi, " ").replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim()
  let s = String(htmlOrMd || "").replace(/<(script|style|noscript|svg|template)\b[\s\S]*?<\/\1>/gi, " ")
  s = s.replace(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi, (_m, row: string) => "\n" + flat(row) + "\n")
  s = s.replace(/<br\s*\/?>/gi, "\n").replace(/<\/(p|div|li|tr|h[1-6]|section|article|table|ul|ol|dt|dd|header|footer|nav)>/gi, "\n").replace(/<[^>]+>/g, " ")
  s = s.replace(/&(#?[a-z0-9]+);/gi, (m, e: string) => ENTITIES[e.toLowerCase()] ?? (/^#\d+$/.test(e) ? String.fromCodePoint(Number(e.slice(1))) : /^#x[0-9a-f]+$/i.test(e) ? String.fromCodePoint(parseInt(e.slice(2), 16)) : m))
  // s1584: a non-breaking or other Unicode space is a space and a zero-width mark is nothing, so a mapping's "Session 1" matches "Session&nbsp;1"
  s = s.replace(/[\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]/g, " ").replace(/[\u200b-\u200d\u2060\ufeff]/g, "")
  s = s.split("\n").map((l) => /^\s*\|.*\|\s*$/.test(l) ? (/^\s*\|[\s:|-]+\|\s*$/.test(l) ? "" : l.replace(/\s*\|\s*/g, " ").trim()) : l).join("\n")
  return s.replace(/\*\*/g, "").replace(/[ \t]+/g, " ").replace(/ *\n */g, "\n").replace(/\n{2,}/g, "\n").trim()
}
export const plainText = prepareText  // the name the callers already use

export function readCricos(text: string, m: Mapping): string | null {
  const p = m.patterns?.cricos
  if (!p) return null
  const r = rx(p)?.exec(text)
  const code = r?.[1]?.toUpperCase() || null
  return code && /^[0-9]{6}[A-Z]$/.test(code) ? code : null
}

// s1575 (Murdoch trial finding): every CRICOS code a page gives for itself, in order: the mapping's own pattern, the page's cricos meta tag
// (<meta name="cricos" content="…">, read from the stored markup), and any code within `window` characters after a CRICOS label in the page's
// text (help text or an icon can sit between the label and the code). A page that lists several codes gives them all; the caller proves identity
// only when the course's own code is among them.
export function readCricosCodes(raw: string, text: string, m: Mapping, window = 400): string[] {
  const out: string[] = []
  const add = (s: string | undefined | null) => { const c = String(s || "").toUpperCase(); if (/^[0-9]{6}[A-Z]$/.test(c) && !out.includes(c)) out.push(c) }
  add(readCricos(text, m))
  for (const mt of raw.matchAll(/<meta\b[^>]*>/gi)) {
    const tag = mt[0]
    if (/\b(name|property)\s*=\s*["'][^"']*cricos[^"']*["']/i.test(tag)) add((/\bcontent\s*=\s*["']\s*([0-9]{6}[A-Za-z])\s*["']/i.exec(tag) || [])[1])
  }
  const w = Math.max(40, Math.min(2000, Math.floor(window) || 400))
  for (const lb of text.matchAll(/CRICOS(?! ?provider)/gi)) {
    const span = text.slice(lb.index! + lb[0].length, lb.index! + lb[0].length + w)
    const hit = /(?<![0-9A-Za-z])([0-9]{6}[A-Za-z])(?![0-9A-Za-z])/.exec(span)
    if (hit) add(hit[1])
  }
  return out
}

// The fee block runs from the fee pattern's start to fee_block_end (when set), so a figure from another block is never read
export function readFee(text: string, m: Mapping, year: number): { amount: number; quote: string } | null {
  const p = m.patterns?.fee
  if (!anchored(p)) return null  // C32
  const re = rx(yearize(p!, year))
  if (!re) return null  // s1583: bad_pattern is reported by readFields
  const r0 = re.exec(text)
  if (!r0) return null
  let scope = text.slice(r0.index)
  const end = m.patterns?.fee_block_end
  const endRe = rx(end); if (endRe) { const cut = scope.search(endRe); if (cut > 0) scope = scope.slice(0, cut) }
  const r = re.exec(scope)  // the year's figure must lie inside the block
  if (!r) return null
  // L43 (C33): a range ("A$18,150 - $21,500", "18,150 to 21,500") is never one value
  const tail = scope.slice(r.index + r[0].length, r.index + r[0].length + 24)
  if (/^\s*(-|–|—|to)\s*(A?\$)?\s?[0-9]/i.test(tail)) return null
  const amount = Number(String(r[1] || "").replace(/,/g, ""))
  if (!Number.isFinite(amount) || amount < 1000 || amount > 500000) return null  // fixed: a tuition figure outside this range is a misread, not a fee
  return { amount, quote: r[0].replace(/\s+/g, " ").slice(0, 300) }
}

export function courseYears(value: number | null | undefined, unit: string | null | undefined): number | null {
  const v = Number(value)
  if (!Number.isFinite(v) || v <= 0) return null
  const u = String(unit || "").toLowerCase()
  if (u.startsWith("year")) return v
  if (u.startsWith("month")) return v / 12
  if (u.startsWith("week")) return v / 52
  if (u.startsWith("semester") || u.startsWith("session")) return v / 2
  if (u.startsWith("trimester")) return v / 3
  return null
}

// D8 fields-v1 (s1575): the rest of the fields a mapped course page carries, each from the page's own words

// the international view: the mapping's marker (or "international") must sit within the fee block, not a domestic or CSP block
export function internationalView(text: string, m: Mapping, year?: number): boolean {
  if (m.page_view?.type === "none" || m.page_view?.type === "intl_url") return /international/i.test(text)
  const mark = rx(m.page_view?.marker || "international")
  // s1583: the fee block is found with the whole (year-filled) fee pattern; cutting the pattern at its first "[" made an invalid expression
  const fee = m.patterns?.fee && year ? rx(yearize(m.patterns.fee, year))?.exec(text) ?? null : null
  const around = fee ? text.slice(Math.max(0, fee.index - 200), fee.index + 400) : text.slice(0, 4000)
  return !!mark && mark.test(around) && !/\b(domestic|commonwealth supported|CSP)\b[^.]{0,40}\bfee\b/i.test(around.slice(0, 120))
}

export function feeRangeRefused(text: string, m: Mapping, year: number): boolean {
  const p = m.patterns?.fee
  if (!anchored(p)) return false
  const r = rx(yearize(p!, year))?.exec(text)
  if (!r) return false
  return /^\s*(-|–|—|to)\s*(A?\$)?\s?[0-9]/i.test(text.slice(r.index + r[0].length, r.index + r[0].length + 24))
}

export function readIelts(text: string): { overall: number; lowest_band: number | null; quote: string } | null {
  const r = /IELTS[^.\n]{0,80}?(?:overall|minimum)?[^0-9\n]{0,20}([4-9](?:\.[05])?)[^.\n]{0,80}?(?:no (?:band|individual band|sub-?score)[^0-9\n]{0,30}(?:less|lower|below) than|minimum (?:of )?|each band[^0-9\n]{0,20}|with no band below)\s*([4-9](?:\.[05])?)?/i.exec(text)
  if (!r) return null
  const overall = Number(r[1]), lowest = r[2] ? Number(r[2]) : null
  if (!(overall >= 4 && overall <= 9) || (lowest !== null && lowest > overall)) return null
  return { overall, lowest_band: lowest, quote: r[0].replace(/\s+/g, " ").slice(0, 200) }
}

export function readDelivery(text: string): string[] {
  const out = new Set<string>()
  if (/\b(on campus|on-campus|face[- ]to[- ]face)\b/i.test(text)) out.add("on_campus")
  if (/\b(online|distance|external)\b[^.\n]{0,30}\b(study|delivery|mode|learning)\b/i.test(text)) out.add("online")
  if (/\b(blended|mixed mode|multi-?modal)\b/i.test(text)) out.add("blended")
  return [...out]
}

const MONTHS: Record<string, number> = { january: 1, february: 2, march: 3, april: 4, may: 5, june: 6, july: 7, august: 8, september: 9, october: 10, november: 11, december: 12 }
export function readClosingDate(text: string, year: number): { date: string; quote: string } | null {
  const r = new RegExp(`(applications? (?:close|closing date|deadline)[^.\\n]{0,40}?)(\\d{1,2}) (January|February|March|April|May|June|July|August|September|October|November|December) (${year - 1}|${year})`, "i").exec(text)
  if (!r) return null  // a day is never inferred from a month (Rule B)
  const mo = MONTHS[r[3].toLowerCase()], d = Number(r[2])
  return { date: `${r[4]}-${String(mo).padStart(2, "0")}-${String(d).padStart(2, "0")}`, quote: r[0].replace(/\s+/g, " ").slice(0, 200) }
}

export function officialLink(url: string | null | undefined, m: { url_pattern?: string }): string | null {
  if (!url || !m.url_pattern) return null
  return rx(m.url_pattern)?.test(url) ? url : null
}

export type IntakeRow = { period: string; campus: string; date: string | null; year: number; kind: string; quote: string }
// s1581: every intake pattern of the mapping (the legacy single pattern too); each row keeps the words it was read from; a page date is used only
// when the page prints the day, month and year (dated); a row or named session takes its date only from the university's official calendar (Rule B)
export function readIntakesV2(text: string, m: Mapping, year: number): { rows: IntakeRow[]; status: "read" | "no_intake_pattern" | "no_match" | "bad_pattern"; month_only_seen: boolean } {
  const pats: IntakePattern[] = [...(m.patterns?.intakes || [])]
  if (m.patterns?.intake) pats.push({ kind: "row", re: m.patterns.intake })
  const usable = pats.filter((p) => ["dated", "row", "named"].includes(p.kind) && anchored(p.re))  // C32
  const monthOnly = /\b(start dates?|intakes?|commencing)\b[^\n]{0,80}?\b(January|February|March|April|May|June|July|August|September|October|November|December)\b(?![^\n]{0,12}\b20\d\d)/i.test(text)
  if (!usable.length) return { rows: [], status: "no_intake_pattern", month_only_seen: monthOnly }
  const keep = new Set((m.intake_locations?.keep || []).map((x) => x.toLowerCase()))
  const skip = new Set((m.intake_locations?.skip || []).map((x) => x.toLowerCase()))
  const rows: IntakeRow[] = [], seen = new Set<string>(), bad: string[] = []
  for (const p of usable) {
    const re = rx(yearize(p.re, year), "gi")
    if (!re) { bad.push(p.kind); continue }
    for (const r of text.matchAll(re)) {
      const g = r.groups || {}
      // s1584: a pattern with named groups gives its campus only by name (a dated pattern's third group is the day, not a campus)
      const campus = (r.groups ? (g.campus ?? "") : (r[3] ?? "")).trim()
      if (campus && skip.has(campus.toLowerCase())) continue
      if (campus && keep.size && !keep.has(campus.toLowerCase())) continue
      const y = Number(g.year ?? year)
      if (y !== year && y !== year + 1) continue  // C32: only the anchored years
      const period = (p.period ?? (g.period ? `${g.period}${g.num ? " " + g.num : ""}` : `${r[1] ?? ""} ${r[2] ?? ""}`)).replace(/\s+/g, " ").trim()
      let date: string | null = null
      if (p.kind === "dated" && g.day && g.month) {
        const mo = MONTH_NO[String(g.month).slice(0, 3).toLowerCase()]
        if (mo) date = `${y}-${String(mo).padStart(2, "0")}-${String(Number(g.day)).padStart(2, "0")}`
      } else if (m.calendar?.year === y) date = m.calendar?.periods?.[period] ?? null  // Rule B: a date only from the official calendar
      const key = `${period}|${campus}|${y}`
      if (seen.has(key)) continue
      seen.add(key)
      rows.push({ period, campus, date, year: y, kind: p.kind, quote: r[0].replace(/\s+/g, " ").slice(0, 200) })
    }
  }
  return { rows, status: rows.length ? "read" : bad.length === usable.length ? "bad_pattern" : "no_match", month_only_seen: monthOnly }
}
const MONTH_NO: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 }
export function readIntakes(text: string, m: Mapping, year: number): { period: string; location: string; date: string | null; quote: string }[] {
  return readIntakesV2(text, m, year).rows.map((x) => ({ period: x.period, location: x.campus, date: x.date, quote: x.quote }))
}
export function readIntakeRows(text: string, m: Mapping, year: number): { period: string; campus: string; date: string | null; quote: string }[] {
  return readIntakesV2(text, m, year).rows.map((x) => ({ period: x.period, campus: x.campus, date: x.date, quote: x.quote }))
}

// one entry point for the fields-v1 route (edge engine and container run the same code)
export function readFields(text: string, m: Mapping & { url_pattern?: string }, year: number, url?: string | null, raw = "") {
  const intl = internationalView(text, m, year)
  const hasFee = anchored(m.patterns?.fee)
  const badFee = hasFee && !rx(yearize(m.patterns!.fee!, year))
  const range = hasFee && feeRangeRefused(text, m, year)
  const fee = hasFee && intl && !range ? (() => { const f = readFee(text, m, year); return f ? { ...f, year } : null })() : null
  const intakes = readIntakesV2(text, m, year)
  // s1581: say why nothing was read (silent no-op lesson): a missing pattern is never an empty answer
  const feeStatus = !hasFee ? "no_fee_pattern" : badFee ? "bad_pattern" : range ? "fee_range" : !intl ? "not_international_view" : fee ? "read" : "no_match"
  return {
    text_prep: TEXT_PREP,
    international_view: intl,
    fee,
    fee_status: feeStatus,
    fee_refused: feeStatus === "read" || feeStatus === "no_match" ? null : feeStatus,
    fee_period: m.fee?.period ?? null,
    cricos: readCricosCodes(raw, text, m)[0] ?? null,  // s1576: the same identity read as the engine (pattern, meta tag, label window)
    cricos_codes: readCricosCodes(raw, text, m),
    intakes: intakes.rows.map((x) => ({ period: x.period, campus: x.campus, date: x.date, year: x.year, kind: x.kind, quote: x.quote })),
    intake_status: intakes.status,
    intake_month_only_seen: intakes.month_only_seen,  // month-only wording on the page: dating it waits for the Platform Admin (C32 / Rule B)
    ielts: readIelts(text),
    delivery: readDelivery(text),
    closing_date: readClosingDate(text, year),
    official_link: officialLink(url, m),
  }
}
