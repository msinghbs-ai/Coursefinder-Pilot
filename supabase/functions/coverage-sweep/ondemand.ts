// CF-247 s1569 (S1-Build, 3 Dec 2026): OnDemand engine readers (Platform Admin direction 13:15 AEDT, Stage 4b; admin ONDEMAND-ENGINE-DESIGN v0.3).
// Pure functions: apply a university's qualified mapping (pipeline.uni_adapter_mapping_versions) to a stored page's text. Every fee and intake pattern
// names its year (C32); a pattern that does not is refused here as well as in the database check. No network, no AI.

export type Mapping = {
  patterns?: Record<string, string> & { intakes?: IntakePattern[] }
  // s1588 (SS-Pilot B2, Swinburne): html_scope selects the international fee block by its markup (".course-fees.international") before text preparation
  page_view?: { type?: string; marker?: string; html_scope?: string; template?: string; window_chars?: number; suffix?: string }
  // s1588: year_from_page (D13); period_by_label (SS-Pilot B3, Sydney): the fee's own label decides its period, the nearest matching label wins
  // CF-247 s2151 (release 115b): year_from_schedule, a course-page fee printed with no year, whose year the university's own registered fee list
  // proves in the database (reader rule fees.page_fee_validated_by_schedule); the reader never proves the year itself
  fee?: { period?: string; periods_per_year?: number; year_from_page?: boolean; year_from_schedule?: boolean; period_by_label?: { re: string; period: string }[] }
  intake_locations?: { keep?: string[]; skip?: string[] }
  calendar?: { year?: number; periods?: Record<string, string>; months?: Record<string, string | string[]>; scope?: { campuses?: string[]; levels?: string[]; offerings?: string[] } }
  // s1588 (D11, Platform Admin 3 Dec 19:16): the page's own statement of its course-entry year (its text or its URL). Inherited by the intake section
  // only; never taken from the fee year. Every entry names {year} (C32).
  year_context?: { source: "text" | "url"; re: string }[]
  // s1808 (COORD-20261208-428): the page's schema.org course data (CourseInstance name and startDate, a DOMESTIC one never) is read beside its text
  json_ld?: { course_instances?: boolean }
  // s1821 (COORD-20261208-435 item 1, reader side): the CRICOS code forms (reader rule all.cricos_code_patterns), when the mapping carries them
  identity?: { rule?: string; cricos_code_forms?: string[] }
  // CF-247 s2233 Reader-LabelledNoscriptBlock: the labels (regular expressions, case ignored) of the page-source noscript blocks read as page text;
  // none (the default) drops every noscript block, as before
  page_source?: { noscript_keep_patterns?: string[] }
}

