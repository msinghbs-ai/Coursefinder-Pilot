// CF-247 s1592 (S1-Build, 4 Dec 2026; D26, overnight brief WP2): page-meta-v1. A read-only reader of ONE stored page (the container's route
// page_meta_v1): the page's title, its h1 headings, the programme or course codes it prints and its same-host links, each with its offset in the
// page markup. No fetch, no writes, no AI. Course creation is not done here: the Layer 1 writer creates courses only after the Platform Admin
// approves the site as a source.
// Mapping keys (all optional, data only): patterns.codes = [{ kind, re }] (re with one capturing group, or the whole match); the defaults read
// CRICOS course codes (6 digits and a letter). A page with no code says so: codes_status "no_code".
// s1611 (Platform Admin 4 Dec 18:40 (3), ENG-011 (4)): the page's named meta tags (<meta name|property=... content=...>), each with its offset,
// so a lane can read, for example, UNSW's meta-degree-faculty from stored degree pages in one job. meta.names (optional, data) keeps only those names.
// s1617 (COORD-20261204-103, C37 (c)): body.on (optional, data; off unless a mapping turns it on) adds body: the main-content heading (the first h1, else
// the first h2, that is not the site's own name, which is the page title's last part, nor a heading the mapping lists in body.skip_headings) and the
// first degree line (in that heading, else in the visible text after it): "Bachelor|Master|Doctor of …", "Honours …", or a degree abbreviation in
// brackets or before Program, degree or Honours ("(BSc)", "(BMOS Program)"). body.degree_patterns (data) replaces the defaults. Deterministic, no model.

export const PAGE_META_V1 = "page-meta-v1"
export type CodePattern = { kind: string; re: string }
export type PageMeta = {
  reader: string
  title: { text: string; offset: number } | null
  h1: { text: string; offset: number }[]
  codes: { code: string; kind: string; offset: number; quote: string }[]
  codes_status: "read" | "no_code" | "bad_pattern"
  links: { href: string; text: string; offset: number }[]
  links_total: number
  host: string | null
  headings: { text: string; level: number }[]  // s1603: h1-h3 in page order, the same list description-v1 returns
  meta: { name: string; content: string; offset: number }[]  // s1611: named meta tags, in page order
  body?: PageBody  // s1617: only when the mapping sets body.on
}
export type PageBody = {
  status: "read" | "no_heading" | "no_degree" | "bad_pattern"
  main_heading: { text: string; level: number; offset: number } | null
  degree: { text: string; line: string; offset: number; source: "heading" | "body" } | null
}
export type BodyOptions = { on?: boolean; skip_headings?: string[]; degree_patterns?: string[] }

