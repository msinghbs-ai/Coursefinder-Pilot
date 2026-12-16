// Engine-V74-ReaderNormalisation (PC-V74-PARALLEL-01, Platform Admin 15 Dec 2026): typed-candidate-v1. Turns one fields-v1 reading into typed records, each a
// candidate or a hold with its exact reasons, before anything is queued. Pure: no network, no AI, nothing written. Copied byte for byte into the reader
// container image beside ondemand.ts. It holds no university, campus, currency, label or pattern: every such rule arrives with the job.
//   - It never changes a value: a year is the year read, an amount the amount printed, a basis the basis the mapping or label states. Nothing is converted.
//   - A rule that is missing or cannot be read exactly is a hold of its own, never a guess.
//   - Each record is judged alone, so a bad one never removes a valid sibling.
import { pgRegex } from "./d74-proof.ts"
import { amountYear, dataPathMatches, prepareText } from "./ondemand.ts"
import { calendarDate } from "./ondemand-calendar.ts"

export const TYPED_CANDIDATE_V = "typed-candidate-v1"
export type TypedContext = { provider_id?: string; course_id?: string; evidence_id?: string; source_sha256?: string; evidence_role?: string; url?: string | null
  mapping_id?: string; mapping_version?: number; mapping_digest?: string; reader_build?: string; target_year: number }
// "name=pattern" entries, as fees.period_patterns (PostgreSQL regular expressions, case ignored). Role "commencement" is the only role that may date an intake,
// and role "tuition" the only one whose amount may be a course fee: any other name (a deposit, another audience's price) is a hold that says which.
// audience_patterns: role "international" is the only audience whose value may be offered.
export type TypedRules = { audience_patterns?: string[]; date_role_patterns?: string[]; fee_role_patterns?: string[]; currency_patterns?: string[]; period_patterns?: string[]; first_year_patterns?: string[]; note_patterns?: string[] }
export type TypedCandidate = { v: string; field: "fees" | "intakes"; ordinal: number; disposition: "candidate" | "hold"; holds: string[]; missing: string[]
  identity: { provider_id: string | null; course_id: string | null; printed_codes: string[] }; audience: "international" | "unproved"
  target_year: number; observed_year: { value: number | null; basis: string | null; quote: string | null }; value: Record<string, unknown>
  evidence: Record<string, unknown>; mapping: Record<string, unknown>; reader: Record<string, unknown>; proof: { audience: string | null; role: string | null; direct: boolean; words: string[] } }
export type RowContext = { line: string; at: number; length: number; before: string; after?: string; afterMarked?: boolean; heads?: Span[]; column?: string; from: number; campuses?: string[] }
type Span = { from: number; to: number; level?: number }  // level: 1 to 6 for h1 to h6, 7 for any other heading element