// s1808 (COORD-20261208-428; TESTSET-CQU: 136 stored course pages print "hasCourseInstance" with "startDate" in their JSON-LD, which the text loses):
// the schema.org CourseInstance entries of the page's <script type="application/ld+json"> blocks, one line each, in the page's own words and dates.
// An instance whose audience is domestic only is never returned (never used for international). Page text is untrusted: angle brackets, back ticks
// and the column bar are removed, each value is cut to 200 characters, at most 60 instances.
export const JSON_LD_V1 = "schema-org-course-instance-v1"
export const JSON_LD_HEAD = "[schema.org course data from the page source]"
export function courseInstanceLines(raw: string): string[] {
  const clean = (v: unknown) => String(v ?? "").replace(/[<>`|]/g, " ").replace(/\s+/g, " ").trim().slice(0, 200)  // fixed: one value's length
  const out: string[] = [], seen = new Set<string>()
  const visit = (node: unknown, courseName: string, depth: number) => {
    if (depth > 8 || out.length >= 60 || !node || typeof node !== "object") return  // fixed: nesting and instance guards
    if (Array.isArray(node)) { for (const x of node) visit(x, courseName, depth + 1); return }
    const o = node as Record<string, unknown>
    const types = ([] as unknown[]).concat(o["@type"] ?? []).map((t) => String(t))
    const name = types.includes("Course") && o.name ? clean(o.name) : courseName
    if (types.includes("CourseInstance")) {
      const start = typeof o.startDate === "string" && /^\d{4}-\d{2}-\d{2}/.test(o.startDate) ? o.startDate.slice(0, 10) : ""
      const aud = ([] as unknown[]).concat((o.audience as Record<string, unknown> | undefined)?.audienceType ?? []).map(clean).filter(Boolean)
      const domesticOnly = aud.length > 0 && aud.every((a) => /domestic/i.test(a)) && !aud.some((a) => /international/i.test(a))
      if (start && !domesticOnly) {
        const line = `schema.org CourseInstance | course: ${name || "not named"} | name: ${clean(o.name) || "not named"} | startDate: ${start}` + (aud.length ? ` | audience: ${aud.join(", ")}` : "")
        if (!seen.has(line)) { seen.add(line); out.push(line) }
      }
    }
    for (const [k, v] of Object.entries(o)) if (k !== "audience" && v && typeof v === "object") visit(v, name, depth + 1)
  }
  for (const m of String(raw || "").matchAll(/<script\b[^>]*type\s*=\s*["']?application\/ld\+json["']?[^>]*>([\s\S]*?)<\/script>/gi)) {
    try { visit(JSON.parse(m[1].trim()), "", 0) } catch { /* a block that is not JSON is not read */ }
  }
  return out
}
// the lines as a marked section after the page text (page-text-v1 and fields-v1 append the same block)
export function courseInstanceBlock(raw: string): string {
  const lines = courseInstanceLines(raw)
  return lines.length ? `\n${JSON_LD_HEAD}\n${lines.join("\n")}` : ""
}

// s1581: a university's intake patterns, by kind (the pilot's four): dated (the page prints the day, month and year), row (a period, its
// year and a campus on one line), named (a named session with its year). Named groups: period, num, day, month, year, campus. A month-only
// pattern waits for the Platform Admin's decision on dating a month from the official calendar (C32 / Rule B) and is refused by the check.
export type IntakePattern = { kind: "dated" | "row" | "named" | "session" | "month"; re: string; period?: string }
// s1588 (D11): "session" (a teaching period with no year on its line) and "month" (a month only) take their year from the page's own
// year_context, never from the fee year. A date comes only from the official calendar (Rule B): a session by its period name, a month by
// calendar.months when exactly one period starts that month. The row carries calendar.scope; the writer dates it only for a course proven inside it.
export function pageYear(text: string, url: string | null | undefined, m: Mapping, year: number): { year: number; quote: string } | null {
  for (const c of m.year_context || []) {
    if (!anchored(c.re)) continue  // C32
    for (const y of [year, year + 1]) {
      const r = rx(yearize(c.re, y))?.exec(c.source === "url" ? String(url || "") : text)
      if (r) return { year: y, quote: (c.source === "url" ? "URL: " : "") + r[0].replace(/\s+/g, " ").slice(0, 160) }
    }
  }
  return null
}
// s1588 (D13, Platform Admin 3 Dec 20:22): every year the page's own year_context proves, so a conflict can be held
export function pageYears(text: string, url: string | null | undefined, m: Mapping, year: number): number[] {
  const out = new Set<number>()
  for (const c of m.year_context || []) {
    if (!anchored(c.re)) continue
    for (const y of [year - 1, year, year + 1]) if (rx(yearize(c.re, y))?.test(c.source === "url" ? String(url || "") : text)) out.add(y)
  }
  return [...out]
}
// Reader fix (RULE 0.1 approval, Platform Admin 10 Dec 2026 06:00 AEDT): a printed amount's thousands may be separated by a comma, a space or a
// no-break space ("A$43 600", "A$43\u00a0600", "34,432.50"). A space is taken as a separator only between a digit and a group of exactly three
// digits, so two numbers written side by side are never joined into one. The database check (security.fee_amount_forms_rx_v1) accepts the same.
export function feeAmount(s: unknown): number {
  const t = String(s ?? "").replace(/,/g, "").replace(/(\d)[ \t\u00a0\u202f](?=\d{3}(?!\d))/g, "$1").trim()
  return /^\d+(?:\.\d+)?$/.test(t) ? Number(t) : NaN
}
// s1588 (D13): a fee with no year beside it takes the page's own year, only when the mapping says so (fee.year_from_page), the page proves exactly
// one year through year_context, it is the target year, and no other year sits in the fee block. Otherwise held: year_conflict or no_page_year.
export function readFeePageYear(text: string, url: string | null | undefined, m: Mapping, year: number): { status: string; fee?: { amount: number; quote: string; year: number; year_basis: string; year_quote: string; index: number } } {
  const p = m.patterns?.fee_page_year
  if (!p || !m.fee?.year_from_page) return { status: "no_fee_pattern" }
  const ys = pageYears(text, url, m, year)
  if (!ys.length) return { status: "no_page_year" }
  if (ys.length > 1 || ys[0] !== year) return { status: "year_conflict" }
  const re = rx(p)
  if (!re) return { status: "bad_pattern" }
  const r = re.exec(text)
  if (!r) return { status: "no_match" }
  const block = text.slice(Math.max(0, r.index - 160), r.index + r[0].length + 40)  // fixed: the fee block around the figure
  if ([...block.matchAll(/\b(20[0-9]{2})\b/g)].some((x) => Number(x[1]) !== year)) return { status: "year_conflict" }
  if (RANGE_TAIL.test(text.slice(r.index + r[0].length, r.index + r[0].length + 24))) return { status: "fee_range" }
  const amount = feeAmount(r[1])
  if (!Number.isFinite(amount)) return { status: "amount_unparsed" }  // reader fix (a): a figure the pattern found but no amount form reads is shown, not dropped
  if (amount < 1000 || amount > 500000) return { status: "no_match" }
  return { status: "read", fee: { amount, quote: r[0].replace(/\s+/g, " ").slice(0, 300), year, year_basis: "page", year_quote: pageYear(text, url, m, year)?.quote ?? "", index: r.index } }
}

// CF-247 s2151 Engine-ReaderGateMaintenance (COORD-S1 release 115b, Platform Admin 21 Dec 2026 21:41: "Reader for this uni should know fees in course
// page needs to be validated woth pdf"): a course-page fee printed with no year, read only when the mapping says fee.year_from_schedule. The pattern
// (patterns.fee_page_year, no year in it, the amount in its first group) runs once over the text: a lookbehind is never run again on a slice. The
// reading carries the target year with year_basis "fee_schedule", which is a claim only: the writer and D74 admit it only when the amount is an
// amount of a registered international fee list of that year named by the university's reader rule fees.page_fee_validated_by_schedule
// (security.fee_page_schedule_year_v1); otherwise it is held PAGE_FEE_NOT_IN_YEAR_LIST. A fee block printing any other year is held year_conflict.
export function readFeeScheduleYear(text: string, m: Mapping, year: number): { status: string; fee?: { amount: number; quote: string; year: number; year_basis: string; index: number } } {
  const p = m.patterns?.fee_page_year
  if (!p || !m.fee?.year_from_schedule) return { status: "no_fee_pattern" }
  if (/\{year\}|\{next_year\}/.test(p)) return { status: "bad_pattern" }  // a year-anchored pattern is patterns.fee
  const re = rx(p)
  if (!re) return { status: "bad_pattern" }
  const r = re.exec(text)
  if (!r) return { status: "no_match" }
  const block = text.slice(Math.max(0, r.index - 160), r.index + r[0].length + 40)  // fixed: the fee block around the figure
  if ([...block.matchAll(/\b(20[0-9]{2})\b/g)].some((x) => Number(x[1]) !== year)) return { status: "year_conflict" }
  if (RANGE_TAIL.test(text.slice(r.index + r[0].length, r.index + r[0].length + 24))) return { status: "fee_range" }
  const amount = feeAmount(r[1])
  if (!Number.isFinite(amount)) return { status: "amount_unparsed" }
  if (amount < 1000 || amount > 500000) return { status: "no_match" }
  return { status: "read", fee: { amount, quote: r[0].replace(/\s+/g, " ").slice(0, 300), year, year_basis: "fee_schedule", index: r.index } }
}

// s1588 (SS-Pilot B2): the part of the stored markup a simple class selector names ("tag.a.b" or ".a.b"), balanced on its own tag. Text scanning, not
// a DOM parser (DR-1: no DOM parsing on Edge). Null when the page has no such element.
export function scopeHtml(raw: string, selector: string | undefined): string | null {
  const sel = /^([a-z][a-z0-9]*)?((?:\.[A-Za-z0-9_-]+)+)$/.exec(String(selector || "").trim())
  if (!sel) return null
  const want = sel[1]?.toLowerCase(), classes = sel[2].split(".").filter(Boolean)
  for (const o of raw.matchAll(/<([a-z][a-z0-9]*)\b([^>]*)>/gi)) {
    const tag = o[1].toLowerCase()
    if (want && tag !== want) continue
    const cls = (/\bclass\s*=\s*["']([^"']*)["']/i.exec(o[2])?.[1] || "").split(/\s+/)
    if (!classes.every((c) => cls.includes(c))) continue
    const re = new RegExp(`<(/?)${tag}\\b[^>]*>`, "gi"); re.lastIndex = o.index! + o[0].length
    let depth = 1, mm: RegExpExecArray | null
    while ((mm = re.exec(raw))) { if (mm[1]) { if (--depth === 0) return raw.slice(o.index!, mm.index + mm[0].length) } else if (!mm[0].endsWith("/>")) depth++ }
    return raw.slice(o.index!)
  }
  return null
}

// s1588 (SS-Pilot B3): the period the fee's own label states, from the mapping's period_by_label rules; the label nearest the figure wins
export function periodByLabel(text: string, index: number, length: number, m: Mapping): { period: string; quote: string } | null {
  const rules = m.fee?.period_by_label || []
  const from = Math.max(0, index - 200), win = text.slice(from, index + length + 200)  // fixed: the label window around the figure
  let best: { period: string; quote: string; d: number } | null = null
  for (const r of rules) {
    const re = rx(r.re, "gi")
    if (!re) continue
    for (const x of win.matchAll(re)) {
      const at = from + x.index!, d = at < index ? index - (at + x[0].length) : at - (index + length)
      if (!best || Math.max(0, d) < best.d) best = { period: r.period, quote: x[0].replace(/\s+/g, " ").slice(0, 160), d: Math.max(0, d) }
    }
  }
  return best ? { period: best.period, quote: best.quote } : null
}

export function yearize(pattern: string, year: number): string {
  return pattern.replaceAll("{year}", String(year)).replaceAll("{next_year}", String(year + 1))
}

export function anchored(pattern: string | undefined): boolean {
  return !!pattern && /\{year\}|\{next_year\}|20[0-9]{2}/.test(pattern)
}
// s1959 F (S2-Reader correction, PC-AU-S2-20261215-S2-READER; S3-Release-QA 19:44): the year a pattern reads, for the value it actually matches.
// A named group (?<year>...) gives the matched value's own year (group). Otherwise the pattern's year markers ({year} = target, {next_year} = the
// next year, a printed 20xx) decide only when they name exactly one year; a pattern naming two or more years cannot say which one its value
// belongs to (ambiguous) and the value is held, never guessed. A value is never labelled with the run's target year by default.
export function patternYearInfo(pattern: string | undefined, year: number): { year: number | null; ambiguous: boolean; group: boolean } {
  if (!pattern) return { year: null, ambiguous: false, group: false }
  if (/\(\?<year>/.test(pattern)) return { year: null, ambiguous: false, group: true }
  const ys = new Set<number>()
  if (pattern.includes("{year}")) ys.add(year)
  if (pattern.includes("{next_year}")) ys.add(year + 1)
  for (const lit of pattern.matchAll(/(?<![0-9])20[0-9]{2}(?![0-9])/g)) ys.add(Number(lit[0]))
  if (ys.size > 1) return { year: null, ambiguous: true, group: false }
  return { year: ys.size ? [...ys][0] : null, ambiguous: false, group: false }
}
export function patternYear(pattern: string | undefined, year: number): number | null {
  return patternYearInfo(pattern, year).year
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

// CF-247 s2233 Reader-LabelledNoscriptBlock (COORD-S1 release 321 §7, approved by name under item 2 of the Platform Admin's 26 Dec 2026 list;
// release 400 §1). Some university pages print a course's fees only in the page source, inside a noscript block (the text a browser shows when its
// scripts are off). Every reader drops noscript, so the value is never read. With the university's mapping key page_source.noscript_keep_patterns,
// a noscript block whose own prepared text (prepareText of what is inside it) matches one of the patterns is read as page text: its opening and
// closing tags become spaces of the same length, so every offset in the page stays the stored page's own and every reader after this one (the text
// preparation, page_text_v1, the D74 proof text, typed candidates) reads the same page. A block no pattern matches is dropped as before; a noscript
// inside an HTML comment is never read. No key (the default): the page is returned unchanged, byte for byte. A pattern that does not compile keeps
// nothing (bad_pattern): a gap is better than a guess. No label, word, amount or university is written here.
export const NOSCRIPT_KEEP_V1 = "labelled-noscript-v1"
export type NoscriptKeep = { page: string; reader: string; status: "off" | "read" | "bad_pattern"; kept: number; dropped: number }
export function keepLabelledNoscript(raw: string, patterns?: unknown): NoscriptKeep {
  const page = String(raw ?? "")
  const list = Array.isArray(patterns) ? patterns.filter((p): p is string => typeof p === "string" && p.trim() !== "") : []
  if (!list.length) return { page, reader: NOSCRIPT_KEEP_V1, status: "off", kept: 0, dropped: 0 }
  const res: RegExp[] = []
  for (const p of list) { const r = rx(p, "i"); if (!r) return { page, reader: NOSCRIPT_KEEP_V1, status: "bad_pattern", kept: 0, dropped: 0 }; res.push(r) }
  let kept = 0, dropped = 0
  const out = page.replace(/<!--[\s\S]*?-->|(<noscript\b[^>]*>)([\s\S]*?)(<\/noscript\s*>)/gi, (m: string, open?: string, inner?: string, close?: string) => {
    if (!open) return m  // a comment is left as it is (the readers drop it)
    if (res.some((r) => r.test(prepareText(inner || "")))) { kept++; return " ".repeat(open.length) + inner + " ".repeat((close || "").length) }
    dropped++
    return m
  })
  return { page: out, reader: NOSCRIPT_KEEP_V1, status: "read", kept, dropped }
}

// s1821 (COORD-20261208-435 item 1, reader side; S2-Dev-B): a CRICOS course code is six digits and a letter, or seven digits (the codes now
// issued), as reader rule all.cricos_code_patterns says (security.cricos_code_ok_v1). A mapping may carry the rule's forms in
// identity.cricos_code_forms; without them the rule's seed is used.
const CRICOS_FORMS_SEED = ["^[0-9]{6}[A-Za-z]$", "^[0-9]{7}$"]  // fixed: the seed of reader rule all.cricos_code_patterns, used only when the mapping carries no forms
function cricosForms(m: Mapping): RegExp[] {
  const src = Array.isArray(m.identity?.cricos_code_forms) && m.identity!.cricos_code_forms!.length ? m.identity!.cricos_code_forms! : CRICOS_FORMS_SEED
  const out: RegExp[] = []
  for (const f of src) { try { if (typeof f === "string" && /^\^.*\$$/.test(f)) out.push(new RegExp(f)) } catch { /* a bad form is skipped */ } }
  return out.length ? out : CRICOS_FORMS_SEED.map((f) => new RegExp(f))
}
export function isCricosCode(code: string, m: Mapping): boolean {
  const c = String(code || "").toUpperCase()
  return cricosForms(m).some((re) => re.test(c))
}
// the same forms as an unanchored alternation, for the meta tag and the label window
function cricosAlternation(m: Mapping): string {
  return cricosForms(m).map((re) => "(?:" + re.source.replace(/^\^/, "").replace(/\$$/, "") + ")").join("|")
}

export function readCricos(text: string, m: Mapping): string | null {
  const p = m.patterns?.cricos
  if (!p) return null
  const r = rx(p)?.exec(text)
  const code = r?.[1]?.toUpperCase() || null
  return code && isCricosCode(code, m) ? code : null
}

// s1575 (Murdoch trial finding): every CRICOS code a page gives for itself, in order: the mapping's own pattern, the page's cricos meta tag
// (<meta name="cricos" content="…">, read from the stored markup), and any code within `window` characters after a CRICOS label in the page's
// text (help text or an icon can sit between the label and the code). A page that lists several codes gives them all; the caller proves identity
// only when the course's own code is among them.
// CF-247 s2211 Binding-SharedPageOwnCode (release 288 §1): with `every`, a label's window gives every token of the course-code shape in it, whatever
// stands between them (a comma, a bar, a slash, "or", a bracket, a line break), so a window that holds a second code is never read as one code. The
// shape is the mapping's identity key identity.cricos_code_forms (reader rule all.cricos_code_patterns); no join word or new pattern is in code.
// Without `every` the reading is exactly as before (the first code of each label). Release 292 section 2: with `every` only label windows count.
export function readCricosCodes(raw: string, text: string, m: Mapping, window = 400, opts: { every?: boolean } = {}): string[] {
  const out: string[] = []
  const add = (s: string | undefined | null) => { const c = String(s || "").toUpperCase(); if (c && isCricosCode(c, m) && !out.includes(c)) out.push(c) }
  const alt = cricosAlternation(m)
  // CF-247 s2211 release 292 section 2: with `every` the list holds only tokens found inside CRICOS label windows; the mapping pattern and the meta
  // tag never seed it, so a page with no label window gives no list
  if (!opts.every) {
    add(readCricos(text, m))
    for (const mt of raw.matchAll(/<meta\b[^>]*>/gi)) {
      const tag = mt[0]
      if (/\b(name|property)\s*=\s*["'][^"']*cricos[^"']*["']/i.test(tag)) add((new RegExp("\\bcontent\\s*=\\s*[\"']\\s*(" + alt + ")\\s*[\"']", "i").exec(tag) || [])[1])
    }
  }
  const w = Math.max(40, Math.min(2000, Math.floor(window) || 400))
  for (const lb of text.matchAll(/CRICOS(?! ?provider)/gi)) {
    const span = text.slice(lb.index! + lb[0].length, lb.index! + lb[0].length + w)
    const re = new RegExp("(?<![0-9A-Za-z])(" + alt + ")(?![0-9A-Za-z])")
    const hit = re.exec(span)
    if (hit) add(hit[1])
    // CF-247 s2211 (release 288 §1): with `every`, the same expression is applied again after each code it found, to the end of the window
    if (opts.every) for (let at = hit ? hit.index + hit[0].length : span.length, h = re.exec(span.slice(at)); h; at += h.index + h[0].length, h = re.exec(span.slice(at))) add(h[1])
  }
  return out
}

// The fee block runs from the fee pattern's start to fee_block_end (when set), so a figure from another block is never read
export function readFee(text: string, m: Mapping, year: number): { amount: number; quote: string; index: number } | null {
  const p = m.patterns?.fee
  if (!anchored(p)) return null  // C32
  return readFeeDetail(text, m, year).fee
}
// L43 (C33): what follows the low end of a printed range or of a rise ("18,150 to 21,500", "A$18,150.00 - A$21,500.00", "AUD 18,150 to AUD 21,500")
const RANGE_TAIL = /^(?:[.][0-9]{1,2})?\s*(?:-|–|—|[Tt][Oo](?![A-Za-z]))\s*(?:[A-Z]{0,3}\$|[A-Z]{3}(?![A-Za-z]))?\s?[0-9]/
// s1959 F: the year an amount belongs to, read from the page's own lines and not only from the matched text (a match can begin after the year of the
// first column). The amount's row decides; without a year there, the nearest row above it that prints one. In either, one year is that year, and
// as many years as the amount's row has figures pair in order. Anything else is unclear and never kept. null: no year is printed.
const FIGURES = /\$\s?[0-9](?:[0-9, ]*[0-9])?(?:[.][0-9]+)?|(?<![0-9])[0-9]{1,3}(?:[, ][0-9]{3})+(?![0-9])|(?<![0-9A-Za-z])[0-9]{5,6}(?![0-9A-Za-z])/g
const PRINTED_YEAR = /(?<![0-9,.$])20[0-9]{2}(?![0-9]|,[0-9])/g
const ROWS_UP = 40, ROWS_DOWN = 2  // fixed: how far one amount's heading, and a year printed under it, are looked for
export function amountYear(text: string, matchFrom: number, matchTo: number, from: number, to: number): number | "unclear" | null {
  const bracket = /^\s*[(\[]\s*(20[0-9]{2})\s*[)\]]/.exec(text.slice(to, to + 16))
  if (bracket) return Number(bracket[1])
  type Row = { from: number; to: number }
  const all = (re: RegExp, r: Row) => [...text.slice(r.from, r.to).matchAll(re)].map((x) => ({ at: r.from + x.index!, t: x[0] }))
  const years = (r: Row) => all(PRINTED_YEAR, r).map((x) => ({ at: x.at, y: Number(x.t) })), figures = (r: Row) => all(FIGURES, r)
  const distinct = (ys: { y: number }[]) => new Set(ys.map((x) => x.y)).size
  const lineAt = (at: number): Row => { const nl = text.indexOf("\n", at); return { from: at <= 0 ? 0 : text.lastIndexOf("\n", at - 1) + 1, to: nl < 0 ? text.length : nl } }
  const up = (r: Row): Row | null => r.from > 0 ? lineAt(r.from - 1) : null, down = (r: Row): Row | null => r.to < text.length ? lineAt(r.to + 1) : null
  // a page that prints each cell on its own line: neighbouring lines holding only a figure are one row, and so are neighbouring lines that print years
  const bare = (r: Row) => { const f = figures(r); return f.length === 1 && !/[0-9]/.test(text.slice(r.from, r.to).replace(f[0].t, "")) && r.to - r.from - f[0].t.length <= 4 }
  const row = { ...lineAt(from) }
  if (bare(row)) {
    for (let k = up(row), i = 0; k && bare(k) && i < ROWS_UP; k = up(k), i++) row.from = k.from
    for (let k = down(row), i = 0; k && bare(k) && i < ROWS_UP; k = down(k), i++) row.to = k.to
  }
  const figs = figures(row), n = Math.max(1, figs.length), nth = Math.max(0, figs.filter((x) => x.at <= from).length - 1)
  // one amount under several years is always unclear (T1), and so is a row with a cell missing
  const pick = (ys: { y: number }[]): number | "unclear" => distinct(ys) === 1 ? ys[0].y : n > 1 && ys.length === n ? ys[nth].y : "unclear"
  let head: Row | null = null, first = ""
  for (let k = up(row), i = 0; k && i < ROWS_UP; k = up(k), i++) {
    if (!head && years(k).length) {
      head = { ...k }
      if (!figures(k).length) for (let q = up(k); q && years(q).length && !figures(q).length && i < ROWS_UP; q = up(q), i++) { head.from = q.from; k = q }
    }
    const f = figures(k)[0]?.at, y = years(k)[0]?.at
    if (f !== undefined || y !== undefined) first = y === undefined || (f !== undefined && f < y) ? "figure" : "year"
  }
  // s1959 F (S3-Release-QA 22:19): under a heading that prints two or more different years (year columns), the amount's year is its column. A
  // year printed in the amount's own row is then a label (a cohort, an intake), never the column: the row's figures must pair one to one with the
  // heading's years, or the amount is unclear and held.
  const hy = head ? years(head) : []
  if (head && distinct(hy) > 1 && head.to < from) return hy.length === n ? hy[nth].y : "unclear"
  const own = years(row)
  if (own.length) {
    const y = pick(own)
    // the row's year may be a label here too: the first line over these rows of figures that prints a year and no figure prints another year (one
    // column, "2026"), or the row's only year comes after a later figure ("A$40,000 a year, A$42,000 from 2027"). s1959 F (S3-Release-QA 23:19):
    // a note with no year between that heading and the row ("All figures in Australian dollars") does not end the heading's column; a gap is held
    let over = up(row)
    for (let i = 0; over && i < ROWS_UP && (figures(over).length || !years(over).length); i++) over = up(over)
    const later = figs.find((x) => x.at >= to)?.at
    return y !== "unclear" && distinct(own) === 1 && ((over && years(over).some((x) => x.y !== y)) || (later !== undefined && own.every((x) => x.at > later))) ? "unclear" : y
  }
  // a year printed under the amount, before any other figure
  const under: number[] = []
  for (let k = down(row), i = 0; k && i < ROWS_DOWN && !figures(k).length; k = down(k), i++) under.push(...years(k).map((x) => x.y))
  const after = years({ from: to, to: Math.max(to, matchTo) }).map((x) => x.y)
  // no year on the amount's row or over it: a year printed only further down may belong to a note ("Fees for 2027 will be published later"), so it is unclear
  if (!head) return after.length ? "unclear" : null
  const y = pick(years(head))
  if (head.to < matchFrom) return !after.length ? null : y !== "unclear" && after.every((k) => k === y) ? y : "unclear"  // a year above the match can only contradict
  // amount first, its year under it: the year above belongs to the amount before
  return y !== "unclear" && first === "figure" && under.some((k) => k !== y) ? "unclear" : y
}
// reader fix (a): the same read, saying why there is no fee; amount_unparsed when the pattern found a figure that no amount form reads
export type FeeDetailStatus = "read" | "no_match" | "amount_unparsed" | "pattern_year_not_target" | "year_not_associated"
export function readFeeDetail(text: string, m: Mapping, year: number, from = 0, tries = 0): { fee: { amount: number; quote: string; index: number; matched_year?: number } | null; status: FeeDetailStatus } {
  const none = { fee: null, status: "no_match" as const }
  const p = m.patterns?.fee
  if (!anchored(p)) return none  // C32
  const re0 = rx(yearize(p!, year))
  if (!re0) return none  // s1583: bad_pattern is reported by readFields
  const re = new RegExp(re0.source, re0.flags.replace("d", "") + "d")  // s1959 F: match indices locate the amount inside the match
  const r00 = re.exec(text.slice(from))  // CF-247 s1932 (part K): the read may start at a later match of the pattern
  if (!r00) return none
  const r0 = { index: from + r00.index }
  let scope = text.slice(r0.index)
  const end = m.patterns?.fee_block_end
  const endRe = rx(end); if (endRe) { const cut = scope.search(endRe); if (cut > 0) scope = scope.slice(0, cut) }
  const r = re.exec(scope)  // the year's figure must lie inside the block
  if (!r) return none
  // L43 (C33): a range ("A$18,150 - $21,500", "18,150 to 21,500") is never one value
  const tail = scope.slice(r.index + r[0].length, r.index + r[0].length + 24)
  if (RANGE_TAIL.test(tail)) return none
  // s1959 F: a pattern with a named year group names its amount too ((?<amount>...)); the year group is never read as the amount
  if (r.groups?.year != null && r.groups?.amount == null) return none
  const amount = r.groups?.amount != null ? feeAmount(r.groups.amount) : feeAmount(r[1])
  if (!Number.isFinite(amount)) return { fee: null, status: "amount_unparsed" }
  if (amount < 1000 || amount > 500000) return none  // fixed: a tuition figure outside this range is a misread, not a fee
  // s1959 F: a pattern with a named year group carries the matched value's own year
  const matchedYear = r.groups?.year != null && /^20[0-9]{2}$/.test(r.groups.year) ? Number(r.groups.year) : undefined
  // s1959 F (S3-Release-QA 20:24): the year must belong to this amount. The value's year (its named year group, else the pattern's one year) must
  // be the target, and the year printed nearest before the amount inside the match (else nearest after it) must be that same year. A match
  // that fails either is not this year's fee: the next match is tried (a valid later sibling is still read), and if none qualifies the
  // reason is reported. A match that prints no year leaves the year to D74's year sources, as before.
  const pyi = patternYearInfo(p, year)
  const valueYear = matchedYear ?? pyi.year
  const span = (r.groups?.amount != null ? r.indices?.groups?.amount : r.indices?.[1]) ?? null
  const own = span ? amountYear(text, r0.index + r.index, r0.index + r.index + r[0].length, r0.index + span[0], r0.index + span[1]) : null
  const notTarget = valueYear !== null && valueYear !== year
  const notAssociated = !notTarget && own !== null && own !== (valueYear ?? year)
  if (notTarget || notAssociated) {
    const reason = notTarget ? "pattern_year_not_target" as const : "year_not_associated" as const
    if (tries >= 50) return { fee: null, status: reason }  // fixed: a fire guard on one page's matches
    const next = readFeeDetail(text, m, year, r0.index + r.index + 1, tries + 1)
    return next.fee || next.status === "amount_unparsed" || next.status === "pattern_year_not_target" || next.status === "year_not_associated" ? next : { fee: null, status: reason }
  }
  return { fee: { amount, quote: r[0].replace(/\s+/g, " ").slice(0, 300), index: r0.index + r.index, ...(matchedYear != null ? { matched_year: matchedYear } : {}) }, status: "read" }
}

// s1588: the edge engine's fee read honours the mapping's html_scope (the international block by its markup); the text it read from is returned for
// the period label
export function readFeeScoped(raw: string, text: string, m: Mapping, year: number): { amount: number; quote: string; index: number; text: string } | null {
  const t = m.page_view?.html_scope ? (() => { const sc = scopeHtml(raw, m.page_view!.html_scope); return sc ? prepareText(sc) : "" })() : text
  const f = t ? readFee(t, m, year) : null
  return f ? { ...f, text: t } : null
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

// Reader fix (RULE 0.1 approval, Platform Admin 10 Dec 2026 06:00 AEDT): a university's own course data address. A mapping may declare
// page_view { type: "data_path", template: "/<path>/{year}/<words>/{any}/{slug}" }: the university serves the course's international data from its
// own host at that address. {year} is four digits, {any} one path segment and {slug} the last path segment of the course's official link (the
// database binds the slug to the link: security.d74_same_course_page_v2). The template is configuration; no address is written here.
export function dataPathTemplateOk(template: string | undefined | null): boolean {
  const t = String(template ?? "")
  return t.length <= 300 && /^(\/(?:[A-Za-z0-9._~-]|\{(?:year|any|slug)\})+)+\/?$/.test(t) && t.split("{slug}").length === 2  // fixed: template length
}
export function dataPathMatches(url: string | null | undefined, m: Mapping): boolean {
  const t = m.page_view?.type === "data_path" ? m.page_view.template : null
  if (!t || !dataPathTemplateOk(t) || !url) return false
  const path = (/^https?:\/\/[^/?#]+(\/[^?#]*)?/i.exec(String(url))?.[1] || "/").toLowerCase().replace(/\/+$/, "")
  const body = t.toLowerCase().replace(/\/+$/, "").split(/(\{(?:year|any|slug)\})/).map((x) =>
    x === "{year}" ? "[0-9]{4}" : x === "{any}" || x === "{slug}" ? "[^/]+" : x.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("")
  return new RegExp("^" + body + "$").test(path)
}

// the international view: the mapping's marker (or "international") must sit within the fee block, not a domestic or CSP block. A page at the
// mapping's declared data address (page_view data_path) is the international view the university serves, and when the mapping names a marker the
// page must print it too (configuration, anywhere on the page); its year still comes from the mapping's own year_context and patterns.
// CF-247 s1903 (engine role, view window; Platform Admin approvals 11 Dec 2026 19:28 and 20:18): with no fee match, the view's marker is looked for in
// the first page_view.window_chars characters of the page, a mapping setting (configuration per university, 1,000 to 16,000, checked by
// security.uni_adapter_mapping_check_v1). A mapping that does not set it keeps the 4,000 characters read before, so no reading changes at release.
// It is never the whole page, and the fee pattern does not switch the check off.
export const VIEW_WINDOW_DEFAULT = 4000  // fixed: the reading every mapping without page_view.window_chars was qualified on
export function viewWindow(m: Mapping): number {
  const w = m.page_view?.window_chars
  return typeof w === "number" && Number.isInteger(w) && w >= 1000 && w <= 16000 ? w : VIEW_WINDOW_DEFAULT  // fixed: the mapping check's own range
}
// CF-247 s2315 (Reader-InternationalViewBySuffix, release 505 §2): a mapping whose page_view is intl_url and names a suffix says which address is the
// international view. The page's own address must carry it: the word "international" somewhere on the page (a menu link) proves nothing about the
// view. A suffix that starts with "?" or "&" names query pairs, and each must be in the address once with exactly that value (the rule of
// security.declared_view_prepare_v1: a repeated key is never the view). Any other suffix is the end of the path, whatever the case and with or
// without a closing "/". {year} is the year read. A "#" suffix is never proved, because a stored address does not keep it reliably.
export function addressCarriesSuffix(url: string | null | undefined, suffix: string, year?: number): boolean {
  let want = suffix.trim()
  if (want.includes("{year}")) { if (!year) return false; want = want.split("{year}").join(String(year)) }
  if (!url || !want || want.startsWith("#")) return false
  const address = String(url).split("#")[0], q = address.indexOf("?")
  if (want.startsWith("?") || want.startsWith("&")) {
    const have = q < 0 ? [] : address.slice(q + 1).split("&"), pairs = want.slice(1).split("&").filter(Boolean)
    const key = (x: string) => x.split("=")[0].toLowerCase()
    return pairs.length > 0 && pairs.every((p) => have.includes(p) && have.filter((h) => key(h) === key(p)).length === 1)
  }
  const bare = (x: string) => { let t = x.toLowerCase(); while (t.endsWith("/")) t = t.slice(0, -1); return t }
  const end = bare(want)
  return !!end && bare(q < 0 ? address : address.slice(0, q)).endsWith(end)
}
export function internationalView(text: string, m: Mapping, year?: number, url?: string | null): boolean {
  if (m.page_view?.type === "data_path" && dataPathMatches(url, m)) return !m.page_view.marker || !!rx(m.page_view.marker)?.test(text)
  // s2315: the address carries the suffix and the page prints the word (an empty shell saved at the right address is not the view); no suffix: as before
  const suffix = m.page_view?.type === "intl_url" ? String(m.page_view.suffix ?? "").trim() : ""
  if (suffix && !addressCarriesSuffix(url, suffix, year)) return false
  if (m.page_view?.type === "none" || m.page_view?.type === "intl_url") return /international/i.test(text)
  const mark = rx(m.page_view?.marker || "international")
  // s1583: the fee block is found with the whole (year-filled) fee pattern; cutting the pattern at its first "[" made an invalid expression
  const fee = m.patterns?.fee && year ? rx(yearize(m.patterns.fee, year))?.exec(text) ?? null : null
  const around = fee ? text.slice(Math.max(0, fee.index - 200), fee.index + 400) : text.slice(0, viewWindow(m))
  return !!mark && mark.test(around) && !/\b(domestic|commonwealth supported|CSP)\b[^.]{0,40}\bfee\b/i.test(around.slice(0, 120))
}

// CF-247 s1932 (part K, Platform Admin approval by name 12 Dec 2026 09:22): the fee is read inside the international section, not only at the first
// match of the fee pattern. A match is international when the view marker is printed beside it (200 characters before to 400 after, as before), or when
// the nearest view label printed before it is the marker (not a domestic label) and lies within the mapping's view window (page_view.window_chars).
// Every match of the pattern is tried in page order; the first international one is read. Nothing here names a university or a value.
const DOMESTIC_LABEL = /\b(domestic|commonwealth supported|CSP)\b/gi  // the same words the view check refuses beside a fee (unchanged)
export function internationalAt(text: string, m: Mapping, index: number): boolean {
  const mark = rx(m.page_view?.marker || "international", "gi")
  if (!mark) return false
  const near = text.slice(Math.max(0, index - 200), index + 400)
  if (new RegExp(mark.source, "i").test(near) && !/\b(domestic|commonwealth supported|CSP)\b[^.]{0,40}\bfee\b/i.test(near.slice(0, 120))) return true
  const before = text.slice(Math.max(0, index - viewWindow(m)), index)
  let lastMark = -1, lastDom = -1
  for (const x of before.matchAll(mark)) lastMark = x.index! + x[0].length
  for (const x of before.matchAll(DOMESTIC_LABEL)) lastDom = x.index!
  return lastMark >= 0 && lastMark > lastDom
}
// the fee matches in page order, the first one inside the international section, and whether any match was seen at all
export function readFeeInternational(text: string, m: Mapping, year: number): { fee: { amount: number; quote: string; index: number; matched_year?: number } | null; status: "read" | "no_match" | "amount_unparsed" | "fee_range" | "not_international_view" | "pattern_year_not_target" | "year_not_associated"; tried: number } {
  const re = anchored(m.patterns?.fee) ? rx(yearize(m.patterns!.fee!, year), "gi") : null
  if (!re) return { fee: null, status: "no_match", tried: 0 }
  let tried = 0, intlSeen = false, seen: "no_match" | "amount_unparsed" | "pattern_year_not_target" | "year_not_associated" = "no_match"
  for (const x of text.matchAll(re)) {
    if (++tried > 50) break  // fixed: a fire guard on one page's matches
    if (!x[0].length || !internationalAt(text, m, x.index!)) continue
    intlSeen = true
    const tail = text.slice(x.index! + x[0].length, x.index! + x[0].length + 24)
    if (RANGE_TAIL.test(tail)) return { fee: null, status: "fee_range", tried }  // L43 (C33): a range is never one value, and no later figure stands in for it
    const r = readFeeDetail(text, m, year, x.index!, 50)  // s1959 F: this loop tries the next match itself, inside the international section
    if (r.fee) return { fee: r.fee, status: "read", tried }
    if (r.status === "amount_unparsed") seen = "amount_unparsed"
    else if ((r.status === "pattern_year_not_target" || r.status === "year_not_associated") && seen === "no_match") seen = r.status  // s1959 F
  }
  return { fee: null, status: tried === 0 ? "no_match" : !intlSeen ? "not_international_view" : seen, tried }
}

export function feeRangeRefused(text: string, m: Mapping, year: number): boolean {
  const p = m.patterns?.fee
  if (!anchored(p)) return false
  const r = rx(yearize(p!, year))?.exec(text)
  if (!r) return false
  return RANGE_TAIL.test(text.slice(r.index + r[0].length, r.index + r[0].length + 24))
}

// s1588 (SS-Pilot F5: the s1575 reader found IELTS on 1 of 687 AU pages, because its lowest-band clause was required): read the IELTS overall score
// from the page's own words in three layouts: "overall 6.5" / "6.5 overall score" / "minimum of 6.5", a table row (the label, then the overall and
// the four bands), and a band list (Listening 6.0, Reading 6.0, ...). Each band named on the page is kept; the lowest band is the smallest named one,
// or the page's "no band below" figure. Values outside 4 to 9, or a band above the overall, are refused.
const BAND = "([4-9](?:\\.[05])?)"
// Universal English reader (APPROVED BY NAME, Platform Admin 10 Dec 2026 23:08 AEDT, "Update universal reader"): a score printed BEFORE the test's
// name, for every country and university ("6.5 IELTS", "6.5 IELTS overall", "a minimum of 6.0 IELTS (Academic) with no band below 5.5", "6.5 overall in
// IELTS"). The score is read only when the words after the name state no overall of their own, and only from the same line. A score that belongs to
// something printed just before it (another test, a qualification such as an ATAR or GPA, a band, a year or another count) is not the test's score.
// The same forms are reader rules english.score_lead_patterns and english.score_lead_owner_patterns on the D74 side (security.ielts_named_block_v2).
const LEAD_REACH = 120  // fixed: the words before a test's name that are looked at (one line)
const LEAD_TAIL = "\\s+(?:(?:overall\\s+)?(?:band\\s+)?(?:score\\s+)?(?:or\\s+(?:above|higher|better|more)\\s+)?(?:in|on)\\s+(?:the\\s+)?)?$"
const LEAD_OWNER = new RegExp("(?:\\b(?:IELTS|TOEFL|iBT|PTE|Pearson|Cambridge|CAE|CPE|C1|C2|OET|Duolingo|DET|CELPIP|LanguageCert|TOEIC|ATAR|GPA|WAM|NCEA|GCSE|IB|A-?levels?)\\b"
  + "(?:[^0-9A-Za-z]|\\b(?:Academic|UKVI|iBT|overall|total|band|score|scores|minimum|of|is|at|least|required|requirement|equivalent|Advanced|Proficiency|English|Test)\\b)*"
  + "|\\b(?:bands?|sections?|components?|skills?|sub-?scores?|sub-?tests?|listening|reading|writing|speaking|below|under|than|years?|levels?|grades?|units?|semesters?|weeks?|months?|credits?|points?|stages?|modules?|pages?|steps?|terms?)\\b[^0-9A-Za-z]*)$", "i")
export function scoreBefore(text: string, at: number, num: string): { value: string; lead: string } | null {
  let pre = text.slice(Math.max(0, at - LEAD_REACH), at)
  const nl = pre.lastIndexOf("\n")
  if (nl >= 0) pre = pre.slice(nl + 1)
  const m = new RegExp(`(?<![0-9.])${num}(?![0-9]|\\.[0-9])${LEAD_TAIL}`, "i").exec(pre)
  if (!m || LEAD_OWNER.test(pre.slice(0, m.index))) return null
  return { value: m[1], lead: m[0] }
}
export function readIelts(text: string): { overall: number; lowest_band: number | null; bands?: Record<string, number>; quote: string } | null {
  for (const at of text.matchAll(/IELTS(?![- ]?(?:Life Skills|UKVI General))/gi)) {
    const raw0 = text.slice(at.index!, at.index! + 240).split("\n").slice(0, 3).join(" ")  // fixed: the words that follow the label
    const cut = raw0.slice(5).search(/\b(TOEFL|PTE|Pearson|Cambridge|Duolingo|OET|CAE|C1 Advanced)\b/i)  // the next test's scores are not IELTS bands
    const win = cut >= 0 ? raw0.slice(0, cut + 5) : raw0
    if (/\bIELTS\s+(?:test|centre|preparation|course)s?\b/i.test(win.slice(0, 30))) continue
    let overall: number | null = null, lowest: number | null = null, lead: { value: string; lead: string } | null = null
    const bands: Record<string, number> = {}
    const row = new RegExp(`^IELTS(?:\\s*\\(?(?:Academic|Indicator)\\)?)?(?:\\s+UKVI)?\\s*:?\\s*${BAND}\\s+${BAND}\\s+${BAND}\\s+${BAND}\\s+${BAND}\\b`, "i").exec(win)
    if (row) {
      overall = Number(row[1]); const b = [2, 3, 4, 5].map((k) => Number(row[k])); lowest = Math.min(...b)
    } else {
      // CF-247 s1932 (part L, Platform Admin approval by name 12 Dec 2026 09:22): a labelled score is read whatever label words sit between "overall"
      // and the score, and whatever mark separates them ("IELTS overall minimum - 6", "Overall band score required: 6.5", "overall = 7")
      const o = new RegExp(`overall(?:\\s+(?:band|score|scores|minimum|min\\.?|requirement|required|of))*\\s*[:=\\-–—]?\\s*${BAND}\\b|\\b${BAND}\\s*(?:\\(?\\s*)?overall|minimum(?:\\s+overall)?(?:\\s+score)?(?:\\s+of)?\\s*${BAND}\\s+overall|IELTS(?:\\s*\\(?Academic\\)?)?\\s*:?\\s*${BAND}\\s*(?:\\(|,|;|$|\\s+with|\\s+and)`, "i").exec(win)
      lead = o ? null : scoreBefore(text, at.index!, BAND)  // universal English reader: the score printed before the name
      if (!o && !lead) continue
      overall = Number(o ? o[1] ?? o[2] ?? o[3] ?? o[4] : lead!.value)
      for (const b of win.matchAll(new RegExp(`\\b(listening|reading|writing|speaking)\\s*:?\\s*(?:of\\s*)?${BAND}\\b`, "gi"))) bands[b[1].toLowerCase()] = Number(b[2])
      const nb = new RegExp(`(?:no (?:band|individual band|sub-?score|component)[^0-9]{0,30}(?:less|lower|below)(?: than)?|with no band below|(?:minimum|at least) ${BAND} in (?:each|all|every) (?:band|component|sub-?test)|(?:section|band|component|sub-?test|skill)s?\\s+(?:minimum|min\\.?)\\s*[:=\\-–—]?|each (?:band|component|sub-?test)[^0-9]{0,20}|in each (?:band|component)[^0-9]{0,10}|minimum band scores? of)\\s*${BAND}?`, "i").exec(win)
      const vals = Object.values(bands)
      lowest = nb ? Number(nb[1] ?? nb[2]) : vals.length === 4 ? Math.min(...vals) : null
      // Engine-EnglishBandPhrases: "no band below 6.5 in writing" is not a rule for every band; a band named with no score read for it leaves the lowest band unread
      const named = new Set([...win.matchAll(/\b(listening|reading|writing|speaking)\b/gi)].map((x) => x[1].toLowerCase()))
      if (nb && (/^\s+(?:in|for)\s+(?:the\s+)?(?:listening|reading|writing|speaking)\b/i.test(win.slice(nb.index + nb[0].length))
        || ([...named].some((k) => !(k in bands)) && !(named.size === 4 && vals.length === 0)))) lowest = null
      if (lowest !== null && !Number.isFinite(lowest)) lowest = null
    }
    if (!(overall! >= 4 && overall! <= 9) || (lowest !== null && lowest > overall!)) continue
    return { overall: overall!, lowest_band: lowest, ...(Object.keys(bands).length ? { bands } : {}), quote: ((lead?.lead ?? "") + win).replace(/\s+/g, " ").slice(0, 200) }
  }
  return null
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

export type IntakeRow = { period: string; campus: string; date: string | null; year: number; kind: string; quote: string; year_basis?: string; year_quote?: string; calendar_scope?: unknown }
// s1581: every intake pattern of the mapping (the legacy single pattern too); each row keeps the words it was read from; a page date is used only
// when the page prints the day, month and year (dated); a row or named session takes its date only from the university's official calendar (Rule B)
export function readIntakesV2(text: string, m: Mapping, year: number, url?: string | null): { rows: IntakeRow[]; status: "read" | "no_intake_pattern" | "no_match" | "bad_pattern"; month_only_seen: boolean } {
  const pats: IntakePattern[] = [...(m.patterns?.intakes || [])]
  if (m.patterns?.intake) pats.push({ kind: "row", re: m.patterns.intake })
  const py = pageYear(text, url, m, year)  // s1588 (D11)
  const usable = pats.filter((p) => (["dated", "row", "named"].includes(p.kind) && anchored(p.re)) || (["session", "month"].includes(p.kind) && !!py))  // C32 / D11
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
      const inherited = p.kind === "session" || p.kind === "month"  // D11: the year comes from the page's own year_context
      const pyi = patternYearInfo(p.re, year)
      if (!inherited && g.year == null && pyi.ambiguous) continue  // s1959 F: a pattern naming two years with no year group is held, never guessed
      const y = inherited ? py!.year : g.year != null ? Number(g.year) : (pyi.year ?? year)  // s1959 F: the pattern's own year
      if (y !== year && y !== year + 1) continue  // C32: only the anchored years
      let period = (p.period ?? (g.period ? `${g.period}${g.num ? " " + g.num : ""}` : `${r[1] ?? ""} ${r[2] ?? ""}`)).replace(/\s+/g, " ").trim()
      let date: string | null = null
      if (p.kind === "month") {
        const mon = String(g.month || "").replace(/^./, (c) => c.toUpperCase())
        const target = m.calendar?.months?.[mon]
        period = typeof target === "string" ? target : mon  // several periods start that month: ambiguous, so no date
        if (typeof target === "string" && m.calendar?.year === y) date = m.calendar?.periods?.[target] ?? null
      } else if (p.kind === "dated" && g.day && g.month) {
        // s1808: a month written as its number (a schema.org startDate, 2027-03-08) as well as its name
        const mo = /^\d{1,2}$/.test(String(g.month)) && Number(g.month) >= 1 && Number(g.month) <= 12 ? Number(g.month) : MONTH_NO[String(g.month).slice(0, 3).toLowerCase()]
        if (mo) date = `${y}-${String(mo).padStart(2, "0")}-${String(Number(g.day)).padStart(2, "0")}`
      } else if (m.calendar?.year === y) date = m.calendar?.periods?.[period] ?? null  // Rule B: a date only from the official calendar
      const key = `${period}|${campus}|${y}`
      if (seen.has(key)) continue
      seen.add(key)
      rows.push({ period, campus, date, year: y, kind: p.kind, quote: r[0].replace(/\s+/g, " ").slice(0, 200),
        ...(inherited ? { year_basis: "page", year_quote: py!.quote, calendar_scope: m.calendar?.scope ?? null } : {}) })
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

// CF-247 s1902 (field check ledger, Platform Admin 11 Dec 2026 20:18): the reader records, per field, that the page prints no target-year value, so
// "absent on page" is provable from the reader's own record. A field is absent only when the page is read as the international view, nothing was
// read for the field (no match, or no pattern for it), and the target year is printed nowhere in the text that field is read from (intakes: and no
// month-only start wording, which a calendar may date). The years the page does print are recorded beside it ("prints 2026 only").
export function printedYears(t: string): number[] {
  return [...new Set([...String(t || "").matchAll(/\b(20[0-9]{2})\b/g)].map((x) => Number(x[1])))].sort((a, b) => a - b).slice(0, 12)  // fixed: a short list
}
export function yearPresence(feeText: string, text: string, year: number, intl: boolean, feeStatus: string, intakeStatus: string, monthOnly: boolean) {
  const fy = printedYears(feeText), iy = feeText === text ? fy : printedYears(text)
  return {
    target_year: year,
    fee_years: fy,
    intake_years: iy,
    fees_absent: intl && ["no_match", "no_fee_pattern", "no_page_year"].includes(feeStatus) && !fy.includes(year),
    intakes_absent: intl && ["no_match", "no_intake_pattern"].includes(intakeStatus) && !monthOnly && !iy.includes(year),
  }
}

// CF-247 s1932 (part L, Platform Admin approval by name 12 Dec 2026 09:22): an explicit reason for every field the reading leaves empty, so no null is
// silent (the fee and intake reasons are the statuses above; the others say what the page did or did not print)
export function nullReasons(text: string, m: Mapping & { url_pattern?: string }, url: string | null | undefined, feeStatus: string, fee: unknown,
                            intakeStatus: string, intakeRows: number, raw = "", year = 0): Record<string, string> {
  const r: Record<string, string> = {}
  if (!fee) r.fee = feeStatus
  if (!intakeRows) r.intakes = intakeStatus
  if (!readIelts(text)) r.ielts = /IELTS/i.test(text) ? "ielts_label_no_score" : "no_ielts_label"
  if (!readCricosCodes(raw, text, m).length) r.cricos = "no_cricos_printed"
  if (!readDelivery(text).length) r.delivery = "no_delivery_words"
  if (!year || !readClosingDate(text, year)) r.closing_date = "no_closing_date_printed"
  if (!officialLink(url, m)) r.official_link = url ? "outside_url_pattern" : "no_url"
  return r
}

// one entry point for the fields-v1 route (edge engine and container run the same code)
export function readFields(text: string, m: Mapping & { url_pattern?: string }, year: number, url?: string | null, raw = "") {
  // s1588 (SS-Pilot B2): a mapping that names the international fee block by its markup reads the fee from that block only; without the block
  // the fee is held (not_international_view), never read from the page's first (domestic) block
  const scoped = m.page_view?.html_scope ? scopeHtml(raw, m.page_view.html_scope) : null
  const feeText = m.page_view?.html_scope ? (scoped ? prepareText(scoped) : "") : text
  const hasFee = anchored(m.patterns?.fee)
  const badFee = hasFee && !rx(yearize(m.patterns!.fee!, year))
  // CF-247 s1932 (part K): without an html_scope the fee is the first match of the pattern inside the international section (readFeeInternational);
  // the page counts as the international view when that fee was found there, or (no fee read) when the view check finds the marker as before
  const sect = hasFee && !badFee && !m.page_view?.html_scope && !["data_path", "none", "intl_url"].includes(String(m.page_view?.type || "")) ? readFeeInternational(feeText, m, year) : null
  const intl = m.page_view?.html_scope ? !!scoped : sect?.fee ? true : internationalView(text, m, year, url)
  const range = hasFee && (sect ? sect.status === "fee_range" : feeRangeRefused(feeText, m, year))
  const feeRead = sect ? (sect.fee ? { fee: sect.fee, status: "read" as const } : sect.status === "amount_unparsed" ? { fee: null, status: "amount_unparsed" as const } : null)
                       : hasFee && intl && !range ? readFeeDetail(feeText, m, year) : null  // reader fix (a): amount_unparsed is reported
  // s1959 F (S2-Reader correction): a fee pattern that reads another year (a printed 2026, or {next_year} alone) is never labelled the target
  // year. A pattern that names no year keeps the target year; D74's year sources must still prove it.
  const fpy = hasFee && !badFee ? patternYearInfo(m.patterns!.fee, year) : { year: null, ambiguous: false, group: false }
  const feeValueYear = fpy.group ? (feeRead?.fee as any)?.matched_year ?? null : fpy.year
  const feeAmbiguous = fpy.ambiguous || (fpy.group && !!feeRead?.fee && feeValueYear == null)
  const feeOtherYear = !feeAmbiguous && feeValueYear !== null && feeValueYear !== year
  let fee: any = feeRead?.fee && !feeOtherYear && !feeAmbiguous ? { ...feeRead.fee, year } : null
  if (fee) delete fee.matched_year
  // s1808 (COORD-20261208-428): a mapping that asks for it reads its intake patterns over the page's schema.org course data too
  const intakes = readIntakesV2(m.json_ld?.course_instances === true ? text + courseInstanceBlock(raw) : text, m, year, url)
  // s1581: say why nothing was read (silent no-op lesson): a missing pattern is never an empty answer
  let feeStatus = !hasFee ? "no_fee_pattern" : badFee ? "bad_pattern" : feeAmbiguous ? "pattern_year_ambiguous" : feeOtherYear ? "pattern_year_not_target" : range ? "fee_range" : fee ? "read" : sect ? (sect.status === "read" ? "no_match" : sect.status)
                  : !intl ? "not_international_view" : feeRead?.status === "amount_unparsed" || feeRead?.status === "pattern_year_not_target" || feeRead?.status === "year_not_associated" ? feeRead.status : "no_match"
  if (!hasFee && m.fee?.year_from_page) {  // s1588 (D13): the fee takes the page's own year
    const pf = readFeePageYear(feeText, url, m, year)
    feeStatus = pf.status === "read" && !intl ? "not_international_view" : pf.status
    fee = feeStatus === "read" ? pf.fee : null
  } else if (!hasFee && m.fee?.year_from_schedule) {  // CF-247 s2151 (release 115b): the year is proved by the university's fee list, in the database
    const sf = readFeeScheduleYear(feeText, m, year)
    feeStatus = sf.status === "read" && !intl ? "not_international_view" : sf.status
    fee = feeStatus === "read" ? sf.fee : null
  }
  // s1588 (SS-Pilot B3): the fee's own label decides its period; a fee whose label matches no rule is held (no_period)
  let feePeriod = m.fee?.period ?? null
  if (fee && m.fee?.period_by_label?.length) {
    const lp = periodByLabel(feeText, fee.index ?? 0, String(fee.quote || "").length, m)
    if (lp) { feePeriod = lp.period; fee = { ...fee, period: lp.period, period_quote: lp.quote } } else { feeStatus = "no_period"; fee = null }
  }
  if (fee) { const { index: _i, ...rest } = fee; fee = rest }
  return {
    text_prep: TEXT_PREP,
    international_view: intl,
    fee,
    fee_status: feeStatus,
    fee_refused: feeStatus === "read" || feeStatus === "no_match" ? null : feeStatus,
    fee_period: feePeriod,
    cricos: readCricosCodes(raw, text, m)[0] ?? null,  // s1576: the same identity read as the engine (pattern, meta tag, label window)
    cricos_codes: readCricosCodes(raw, text, m),
    // CF-247 s2211 (release 288 §1): every code-shaped token in each CRICOS label's window (with the codes above); the shared-address own-code check
    // counts only this list, and only when it holds exactly one code
    cricos_label_list: readCricosCodes(raw, text, m, undefined, { every: true }),
    intakes: intakes.rows.map((x) => ({ period: x.period, campus: x.campus, date: x.date, year: x.year, kind: x.kind, quote: x.quote,
      ...(x.year_basis ? { year_basis: x.year_basis, year_quote: x.year_quote, calendar_scope: x.calendar_scope } : {}) })),
    intake_status: intakes.status,
    intake_month_only_seen: intakes.month_only_seen,  // month-only wording on the page: dating it waits for the Platform Admin (C32 / Rule B)
    ielts: readIelts(text),
    delivery: readDelivery(text),
    closing_date: readClosingDate(text, year),
    official_link: officialLink(url, m),
    year_presence: yearPresence(feeText, text, year, intl, feeStatus, intakes.status, intakes.month_only_seen),  // s1902: absent on page, per field
    null_reasons: nullReasons(text, m, url, feeStatus, fee, intakes.status, intakes.rows.length, raw, year),  // CF-247 s1932 (part L): why each empty field is empty
  }
}