const ENT: Record<string, string> = { nbsp: " ", amp: "&", quot: '"', "#39": "'", apos: "'", lt: "<", gt: ">", ndash: "–", mdash: "—", rsquo: "’", lsquo: "‘" }
const dec = (s: string) => s.replace(/&(#?[a-z0-9]+);/gi, (m, e: string) => ENT[e.toLowerCase()] ?? (/^#\d+$/.test(e) ? String.fromCodePoint(Number(e.slice(1))) : /^#x[0-9a-f]+$/i.test(e) ? String.fromCodePoint(parseInt(e.slice(2), 16)) : m))
const flat = (s: string) => dec(s.replace(/<[^>]+>/g, " ")).replace(/[\s ]+/g, " ").trim()
// s1821 (COORD-20261208-435 item 1): a seven-digit CRICOS code is read only next to a CRICOS label (a bare seven-digit number is often a phone or
// an ID); six digits and a letter are read anywhere, as before.
export const DEFAULT_CODES: CodePattern[] = [{ kind: "cricos", re: "(?<![0-9A-Za-z.,])([0-9]{6}[A-Z])(?![0-9A-Za-z])" },
                                             { kind: "cricos", re: "[Cc][Rr][Ii][Cc][Oo][Ss](?! ?[Pp][Rr][Oo][Vv][Ii][Dd][Ee][Rr])[^0-9]{0,40}(?<![0-9A-Za-z.,])([0-9]{7})(?![0-9A-Za-z])" }]
// s1603: one heading list for page-meta-v1 and description-v1 (Queen's programme names sit in h2 and h3)
export function headingList(raw: string): { text: string; level: number }[] {
  const page = String(raw || "").replace(/<(script|style|noscript|template|svg)\b[\s\S]*?<\/\1>/gi, " ")
  return [...page.matchAll(/<h([1-3])\b[^>]*>([\s\S]*?)<\/h\1>/gi)].map((x) => ({ text: flat(x[2]).replace(/\u0000/g, ""), level: Number(x[1]) })).filter((x) => x.text)
}
const MAX_LINKS = 500  // fixed: links returned per page (the total is reported)
const MAX_META = 200   // fixed: named meta tags returned per page (a page's head holds far fewer)
// s1611: every <meta> with a name (or property) and a content attribute; names compared in lower case; the content as printed (entities decoded)
export function metaTags(raw: string, names?: string[]): { name: string; content: string; offset: number }[] {
  const want = Array.isArray(names) && names.length ? new Set(names.map((x) => String(x).toLowerCase())) : null
  const out: { name: string; content: string; offset: number }[] = []
  for (const m of String(raw || "").matchAll(/<meta\b([^>]*)>/gi)) {
    const attr = (k: string) => { const a = new RegExp(`\\b${k}\\s*=\\s*("([^"]*)"|'([^']*)'|([^\\s"'>]+))`, "i").exec(m[1]); return a ? (a[2] ?? a[3] ?? a[4] ?? "") : null }
    const name = (attr("name") ?? attr("property") ?? attr("itemprop") ?? "").trim().toLowerCase()
    const content = attr("content")
    if (!name || content === null || (want && !want.has(name))) continue
    out.push({ name, content: dec(content).replace(/\s+/g, " ").trim(), offset: m.index! })
    if (out.length >= MAX_META) break
  }
  return out
}

// s1617: degree words (any case) and degree abbreviations (as printed: in brackets, or before Program, degree or Honours)
export const DEFAULT_DEGREE_PATTERNS: string[] = [  // in order of preference: a named degree, an abbreviation, a doctorate, then Honours
  "\\b(?:Bachelor|Master|Doctor) of(?:\\s+(?:[A-Z][a-z][A-Za-z&’'\\-]*|and|of|in|&)){1,6}",
  "\\b(?:BACHELOR|MASTER|DOCTOR) OF(?:\\s+(?:[A-Z][A-Z&’'\\-]*|AND|OF|IN|&)){1,6}",
  "\\((?:B|M)[A-Z][A-Za-z]{0,6}(?:\\s+(?:Program|Honours|Hons\\.?))?\\)",
  "\\b(?:B|M)[A-Z][A-Za-z]{0,6}\\s+(?:Program|program|degree|Honours)\\b",
  "\\bPhD\\b",
  "\\bHonours(?:\\s+(?:[A-Z][a-z][A-Za-z&’'\\-]*|in|of|and|&)){0,5}",
  "\\bHONOURS(?:\\s+(?:[A-Z][A-Z&’'\\-]*|IN|OF|AND|&)){0,5}",
]
const TRAIL = /(?:\s+(?:and|of|in|&|AND|OF|IN))+$/  // a phrase never ends on a joining word
const BLOCK = /<\/?(?:p|li|ul|ol|div|section|article|main|header|footer|nav|aside|h[1-6]|br|tr|td|th|dt|dd|table|blockquote)\b[^>]*>/gi
const MAX_LINE = 240  // fixed: characters of a degree line returned
function toRegex(p: string): RegExp {
  const ci = p.startsWith("(?i)")
  return new RegExp(ci ? p.slice(4) : p, ci ? "gi" : "g")
}
// the page title's last part ("Business Analytics – Undergraduate Admissions" → "undergraduate admissions"), the site's own name
function siteName(title: string | null): string | null {
  const parts = String(title || "").split(/\s+[–—|:-]\s+/).map((x) => x.trim()).filter(Boolean)
  return parts.length > 1 ? parts[parts.length - 1].toLowerCase() : null
}
export function readBody(raw: string, title: string | null, o: BodyOptions = {}): PageBody {
  const page = String(raw || "")
  let pats: RegExp[], skip: RegExp[]
  try {
    pats = (Array.isArray(o.degree_patterns) && o.degree_patterns.length ? o.degree_patterns : DEFAULT_DEGREE_PATTERNS).map(toRegex)
    skip = (Array.isArray(o.skip_headings) ? o.skip_headings : []).map(toRegex)
  } catch { return { status: "bad_pattern", main_heading: null, degree: null } }
  const site = siteName(title)
  const clean = page.replace(/<(script|style|noscript|template|svg)\b[\s\S]*?<\/\1>/gi, (x) => " ".repeat(x.length))
  const heads = [...clean.matchAll(/<h([12])\b[^>]*>([\s\S]*?)<\/h\1>/gi)]
    .map((x) => ({ text: flat(x[2]).replace(/\u0000/g, ""), level: Number(x[1]), offset: x.index!, end: x.index! + x[0].length }))
    .filter((h) => h.text && h.text.toLowerCase() !== site && !skip.some((r) => { r.lastIndex = 0; return r.test(h.text) }))
  const main = heads.find((h) => h.level === 1) || heads.find((h) => h.level === 2) || null
  if (!main) return { status: "no_heading", main_heading: null, degree: null }
  // the most preferred pattern that matches the text (the patterns are in order of preference)
  const best = (text: string) => {
    for (const r of pats) { r.lastIndex = 0; const m = r.exec(text); if (m) return { i: m.index, t: m[0] } }
    return null
  }
  const mh = { text: main.text, level: main.level, offset: main.offset }
  const inHead = best(main.text)
  if (inHead) return { status: "read", main_heading: mh, degree: { text: inHead.t.trim().replace(TRAIL, ""), line: main.text.slice(0, MAX_LINE), offset: main.offset, source: "heading" } }
  // the visible text after the heading, tags blanked to the same length so offsets point into the stored page; lines end at block tags
  const after = clean.slice(main.end).replace(BLOCK, (x) => "\n" + " ".repeat(x.length - 1)).replace(/<[^>]*>/g, (x) => " ".repeat(x.length))
  // the first line after the heading that holds a degree, then the most preferred match on that line
  let ls = 0, hit: { i: number; t: string } | null = null, le = -1
  for (let at = 0; at <= after.length; at = le + 1) {
    le = after.indexOf("\n", at); const seg = after.slice(at, le < 0 ? undefined : le)
    const m = seg.trim() ? best(seg) : null
    if (m) { ls = at; hit = { i: at + m.i, t: m.t }; break }
    if (le < 0) break
  }
  if (!hit) return { status: "no_degree", main_heading: mh, degree: null }
  const line = dec(after.slice(ls, le < 0 ? undefined : le)).replace(/[\s ]+/g, " ").trim().slice(0, MAX_LINE)
  return { status: "read", main_heading: mh, degree: { text: dec(hit.t).replace(/[\s ]+/g, " ").trim().replace(TRAIL, ""), line, offset: main.end + hit.i, source: "body" } }
}

export function hostOf(u: string | null | undefined): string | null {
  try { return new URL(String(u || "")).hostname.toLowerCase().replace(/^www\./, "") } catch { return null }
}

// CF-247 s1987 (Engine-PageTextUniversityLinks): a link is kept when it is on the page's own host, or on one of the job's link hosts (or a subdomain of
// one). The hosts come only from the job's settings (reader rule all.page_links); with none, the links are exactly the same-host links.
export function keepsLink(host: string | null, abs: string, linkHosts?: string[]): boolean {
  const h = hostOf(abs)
  return !!host && !!h && (h === host || (Array.isArray(linkHosts) && linkHosts.some((x) => { const w = String(x || "").toLowerCase().replace(/^www\./, ""); return !!w && (h === w || h.endsWith("." + w)) })))
}

export function readPageMeta(raw: string, pageUrl: string | null | undefined, m: { patterns?: { codes?: CodePattern[] }; meta?: { names?: string[] }; body?: BodyOptions; link_hosts?: string[] } = {}): PageMeta {
  const page = String(raw || "")
  const host = hostOf(pageUrl)
  const t = /<title\b[^>]*>([\s\S]*?)<\/title>/i.exec(page)
  const h1 = [...page.matchAll(/<h1\b[^>]*>([\s\S]*?)<\/h1>/gi)].map((x) => ({ text: flat(x[1]), offset: x.index! })).filter((x) => x.text)
  // codes are read from the page's visible text only: scripts, styles, inline SVG drawings and every tag (with its attributes) are blanked,
  // so offsets still point into the stored page (s1597: SVG path numbers such as "0.305288Z" were read as codes)
  const visible = page.replace(/<(script|style|noscript|template|svg)\b[\s\S]*?<\/\1>/gi, (s) => " ".repeat(s.length))
                      .replace(/<[^>]*>/g, (s) => " ".repeat(s.length))
  const pats = (m.patterns?.codes?.length ? m.patterns.codes : DEFAULT_CODES)
  const codes: PageMeta["codes"] = [], seen = new Set<string>()
  for (const p of pats) {
    let re: RegExp
    try { re = new RegExp(p.re, "g") } catch { return { reader: PAGE_META_V1, title: null, h1: [], codes: [], codes_status: "bad_pattern", links: [], links_total: 0, host, headings: headingList(page), meta: metaTags(page, m.meta?.names) } }
    for (const x of visible.matchAll(re)) {
      const code = (x[1] ?? x[0]).trim()
      if (!code || seen.has(`${p.kind}|${code}`)) continue
      seen.add(`${p.kind}|${code}`)
      const at = x.index! + (x[1] ? x[0].indexOf(x[1]) : 0)
      codes.push({ code, kind: p.kind, offset: at, quote: flat(visible.slice(Math.max(0, at - 80), at + code.length + 40)).slice(0, 160) })
    }
  }
  const links: PageMeta["links"] = []
  let total = 0
  const seenHref = new Set<string>()
  for (const a of page.matchAll(/<a\b([^>]*)>([\s\S]*?)<\/a>/gi)) {
    const href0 = /\bhref\s*=\s*("([^"]*)"|'([^']*)')/i.exec(a[1])
    if (!href0) continue
    let abs: string
    try { abs = new URL(dec(href0[2] ?? href0[3] ?? ""), pageUrl || undefined).toString().replace(/#.*$/, "") } catch { continue }
    if (!/^https?:/i.test(abs) || !keepsLink(host, abs, m.link_hosts) || seenHref.has(abs)) continue
    seenHref.add(abs); total++
    if (links.length < MAX_LINKS) links.push({ href: abs, text: flat(a[2]).slice(0, 160), offset: a.index! })
  }
  const title = t ? { text: flat(t[1]), offset: t.index! } : null
  return { reader: PAGE_META_V1, title, h1, codes, codes_status: codes.length ? "read" : "no_code", links, links_total: total, host, headings: headingList(page), meta: metaTags(page, m.meta?.names),
           ...(m.body?.on ? { body: readBody(page, title?.text ?? null, m.body) } : {}) }  // s1617
}
