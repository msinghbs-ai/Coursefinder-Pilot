// CF-247 s1592 (S1-Build, 4 Dec 2026; D26, overnight brief WP2): page-meta-v1. A read-only reader of ONE stored page (the container's route
// page_meta_v1): the page's title, its h1 headings, the programme or course codes it prints and its same-host links, each with its offset in the
// page markup. No fetch, no writes, no AI. Course creation is not done here: the Layer 1 writer creates courses only after the Platform Admin
// approves the site as a source.
// Mapping keys (all optional, data only): patterns.codes = [{ kind, re }] (re with one capturing group, or the whole match); the defaults read
// CRICOS course codes (6 digits and a letter). A page with no code says so: codes_status "no_code".
// s1611 (Platform Admin 4 Dec 18:40 (3), ENG-011 (4)): the page's named meta tags (<meta name|property=... content=...>), each with its offset,
// so a lane can read, for example, UNSW's meta-degree-faculty from stored degree pages in one job. meta.names (optional, data) keeps only those names.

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
}

const ENT: Record<string, string> = { nbsp: " ", amp: "&", quot: '"', "#39": "'", apos: "'", lt: "<", gt: ">", ndash: "–", mdash: "—", rsquo: "’", lsquo: "‘" }
const dec = (s: string) => s.replace(/&(#?[a-z0-9]+);/gi, (m, e: string) => ENT[e.toLowerCase()] ?? (/^#\d+$/.test(e) ? String.fromCodePoint(Number(e.slice(1))) : /^#x[0-9a-f]+$/i.test(e) ? String.fromCodePoint(parseInt(e.slice(2), 16)) : m))
const flat = (s: string) => dec(s.replace(/<[^>]+>/g, " ")).replace(/[\s ]+/g, " ").trim()
export const DEFAULT_CODES: CodePattern[] = [{ kind: "cricos", re: "(?<![0-9A-Za-z.,])([0-9]{6}[A-Z])(?![0-9A-Za-z])" }]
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

export function hostOf(u: string | null | undefined): string | null {
  try { return new URL(String(u || "")).hostname.toLowerCase().replace(/^www\./, "") } catch { return null }
}

export function readPageMeta(raw: string, pageUrl: string | null | undefined, m: { patterns?: { codes?: CodePattern[] }; meta?: { names?: string[] } } = {}): PageMeta {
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
    if (!/^https?:/i.test(abs) || !host || hostOf(abs) !== host || seenHref.has(abs)) continue
    seenHref.add(abs); total++
    if (links.length < MAX_LINKS) links.push({ href: abs, text: flat(a[2]).slice(0, 160), offset: a.index! })
  }
  return { reader: PAGE_META_V1, title: t ? { text: flat(t[1]), offset: t.index! } : null, h1, codes, codes_status: codes.length ? "read" : "no_code", links, links_total: total, host, headings: headingList(page), meta: metaTags(page, m.meta?.names) }
}