// course_id is kept when sent but not required: a job item names its evidence, and the database binds the evidence to its course
const REQUIRED = ["provider_id", "evidence_id", "source_sha256", "evidence_role", "mapping_id", "mapping_version", "mapping_digest", "reader_build"] as const
class RuleNotPortable extends Error {}
type Named = { name: string; re: RegExp }
function named(list: unknown, wordStart: boolean): Named[] {
  return (Array.isArray(list) ? list : []).map((x) => {
    const s = String(x), at = s.indexOf("="), re = at > 0 && s.slice(at + 1).trim() ? pgRegex(`${wordStart ? "\\y" : ""}(?:${s.slice(at + 1)})`, true, true) : null
    if (!re) throw new RuleNotPortable(s)
    return { name: s.slice(0, at).trim().toLowerCase(), re }
  })
}
// A dash is a dash and a space a space, whichever character prints it: a rule reads the page's own characters and their plain forms ("first\u2013year" is "first-year")
const plain = (t: string) => t.replace(/[\u2010-\u2015\u2212\uFE58\uFE63\uFF0D]/g, "-").replace(/[\u00A0\u1680\u2000-\u200A\u202F\u205F\u3000]/g, " ")
const UNSEEN = /[\u00AD\u034F\u061C\u180E\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]/g  // characters that print nothing: they can split a word no rule then finds
const hits = (rules: Named[], text: string) => { const own = found(rules, text), t = plain(text); return t === text ? own : own.concat(found(rules, t).filter((h) => !own.some((o) => o.name === h.name && o.from === h.from && o.to === h.to))) }
const found = (rules: Named[], text: string) => rules.flatMap((r) => [...text.matchAll(new RegExp(r.re.source, r.re.flags))].filter((m) => m[0]).map((m) => ({ name: r.name, from: m.index!, to: m.index! + m[0].length })))
// A label broken over two lines ("Commonwealth" / "supported") matches its rule only across the break. It is printed, so it is never passed over, but
// which value it belongs to is not proved: whatever it stands over is ambiguous (S3-Release-QA AF-1). A label complete on one of the lines is not broken.
const brokenLabels = (rules: Named[], text: string) => hits(rules, text.replace(/\n/g, " ")).filter((h) => {
  const parts = text.slice(h.from, h.to).trim().split("\n")
  return parts.length > 1 && !parts.some((t) => hits(rules.filter((x) => x.name === h.name), t).length)
})
const printedYears = (t: string) => [...new Set([...t.matchAll(/(?<![0-9])20[0-9]{2}(?![0-9])/g)].map((m) => Number(m[0])))]
// a printed day and month (with or without its year), or an ISO date: where one date's words end and the next date's begin
const A_DATE = /(?<![0-9])[0-9]{1,2}(?:st|nd|rd|th)?[ -](?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? [0-9]{1,2}(?![0-9])|(?<![0-9])[0-9]{4}-[0-9]{2}-[0-9]{2}(?![0-9])/gi
// a printed amount of money: a dollar figure, or a figure with a thousands separator
const AN_AMOUNT = /\$\s?[0-9](?:[0-9, ]*[0-9])?(?:[.][0-9]+)?|(?<![0-9])[0-9]{1,3}(?:[, ][0-9]{3})+(?![0-9])(?:[.][0-9]+)?/g
const NEUTRAL = "neutral"
// between two dates of one line: the rest of the first (its year), then a range word or dash, or only list separators; a weekday may stand before the second
const RANGE_GAP = /^\s*,?\s*(?:20[0-9]{2})?\s*(?:-|–|—|to|until)\s*(?:[a-z]+day,?\s*)?$/i, LIST_GAP = /^\s*,?\s*(?:20[0-9]{2})?\s*(?:[,;&|/•·]|and|or)+\s*(?:and|or)?\s*(?:[a-z]+day,?\s*)?$/i

const MONTH_STEMS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
const statesMonth = (quote: string, date: string) => new RegExp(`(?<![a-z])${MONTH_STEMS[Number(date.slice(5, 7)) - 1]}(?:[a-z]{0,6})(?![a-z])`, "i").test(quote)

// What the page says a printed date is. The header over the date's own table column decides, unless the row itself says otherwise. Without a proved column,
// the words on the date's line decide: with several roles on it only the words between the dates either side count. With no role on the line, the nearest
// line above that names one decides, but only for a line printing that one date: a row of several dates under a header needs its column.
export const dateRole = (ctx: RowContext | null | undefined, rules: TypedRules) => printedRole(ctx, rules.date_role_patterns, A_DATE, false, rules.audience_patterns)
// What the page says a printed amount is for, by the same rule. A column headed only by a year ("2027") says nothing about that, so the row's own words decide,
// then the nearest line above that names a role, whatever other years' amounts stand in the row.
export const feeRole = (ctx: RowContext | null | undefined, rules: TypedRules) => printedRole(ctx, rules.fee_role_patterns, AN_AMOUNT, true, rules.audience_patterns)
function printedRole(ctx: RowContext | null | undefined, patterns: unknown, others: RegExp, yearColumn: boolean, audiences: unknown = []): { role: string | null; basis: string | null } {
  if (!Array.isArray(patterns) || !patterns.length) return { role: null, basis: "rule_missing" }
  if (!ctx) return { role: null, basis: null }
  // a "neutral" entry names column headings that say nothing about the value ("Date"); it counts only when it is the whole heading,
  // and so does a heading that only names an audience ("International"), which is judged on its own
  const all = named(patterns, true), rs = all.filter((x) => x.name !== NEUTRAL), on = hits(rs, ctx.line), roles = (h: { name: string }[]) => [...new Set(h.map((x) => x.name))]
  const byYear = yearColumn && ctx.column != null && !hits(rs, ctx.column).length && printedYears(ctx.column).length === 1
  const plain = ctx.column != null && !hits(rs, ctx.column).length && hits([...all.filter((x) => x.name === NEUTRAL), ...named(audiences, true)], ctx.column.trim()).some((h) => h.from === 0 && h.to === ctx.column!.trim().length)
  if (ctx.column != null && !byYear && !plain) {
    const col = roles(hits(rs, ctx.column)), own = roles(on)
    if (!col.length) return { role: null, basis: "column" }
    return col.length === 1 && own.every((x) => x === col[0]) ? { role: col[0], basis: "column" } : { role: "ambiguous", basis: "column" }
  }
  const end = ctx.at + ctx.length, dates = [...ctx.line.matchAll(others)].map((m) => ({ from: m.index!, to: m.index! + m[0].length })).filter((d) => d.to <= ctx.at || d.from >= end)
  const above = ctx.before ? ctx.before + "\n" : "", broken = brokenLabels(rs, `${above}${ctx.line}\n${ctx.after ?? ""}`)
  if (broken.some((h) => h.to > above.length && h.from < above.length + ctx.line.length && !roles(on).includes(h.name))) return { role: "ambiguous", basis: "broken_label" }
  if (roles(on).length === 1 && (yearColumn || !dates.length)) return { role: on[0].name, basis: "line" }
  if (on.length) {
    // several dates on the line. The second of a range is an end, whatever the line starts with
    const prev = dates.filter((d) => d.to <= ctx.at).at(-1), gap = prev ? ctx.line.slice(prev.to, ctx.at) : ""
    if (prev && RANGE_GAP.test(gap)) return { role: "ambiguous", basis: "range" }
    // the line says which side its labels stand on: before every value when the first value has one before it and the last none after it, after every value when
    // the line opens with a value and closes with a label. On any other line a label could belong to the value on either side of it, so it proves neither
    const next = Math.min(ctx.line.length, ...dates.filter((d) => d.from >= end).map((d) => d.from)), first = Math.min(ctx.at, ...dates.map((d) => d.from))
    const last = Math.max(end, ...dates.map((d) => d.to)), closes = on.some((h) => h.from >= last), opens = on.some((h) => h.to <= first), before = !closes && opens, after = closes && !/\p{L}/u.test(ctx.line.slice(0, first)), lo = after ? end : prev?.to ?? 0, hi = after || next === ctx.line.length ? next : ctx.at
    // two values with a label outside each and none between them ("Classes start 1 March 2027, 1 February 2027 applications close"): each has its own
    const pair = closes && opens && dates.length === 1 && !on.some((h) => h.to > first && h.from < last)
    const own = pair ? roles(on.filter((h) => prev ? h.from >= last : h.to <= first)) : before || after || !dates.length ? roles(on.filter((h) => h.from >= (dates.length ? lo : 0) && h.to <= (dates.length ? hi : ctx.line.length))) : ["", ""]
    // "Start dates: 1 March 2027, 5 July 2027": a date with no word of its own shares the role of the one before it when only separators stand between
    if (!own.length && prev && roles(on).length === 1 && LIST_GAP.test(gap)) return printedRole({ ...ctx, at: prev.from, length: prev.to - prev.from }, patterns, others, yearColumn, audiences)
    return own.length === 1 ? { role: own[0], basis: "line" } : { role: "ambiguous", basis: "line" }
  }
  let to = ctx.before.length, labelled = false
  const under = (ctx.after ?? "").split("\n")  // the second line too when the first is words only: a label can run over both
  for (const line of ctx.before.split("\n").reverse()) {
    const r = roles(hits(rs, line)), from = to - line.length
    if (broken.some((h) => h.from < to && h.to > from)) return { role: "ambiguous", basis: "broken_label" }
    to = from - 1
    if (!r.length) {  // a value with words before it, met on the way up, may be what the next label up is for
      const at = line.search(new RegExp(others.source, "i"))
      labelled ||= at > 0 && /\p{L}/u.test(line.slice(0, at))
      continue
    }
    const base = ctx.from - ctx.at - 1 - ctx.before.length, marked = !!ctx.heads?.some((h) => h.from <= base + from && h.to >= base + from + line.length)
    // a line that prints a date or amount of its own names that one, not the next; and a label can stand under its value, so when the line below names
    // another role, the line above decides only if it is a marked-up heading and the line below is plainly not this value's label: the next heading, or a
    // line with a value of its own
    const spent = !byYear && line.search(new RegExp(others.source, "i")) >= 0, below = [...roles(hits(rs, under[0])), ...(/[0-9]/.test(under[0]) ? [] : roles(hits(rs, under[1] ?? ""))), ...roles(brokenLabels(rs, ctx.after ?? ""))].some((x) => x !== r[0]) && !(marked && (ctx.afterMarked || under[0].search(new RegExp(others.source, "i")) >= 0))
    return r.length === 1 && (byYear || !dates.length) && !spent && !below && (marked || !labelled) ? { role: r[0], basis: marked ? "heading" : "label" } : { role: "ambiguous", basis: "heading" }
  }
  return { role: null, basis: null }
}

// Whose value it is. A page that carries the international marker can still print a domestic section, so the marker alone proves nothing about one row
// (S3-Build-Acquisition, 16 Dec 2026 02:12). The value's own line or column decides where it names an audience, else the nearest line above that does; the
// nearest marked-up heading that names one must agree. Two different audiences named on neighbouring lines (a strip of tabs) say nothing.
// The page's lines are read for audience words once, however many values the page prints.
type AudienceLine = { to: number; text: string; only: boolean; closes: number; roles: string[]; broken: string[]; brokenHeading: boolean; marked: boolean; digit: boolean }
function audienceLines(text: string, rules: TypedRules, heads: Span[], sections: Span[]): AudienceLine[] {
  const rs = named(rules.audience_patterns, true)
  // a section that prints a date or an amount of its own has used its labels: they say nothing about what stands after it
  const spent = sections.filter((k) => [A_DATE, AN_AMOUNT].some((re) => text.slice(k.from, k.to).replace(/\n/g, " ").search(new RegExp(re.source, "i")) >= 0))
  const broken = brokenLabels(rs, text).map((h) => ({ ...h, whole: heads.some((k) => k.from <= h.from && k.to >= h.to) })).sort((x, y) => x.from - y.from)  // whole: one marked-up heading
  let at = 0, b = 0
  return text.split("\n").map((l) => {
    const from = at, to = (at += l.length + 1) - 1
    while (b < broken.length && broken[b].to <= from) b++
    const on: typeof broken = []
    for (let k = b; k < broken.length && broken[k].from < to; k++) if (broken[k].to > from) on.push(broken[k])
    const said = hits(rs, l).sort((x, y) => x.from - y.from)
    let end = 0  // only: nothing but the label's own words stands on the line
    const only = said.every((h) => { const gap = l.slice(end, h.from); end = Math.max(end, h.to); return !/[\p{L}\p{N}]/u.test(gap) }) && !/[\p{L}\p{N}]/u.test(l.slice(end))
    return { to, text: l, only, closes: Math.min(Infinity, ...(said.length || on.length ? spent.filter((k) => k.from <= to && k.to > from).map((k) => k.to) : [])), broken: on.map((h) => h.name), brokenHeading: on.some((h) => h.whole), roles: [...new Set(said.map((x) => x.name))], marked: !!l.trim() && heads.some((k) => k.from <= from && k.to >= to), digit: /[0-9]/.test(l) }
  })
}
function lineAt(page: AudienceLine[], at: number): number {
  let lo = 0, hi = page.length - 1
  while (lo < hi) { const mid = (lo + hi) >> 1; if (page[mid].to > at) hi = mid; else lo = mid + 1 }
  return lo
}
type Proved = { role: string | null; basis: string | null; said?: Span }  // said: where the words that name the audience stand, when a heading names it
// Direct proof leaves no word over: on the value's line, its column and the heading that names its audience, every word must be one the university's own lists name
// (who, what for, currency, or "neutral": words that say nothing). "International students" explains itself; "per unit", "Not available to", "rankings" or
// "Application" beside a known word does not, and nobody has to think of it beforehand. What is left over is reported, so a list's owner sees what to add.
const DAY_NAME = /[a-z]+day,?\s+(?=[0-9])/gi, MONTH_NAME = /(?<!\p{L})(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]{0,6}(?!\p{L})/giu
function leftOver(rules: Named[], text: string, places: string[] = []): string[] {
  let t = text
  for (const p of places) if (p.trim()) t = t.split(p).join("\u0001".repeat(p.length))  // the campus the record names is explained by the record
  t = t.replace(DAY_NAME, (m) => " ".repeat(m.length))
  for (const h of hits(rules, t)) t = t.slice(0, h.from) + "\u0001".repeat(h.to - h.from) + t.slice(h.to)
  return [...t.replace(new RegExp(A_DATE.source, "gi"), " ").replace(MONTH_NAME, " ").matchAll(/[\p{L}\u0001]*\p{L}[\p{L}\u0001]*|[?*†‡§]/gu)].map((m) => m[0].replace(/\u0001+/g, "~"))
}
function audienceOf(lines: () => AudienceLine[], ctx: RowContext | null, rules: TypedRules, others: RegExp, pageIsOne: boolean, declared: boolean): Proved {
  const list = rules.audience_patterns
  if (!Array.isArray(list) || !list.length) return { role: "rule_missing", basis: null }
  const page = lines(), rs = named(list, true), roles = (t: string) => [...new Set(hits(rs, t).map((x) => x.name))]
  if (!page.some((l) => l.roles.length || l.broken.length)) return { role: pageIsOne ? "international" : null, basis: declared ? "view" : "page" }  // the page never names an audience: its own view is all there is; declared: the mapping names that view by its address or markup, not by a word
  if (!ctx) return { role: null, basis: null }
  // a column that names no audience leaves the row's own words to say
  const own = printedRole({ ...ctx, before: "", after: "", column: ctx.column != null && roles(ctx.column).length ? ctx.column : undefined }, list, others, true).role, unclear = { role: "ambiguous", basis: null }
  if (own === "ambiguous") return unclear
  const near: string[] = []
  let head: string[] = [], said: Span | undefined, sure = false, first = true  // first: no other line naming an audience stands between the heading and the value
  const own1 = lineAt(page, ctx.from)
  if (page[own1]?.broken.some((x) => x !== own)) return unclear
  for (let i = own1 - 1; i >= 0 && !head.length; i--) {
    const l = page[i], up = page[i - 1]
    if (first && (l.roles.length || l.broken.length) && !l.marked) first = false
    if (l.closes <= ctx.from) { if (own || sure) continue; return { role: null, basis: null } }
    if (l.brokenHeading || (l.broken.length && !sure && !own)) return unclear
    if (!l.roles.length) continue
    // a line that is nothing but the label decides; a sentence that only mentions an audience ("International applicants: see the other tab") does not
    // overrule the label above it, so both must agree
    if (!sure) for (const x of up && !up.digit && up.marked === l.marked ? [...l.roles, ...up.roles] : l.roles) if (!near.includes(x)) near.push(x)
    sure ||= l.only || l.marked
    if (l.marked) { head = l.roles; said = { from: l.to - l.text.length, to: l.to } }
  }
  if (own) return head.length === 1 && head[0] !== own ? unclear : { role: own, basis: "own" }
  const all = [...new Set([...near, ...head])]
  return all.length > 1 ? unclear : { role: all[0] ?? null, basis: head.length && first ? "heading" : sure ? "label" : "mention", said }
}

// Where a start applies, from the mapping's own intake_locations and the words on its line. A skipped location alone is out of scope; with a keep list,
// a line naming none of it is unproved. Without either list the campus is reported as printed, or unstated.
export function campusScope(campus: string, line: string, m: any): { campuses: string[]; campus_scope: string } {
  const text = `${campus} ${line}`.toLowerCase(), esc = (x: string) => x.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
  const on = (l: unknown) => (Array.isArray(l) ? l.map(String) : []).filter((x) => x.trim() && new RegExp(`(?<![\\p{L}\\p{N}])${esc(x.toLowerCase())}(?![\\p{L}\\p{N}])`, "u").test(text))
  const keep = on(m?.intake_locations?.keep), skip = on(m?.intake_locations?.skip)
  if (keep.some((x) => skip.includes(x))) return { campuses: [], campus_scope: "unproved" }  // the mapping both keeps and skips this place
  if (keep.length) return { campuses: keep, campus_scope: "in_scope" }
  if (skip.length) return { campuses: skip, campus_scope: "out_of_scope" }
  if (m?.intake_locations?.keep?.length) return { campuses: campus ? [campus] : [], campus_scope: "unproved" }
  return { campuses: campus ? [campus] : [], campus_scope: campus ? "printed" : "unstated" }
}

// Where a quote is printed: every place the page's prepared text carries those words, each with its own line, the lines above and (in a plain table) the
// header over its cell. The reader keeps a quote, not a position, so every place counts: a role is proved only when all of them agree.
const CONTEXT_CHARS = 400  // fixed: evidence kept with one record
const PLACES = 20  // fixed: a fire guard on one quote's places; a quote printed more often than this proves no role
export function placesOf(quote: string, text: string, rows: ReturnType<typeof tableRows>, heads: Span[] = []): RowContext[] | null {
  const q = quote.trim(), out: RowContext[] = []
  if (!q) return []
  for (const x of text.matchAll(new RegExp(q.split(/\s+/).map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("\\s+"), "g"))) {
    if (out.length === PLACES) return null
    if (/[0-9]/.test(q[0]) && /[0-9]/.test(text[x.index! - 1] ?? "") || /[0-9]$/.test(q) && /[0-9]/.test(text[x.index! + x[0].length] ?? "")) continue  // "1 March 2027" is not printed in "21 March 2027"
    out.push(placeAt(text, x.index!, x[0].length, rows, heads))
  }
  return out
}
function placeAt(text: string, at: number, length: number, rows: ReturnType<typeof tableRows>, marks: Span[] = []): RowContext {
  const from = text.lastIndexOf("\n", at - 1) + 1, nl = text.indexOf("\n", at + length), to = nl < 0 ? text.length : nl
  const lo = Math.max(from, at - CONTEXT_CHARS), hi = Math.min(to, at + length + CONTEXT_CHARS)
  const c: RowContext = { line: text.slice(lo, hi), at: at - lo, length, before: text.slice(Math.max(0, from - CONTEXT_CHARS), Math.max(0, from - 1)), from: at, heads: marks,
    after: text.slice(to + 1, to + 1 + CONTEXT_CHARS).split("\n").filter((l) => l.trim()).slice(0, 2).join("\n"), afterMarked: marks.some((k) => k.from <= to + 1 && k.to > to + 1) }
  const heads = (rows.get(c.line) || []).map((cells) => cells.find((k) => k.from <= c.at && k.to >= c.at + c.length)?.head ?? null)
  if (heads.length && heads[0] !== null && heads.every((h) => h === heads[0])) c.column = heads[0]  // the same row under two different headers proves no column
  return c
}
// where the page's prepared text stands in marked-up headings. The headings are bracketed before the text is prepared, so a heading is known by its place
// and not by its words (the same words can stand in a sentence elsewhere). If the texts differ, every line with a heading's words counts.
const HEADING = /(<(h[1-6]|dt|legend|summary|caption)\b[^>]*>)([\s\S]*?)(<\/\2>)/gi
// The page's <section> and <article> elements are found the same way.
// Links, buttons, tabs and choices are marked too: "International students" on one invites the reader elsewhere, and says nothing about the value beside it.
// So is what the page's own markup hides (a hidden attribute, aria-hidden, an inline style, a closed details or dialog, a comment): nobody is shown it. Hiding done in a stylesheet cannot be seen here.
const VOID = new Set("area base br col embed hr img input link meta param source track wbr".split(" ")), ASKS = new Set("a button label option select".split(" ")), EDGE = new Set("main aside nav header footer".split(" "))  // EDGE: page furniture. A section or article is no limit: a note right after it can still turn its values round
const ASK_ROLE = /\brole\s*=\s*["']?(?:tab|button|switch|radio|link|option|menuitem)\b/i
// An attribute is read as a browser reads it: character references decoded, CSS comments gone. One that still holds a reference or a CSS escape is not understood, so it hides.
const UNSHOWN = /display:none|(?:^|[;"'=\s])visibility:(?:hidden|collapse)|content-visibility:hidden|opacity:0(?![.]?0*[1-9])|font-size:0(?![.]?0*[1-9])|line-through/i
// The elements whose content a browser shows as ordinary text. Anything else (a frame, a canvas, an object or a media player with content for when it cannot play, a raw-text box,
// struck-out text, an element of the page's own making) may show it otherwise or not at all, so nothing inside it is direct proof.
const SHOWN = new Set(("html body main article section nav aside header footer hgroup search div p h1 h2 h3 h4 h5 h6 address blockquote center figure figcaption ul ol li menu dl dt dd table caption colgroup thead tbody tfoot tr th td " +
  "form fieldset legend label button details summary dialog a abbr acronym b bdi bdo big cite code data dfn em font i ins kbd mark pre q ruby rb rt rp samp small span strong sub sup time tt u var picture").split(" "))
const decoded = (t: string) => t.replace(/&#x([0-9a-f]+);?/gi, (_m, h) => String.fromCodePoint(Math.min(parseInt(h, 16), 0xffff))).replace(/&#([0-9]+);?/g, (_m, n) => String.fromCodePoint(Math.min(Number(n), 0xffff)))
function hides(tag: string, attrs: string): boolean {
  const t = decoded(attrs), style = /(?:^|\s)style\s*=\s*("[^"]*"?|'[^']*'?|[^\s>]+)/i.exec(attrs), css = style ? decoded(style[1]).replace(/\/\*[\s\S]*?(?:\*\/|$)/g, "").replace(/\s+/g, "") : ""
  if (/(?:^|\s)(?:hidden|popover)(?=[\s=/]|$)/i.test(attrs) || /(?:^|\s)aria-hidden\s*=\s*["']?\s*true\b/i.test(t) || /(?:^|\s)aria-hidden\s*=\s*["']?[^"'\s]*&/i.test(t)) return true
  if ((tag === "details" || tag === "dialog") && !/(?:^|\s)open(?=[\s=/]|$)/i.test(attrs)) return true  // closed: what it holds is not on show
  return UNSHOWN.test(css) || /[&\\]/.test(css) || (!SHOWN.has(tag) && !VOID.has(tag))
}
function marked(raw: string): string {
  const open: { tag: string; end: string }[] = []
  let out = "", at = 0
  for (const x of raw.matchAll(/<!--[\s\S]*?-->|<(script|style|noscript|svg|template)\b[\s\S]*?<\/\1>|<(\/?)([a-z][a-z0-9-]*)((?:\s+(?:"[^"]*"|'[^']*'|[^"'>])*)?)\/?>/gi)) {
    out += raw.slice(at, x.index!); at = x.index! + x[0].length
    if (!x[3]) { out += x[0].startsWith("<!--") ? `\uE006${x[0]}\uE007` : x[0]; continue }
    const tag = x[3].toLowerCase()
    if (x[2]) {  // a closing tag closes everything still open inside it
      const k = open.map((o) => o.tag).lastIndexOf(tag)
      if (k >= 0) for (const o of open.splice(k).reverse()) out += o.end
      out += (EDGE.has(tag) ? "\uE008" : "") + x[0]
      continue
    }
    const asks = ASKS.has(tag) || ASK_ROLE.test(x[4]), hid = hides(tag, x[4])
    out += x[0] + (EDGE.has(tag) ? "\uE008" : "")
    if (VOID.has(tag) || /\/>$/.test(x[0])) continue
    out += (asks ? "\uE004" : "") + (hid ? "\uE006" : "")
    open.push({ tag, end: (hid ? "\uE007" : "") + (asks ? "\uE005" : "") })
  }
  return out + raw.slice(at) + open.reverse().map((o) => o.end).join("")
}
function layout(raw: string, text: string): { heads: Span[]; sections: Span[]; controls: Span[] | null; hidden: Span[]; edges: number[] } {
  const controls: Span[] = [], hidden: Span[] = [], edges: number[] = [], asked: number[] = [], hid: number[] = []
  const t = prepareText(marked(String(raw || "")).replace(HEADING, (_m, a, g, b, c) => `${a}\uE000${String.fromCharCode(0xE010 + (/^h[1-6]$/i.test(g) ? Number(g[1]) : 7))}${b}\uE001${c}`).replace(/<(?:section|article)\b[^>]*>/gi, (m) => `${m}\uE002`).replace(/<\/(?:section|article)>/gi, (m) => `\uE003${m}`)), out: Span[] = [], sections: Span[] = [], stack: number[] = []
  // the two texts are walked together by their printed characters: the brackets can only shift the spaces around them
  let k = 0, open = -1, last = 0, same = true, level = 7
  for (let i = 0; i < t.length && same; i++) {
    const c = t[i]
    if (c === "\uE000") open = k
    else if (c >= "\uE011" && c <= "\uE017") level = c.charCodeAt(0) - 0xE010
    else if (c === "\uE001") { if (open >= 0 && last > open) { while (/\s/.test(text[open])) open++; out.push({ from: open, to: last, level }) } open = -1 }
    else if (c === "\uE002") stack.push(k)
    else if (c === "\uE003") { let from = stack.pop() ?? last; if (last > from) { while (/\s/.test(text[from])) from++; sections.push({ from, to: last }) } }
    else if (c === "\uE004") asked.push(k)
    else if (c === "\uE005") { const from = asked.pop() ?? last; if (last > from) controls.push({ from, to: last }) }
    else if (c === "\uE006") hid.push(k)
    else if (c === "\uE007") { const from = hid.pop() ?? last; if (last > from) hidden.push({ from, to: last }) }
    else if (c === "\uE008") edges.push(k)
    else if (!/\s/.test(c)) { while (k < text.length && /\s/.test(text[k])) k++; same = text[k] === c; last = ++k }
  }
  if (same && !text.slice(k).trim()) return { heads: out, sections, controls, hidden, edges }
  out.length = 0
  const words = new Set([...String(raw || "").matchAll(HEADING)].map((x) => prepareText(x[3]).replace(/\s+/g, " ").trim()).filter(Boolean))
  let at = 0
  for (const l of text.split("\n")) { if (words.has(l.trim())) out.push({ from: at, to: at + l.length }); at += l.length + 1 }
  return { heads: out, sections: [], controls: null, hidden: [], edges: [] }  // where the controls stand is not known, so nothing on this page is direct proof
}
// every plain table row of the page as the one line prepareText makes of it, with the header printed over each cell. Only a table whose header row and
// row have the same number of cells, none of them merged or nested, proves a column; any other row is left without one.
function tableRows(raw: string): Map<string, { from: number; to: number; head: string }[][]> {
  const out = new Map<string, { from: number; to: number; head: string }[][]>(), flat = (h: string) => prepareText(h).replace(/\s+/g, " ").trim()
  for (const t of String(raw || "").matchAll(/<table\b[^>]*>((?:(?!<table\b)[\s\S])*?)<\/table>/gi)) {
    if (/\b(?:col|row)span\s*=\s*["']?\s*(?!1\b)\d/i.test(t[1])) continue
    const trs = [...t[1].matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)].map((x) => ({ html: x[0], cells: [...x[1].matchAll(/<(t[dh])\b[^>]*>([\s\S]*?)<\/\1>/gi)].map((k) => ({ th: k[1].toLowerCase() === "th", text: flat(k[2]) })) }))
    const head = trs[0]?.cells
    if (!head?.length || !head.every((k) => k.th)) continue
    for (const row of trs.slice(1)) {
      if (row.cells.length !== head.length) continue
      let line = ""
      const cells = row.cells.map((k, i) => { if (k.text && line) line += " "; const from = line.length; line += k.text; return { from, to: line.length, head: head[i].text } })
      if (!line || line !== flat(row.html)) continue
      const same = out.get(line)
      if (same) same.push(cells); else out.set(line, [cells])
    }
  }
  return out
}

// the currencies a quote names. A sign that begins inside a word is another currency's ("CA$29,000" is not "A$"), also where the quote itself begins there
const currencies = (rules: Named[], leads: string[], quote: string) => [...new Set(leads.flatMap((lead) => hits(rules, lead + quote).filter((h) => h.to > lead.length && !/\p{L}/u.test((lead + quote).slice(Math.max(0, h.from - 1), h.from))))
  .map((h) => h.name.toUpperCase()))]
export function typedCandidates(reading: any, m: any, ctx: TypedContext, rules: TypedRules = {}, page: { text: string; raw: string } = { text: "", raw: "" }): TypedCandidate[] {
  let read: AudienceLine[] | null = null
  const trs = tableRows(page.raw), { heads, sections, controls, hidden, edges } = layout(page.raw, page.text), lines = () => read ??= audienceLines(page.text, rules, heads, sections), places = (quote: string) => placesOf(quote, page.text, trs, heads)
  const target = Number(ctx.target_year), missing = REQUIRED.filter((k) => ctx[k] == null || ctx[k] === "")
  const base = (field: "fees" | "intakes", ordinal: number, quote: string | null, rc: RowContext | null): TypedCandidate => ({
    v: TYPED_CANDIDATE_V, field, ordinal, disposition: "hold", holds: [], missing: [...missing],
    identity: { provider_id: ctx.provider_id ?? null, course_id: ctx.course_id ?? null, printed_codes: Array.isArray(reading?.cricos_codes) ? reading.cricos_codes : [] },
    audience: reading?.international_view === true ? "international" : "unproved", target_year: target, observed_year: { value: null, basis: null, quote: null }, value: {},
    evidence: { evidence_id: ctx.evidence_id ?? null, source_sha256: ctx.source_sha256 ?? null, role: ctx.evidence_role ?? null, url: ctx.url ?? null, quote, line: rc?.line ?? null, before: rc?.before ?? null, column: rc?.column ?? null },
    mapping: { id: ctx.mapping_id ?? null, version: ctx.mapping_version ?? null, digest: ctx.mapping_digest ?? null },
    reader: { build: ctx.reader_build ?? null, text_prep: reading?.text_prep ?? null }, proof: { audience: null, role: null, direct: false, words: [] } })
  // html_scope: the reader read the fee only from the block the mapping selects by its markup. Intakes are read from the whole page, so the block
  // proves nothing about a date, and neither does the page's international view, which then rests on that block alone (S3-Build-Acquisition, 03:12)
  const scoped = !!m?.page_view?.html_scope
  // a view found by a word on the page ("International" in a course title is enough) is never direct proof; the data address the mapping declares is
  const served = m?.page_view?.type === "data_path" && dataPathMatches(ctx.url, m)
  // the editions the page's own address names, as a path segment ("/2026/") or a whole query value ("year=2026"): one that is not the target year holds
  const plain = (t: string) => { try { return decodeURIComponent(t) } catch { return t } }, address = String(ctx.url ?? "").split("#")[0], ask = address.indexOf("?")
  const route = plain(ask < 0 ? address : address.slice(0, ask)), query = ask < 0 ? "" : address.slice(ask + 1).split("&").map(plain).join("&"), editions = [...route.matchAll(/\/(20[0-9]{2})(?=\/|$)/g), ...query.matchAll(/=(20[0-9]{2})(?=&|$)/g)].map((x) => Number(x[1]))
  // every word that would have to be explained before this value is direct proof
  const known = () => [rules.audience_patterns, rules.fee_role_patterns, rules.date_role_patterns, rules.period_patterns].flatMap((l) => named(l, true)).concat(named(rules.currency_patterns, false))
  const first = () => named(rules.first_year_patterns, true).filter((n) => n.name === "first_year")
  const unexplained = (k: RowContext | null, a: Proved, dated: boolean, amount: string | null): string[] => {
    if (!k || !controls) return ["(layout)"]
    const list = known(), who = named(rules.audience_patterns, true), start = k.from - k.at, out = [...leftOver(list, k.line, k.campuses), ...(k.column != null ? leftOver(list, k.column) : [])]
    const end = start + k.line.length, inside = (l: Span[], from: number, to: number) => l.some((x) => x.from < to && x.to > from)
    const asks = (from: number, text: string) => hits(who, text).some((h) => inside(controls, from + h.from, from + h.to))
    if (asks(start, k.line)) out.push("(control)")
    if (a.said) {
      out.push(...leftOver(list, page.text.slice(a.said.from, a.said.to)))
      if (asks(a.said.from, page.text.slice(a.said.from, a.said.to))) out.push("(control)")
    }
    // the value's block: from the heading that names its audience (else the nearest heading or page part before it) to the next heading of the same or a higher level, or the
    // next page part. Any line of it can turn the value round, before it ("These figures apply to local residents only.") or after it ("These values were superseded."), also
    // under a lower heading ("Exceptions"), so each must be explained; and nothing of it may be hidden (a table's hidden header names its columns to nobody)
    const before = heads.filter((x) => x.from <= start), own = a.said ? before.find((x) => x.from <= a.said!.from && x.to >= a.said!.to) : before.at(-1), level = own?.level ?? 7
    // the headings it stands under: the nearest one when the line itself names the audience, then each higher one up to the page's title. They speak for everything below
    // them ("Example only", "Previous students", "2026 fees"), so each must be explained too, and none may be hidden
    const over: Span[] = []
    for (let i = before.length - 1, l = a.said ? level : 8; i >= 0 && l > 1; i--) if ((before[i].level ?? 7) < l && before[i] !== (a.said ? own : null) && before[i].to <= start) { l = before[i].level ?? 7; if (l > 1) over.push(before[i]) }
    for (const h of over) { out.push(...leftOver(list, page.text.slice(h.from, h.to))); if (inside(hidden, h.from, h.to)) out.push("(hidden)") }
    const top = a.said ? a.said.to : Math.max(0, ...before.map((x) => x.to <= start ? x.to : start), ...edges.filter((x) => x <= start)), foot = Math.min(page.text.length, ...heads.filter((x) => x.from >= end && (x.level ?? 7) <= level).map((x) => x.from), ...edges.filter((x) => x >= end))
    out.push(...leftOver(list, page.text.slice(top, Math.max(top, start)), k.campuses), ...leftOver(list, page.text.slice(end, Math.max(end, foot)), k.campuses))
    if (inside(hidden, a.said ? a.said.from : top, Math.max(end, foot))) out.push("(hidden)")
    // a value whose own line and column do not print the year cannot stand beside another year: which of them it belongs to is not shown
    // and a date cannot share its line or column with another year, unless that year belongs to another whole date ("Classes start 1 March 2027 / 2026"); a fee's year is proved by the reader
    const bare = `${k.line}\n${k.column ?? ""}`.replace(new RegExp(`(?:${A_DATE.source})(?:,?\\s*20[0-9]{2})?`, "gi"), " ")
    if (dated && printedYears(bare).some((y) => y !== target)) out.push("(year)")
    // a note anywhere else on the page can turn values round ("Correction to the above fees and dates"): the words that do are configuration, and without the list nothing is direct
    const notes = named(rules.note_patterns, true), from = a.said ? a.said.from : top, all = page.text.slice(from, Math.max(end, foot)), heard = [all, ...over.map((h) => page.text.slice(h.from, h.to))].join("\n")
    // first-year wording anywhere over or beside a fee that is not read as first-year leaves open what the amount covers
    if (amount && amount !== "first_year" && hits(first(), heard).length) out.push("(basis)")
    if (heard.search(UNSEEN) >= 0) out.push("(hidden)")  // a character that prints nothing
    if (!notes.length) out.push("(note_rule)")
    else if ([page.text.slice(0, from), page.text.slice(Math.max(end, foot))].some((t) => hits(notes, t.replace(UNSEEN, "")).length)) out.push("(note)")
    if (!printedYears(`${k.line}\n${k.column ?? ""}`).includes(target) && printedYears(heard).some((y) => y !== target)) out.push("(year)")
    return out
  }
  const audience = (c: TypedCandidate, at: (RowContext | null)[], others: RegExp) => {
    const all = (at.length ? at : [null]).map((k) => audienceOf(lines, k, rules, others, c.audience === "international" && !(scoped && c.field === "intakes"), (scoped && c.field === "fees") || served)), seen = [...new Set(all.map((k) => k.role))], role = seen.length === 1 ? seen[0] : "ambiguous"
    c.proof.audience = [...new Set(all.map((k) => String(k.basis)))].join("+")
    c.proof.words = all.flatMap((k, i) => unexplained(at[i] ?? null, k, c.field === "intakes", c.field === "fees" ? String(reading?.fee?.period ?? reading?.fee_period ?? "unknown").toLowerCase() : null)).filter((w, i, l) => l.indexOf(w) === i).slice(0, 12)  // fixed: a short list is enough to see what is missing
    if (c.audience !== "international" || role === "international" || (role === null && scoped && c.field === "fees")) return  // a page with no international view is held below, whatever its rows say
    c.audience = "unproved"
    if (role !== null) c.holds.push(`audience_${role}`)
  }
  const done = (c: TypedCandidate): TypedCandidate => {
    if (c.audience !== "international" && !c.holds.some((h) => h.startsWith("audience_"))) c.holds.unshift("audience_unproved")
    if (editions.some((y) => y !== target)) c.holds.unshift("page_edition_not_target")
    if (c.missing.length) c.holds.unshift("lineage_missing")  // a record that cannot name its evidence, mapping or build is never a candidate; missing says which
    // direct: a candidate whose audience is named on its own line or column, by the nearest heading with nothing between, or by no one on the page but a view
    // the mapping declares (its address or markup), and whose meaning is named on its own line or column (or comes from the official calendar), with no word left over. Any other candidate rests on a line near it: that is
    // enough to report, never enough to admit (Engine-TypedCandidateAdmission)
    c.proof.role = String(c.value.fee_role_basis ?? c.value.date_role_basis ?? "") || null
    const direct = !c.holds.length && !c.proof.words.length && ["own", "heading", "view"].includes(String(c.proof.audience)) && ["line", "column", "official_calendar"].includes(String(c.proof.role))
    return { ...c, proof: { ...c.proof, direct }, disposition: c.holds.length ? "hold" : "candidate" }
  }
  const guarded = (field: "fees" | "intakes", ordinal: number, fn: () => TypedCandidate): TypedCandidate => {
    try { return fn() } catch (e) { return { ...base(field, ordinal, null, null), holds: [e instanceof RuleNotPortable ? "rule_not_portable" : "record_malformed"] } }
  }
  // the year a value was read with, and whether its own quote prints it; a quote printing only another year never supports the year on the record
  const year = (c: TypedCandidate, value: unknown, quote: string, basis: unknown, basisQuote: unknown, ownYear = false) => {
    const y = Number(value), ys = printedYears(quote)
    if (!Number.isInteger(y)) { c.holds.push("year_unproved"); return }
    c.observed_year = { value: y, basis: ys.includes(y) ? "quote" : basis ? String(basis) : null, quote: ys.includes(y) ? quote : basisQuote == null ? null : String(basisQuote) }
    if (ys.length && !ys.includes(y)) c.holds.push("year_conflict")
    else if (ys.length > 1 && !ownYear) c.holds.push("year_ambiguous")  // the quote prints several years: which one this value belongs to is not proved
    else if (!c.observed_year.basis) c.holds.push("year_unproved")
    if (y !== target) c.holds.push("observed_year_not_target")
  }
  const out: TypedCandidate[] = []
  const fee = reading?.fee
  // the reader refuses a fee whose pattern reads another year, or more than one, and returns no amount: the refusal is kept as a held record, never as a missing one
  const refused = ({ pattern_year_not_target: "observed_year_not_target", pattern_year_ambiguous: "year_ambiguous", year_not_associated: "year_ambiguous" } as Record<string, string>)[String(reading?.fee_status)]
  if (!fee && refused) out.push(guarded("fees", 1, () => { const c = base("fees", 1, null, null); c.holds.push(refused); c.value = { amount: null, currency: null, basis: null, basis_quote: null }; return done(c) }))
  if (fee) out.push(guarded("fees", 1, () => {
    const quote = String(fee.quote ?? ""), at = places(quote), c = base("fees", 1, quote, at?.[0] ?? null)
    // the reader's own rule (s1959 F) says which year the page prints this amount under, at every place the quote stands; a quote that is not found on the
    // page is judged by the years it prints itself
    const figures = (at ?? []).flatMap((k) => [...page.text.slice(k.from, k.from + k.length).matchAll(/[0-9]{1,3}(?:[, ][0-9]{3})+(?![0-9])(?:[.][0-9]+)?|[0-9]+(?:[.][0-9]+)?/g)]
      .filter((x) => Number(x[0].replace(/[, ]/g, "")) === Number(fee.amount)).map((x) => ({ k, at: k.from + x.index!, length: x[0].length })))
    const own = figures.map((f) => amountYear(page.text, f.k.from, f.k.from + f.k.length, f.at, f.at + f.length))
    // what the amount is for, read where the amount itself stands (a quote can begin lines above it); every place must agree
    const stands = figures.length ? figures.map((f) => placeAt(page.text, f.at, f.length, trs, heads)) : [null], seen = stands.map((k) => feeRole(k, rules))
    const role = seen.every((k) => k.role === seen[0].role) ? seen[0] : { role: "ambiguous", basis: "several_places" }
    year(c, fee.year, quote, fee.year_basis, fee.year_quote, own.length > 0 && own.every((y) => y !== null))
    if (own.some((y) => y === "unclear") && !c.holds.includes("year_ambiguous")) c.holds.push("year_ambiguous")
    if (own.some((y) => typeof y === "number" && y !== Number(fee.year)) && !c.holds.includes("year_conflict")) c.holds.push("year_conflict")
    const amount = String(fee.amount ?? ""), basis = fee.period ?? reading.fee_period ?? null
    if (!/^[0-9]{1,9}([.][0-9]{1,2})?$/.test(amount)) c.holds.push("amount_malformed")
    const cur = Array.isArray(rules.currency_patterns) && rules.currency_patterns.length ? currencies(named(rules.currency_patterns, false), at?.length ? at.map((k) => page.text.slice(Math.max(0, k.from - 1), k.from)) : [""], quote) : null
    // a code in capitals printed against the amount itself that the currency list does not name is another currency, whatever the rest of the quote mentions (S3-Release-QA M5)
    const foreign = figures.some((f) => {
      const w = /(?<![\p{L}])([A-Z]{2,4})\s*\$?\s*$/u.exec(page.text.slice(Math.max(0, f.at - 8), f.at)), z = /^\s*([A-Z]{3})(?![\p{L}])/u.exec(page.text.slice(f.at + f.length, f.at + f.length + 6))
      return [w?.[1], z?.[1]].some((x) => x && !hits(known(), x).some((h) => h.from === 0 && h.to === x.length))
    })
    if (!basis) c.holds.push("basis_unproved")
    if (!cur) { if (c.observed_year.value === target) c.holds.push("currency_rule_missing") } else if (cur.length !== 1 || foreign) c.holds.push(cur.length ? "currency_conflict" : "currency_unproved")
    audience(c, stands, AN_AMOUNT)
    // the basis is proved where the amount stands: exactly one basis named on its line or column, and it is the one the reading gives (year and
    // annual are one family, as security.fee_basis_family_v1 has it). The words come from fees.basis_patterns (sent as annual=...) and fees.period_patterns
    const per = stands.map((k) => k ? [...new Set(hits([...named(rules.period_patterns, true), ...first()], `${k.line}\n${k.column ?? ""}`).map((h) => h.name))] : [])
    if (!per.every((x) => x.length === 1 && x[0] === String(basis ?? "").toLowerCase().replace(/^year$/, "annual"))) c.proof.words.push("(basis)")
    // a first-year fee is never an annual one (Programme Control D-CQU-2), and a university's own lists may count its wording as annual or name only part of it:
    // the platform's own first-year wording is read beside them, so no university list can narrow it. Without that wording no fee is direct
    if (!first().length) c.proof.words.push("(first_year_rule)")
    if (role.basis === "rule_missing") c.holds.push("fee_role_rule_missing")
    else if (role.role !== "tuition") c.holds.push(`fee_role_${role.role ?? "unproved"}`)
    c.value = { amount, currency: cur?.length === 1 && !foreign ? cur[0] : null, basis, basis_quote: fee.period_quote ?? null, fee_role: role.role, fee_role_basis: role.basis }
    return done(c)
  }))
  const rows: any[] = Array.isArray(reading?.intakes) ? reading.intakes : []
  rows.forEach((x, i) => out.push(guarded("intakes", i + 1, () => {
    const quote = String(x.quote ?? ""), at = places(quote), rc = at?.[0] ?? null, c = base("intakes", i + 1, quote, rc)
    const iso = /^([0-9]{4})-([0-9]{2})-([0-9]{2})$/.exec(String(x.date ?? "")), date = iso ? calendarDate(+iso[1], +iso[2], +iso[3]) : null
    const printed = x.kind === "dated"
    const seen = printed ? (at?.length ? at : [null]).map((k) => dateRole(k, rules)) : []
    const role = !printed ? { role: date ? "commencement" : null, basis: date ? "official_calendar" : null }
      : seen.every((k) => k.role === seen[0].role) ? seen[0] : { role: "ambiguous", basis: "several_places" }
    const scopes = (at?.length ? at : [null]).map((k) => campusScope(String(x.campus ?? ""), k?.line ?? quote, m))
    const campus = scopes.every((k) => k.campus_scope === scopes[0].campus_scope) ? scopes[0] : { campuses: [], campus_scope: "unproved" }
    c.value = { date, period: x.period ?? null, kind: x.kind ?? null, date_role: role.role, date_role_basis: role.basis, ...campus }
    year(c, x.year, quote, x.year_basis, x.year_quote, printed)
    if (!date) c.holds.push(x.date || printed ? "not_a_calendar_date" : "date_not_resolved")  // a printed day and month that make no date; or a period with no calendar date
    else if (x.kind === "month" && !statesMonth(quote, date)) c.holds.push("calendar_month_mismatch")  // Rule B: the calendar start falls in the month the page states
    else if (role.basis === "rule_missing") c.holds.push("date_role_rule_missing")
    else if (role.role !== "commencement") c.holds.push(`date_role_${role.role ?? "unproved"}`)
    audience(c, (at ?? []).map((k) => ({ ...k, campuses: [...campus.campuses.flatMap((n) => [n, n.toLowerCase(), n.toUpperCase()])] })), A_DATE)
    if (campus.campus_scope === "out_of_scope" || campus.campus_scope === "unproved") c.holds.push(`campus_${campus.campus_scope}`)
    return done(c)
  })))
  return out
}
