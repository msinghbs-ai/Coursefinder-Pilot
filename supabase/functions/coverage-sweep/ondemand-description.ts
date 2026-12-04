// description-v1 (proposed by SS-Pilot-Descriptions, 3 Dec 2026; for S1-Build via SS-Pilot-Coordination; D20, D21, D22). Integrated by S1-Build in s1592.
// Container reader for the Descriptions field module. Pure functions: no network, no AI, no writes.
// Reads ONE stored page capture (HTML or markdown) and returns the page's own overview passage, word for word, with its offsets in the
// prepared text, so the platform can (a) store it as the evidence-grade source passage (D20) and (b) give it to the module's pinned
// summary step. Every outcome has an explicit status (silent no-op lesson); nothing is ever parked without a reason.
//
// Mapping block (pipeline.uni_adapter_mapping_versions.mapping.description), every key optional:
//   start:       heading patterns, in order of preference (first heading that matches wins)
//   end:         heading patterns that close the section (else the next heading at the same or a higher level)
//   html_scope:  a tag name to keep before reading (e.g. "main" or "article"), so navigation and footers never reach the text
//   fallback:    "meta" (default) | "lead" | "none": "meta" uses the page's own meta or og description when no section is found;
//                "lead" first takes the opening paragraphs after the h1 (About pages with no headings), then meta
//   min_chars / max_chars: passage length window (defaults 80 / 1200); whole sentences only, never cut mid-sentence
//   kind:        "course" (default) | "provider"

import { headingList } from "./page-meta.ts"

export const DESCRIPTION_V1 = "description-v1"

export type DescriptionMapping = {
  start?: string[]; end?: string[]; html_scope?: string; fallback?: "meta" | "lead" | "none"
  min_chars?: number; max_chars?: number; kind?: "course" | "provider"
  defaults?: boolean  // s1603: false = the mapping's own start patterns only, no default headings
}
export type DescriptionContext = { title?: string | null; codes?: string[]; provider_names?: string[] }
export type DescriptionResult = {
  reader: string
  status: "read" | "read_meta" | "no_section" | "too_short" | "too_long" | "not_course_page" | "identity_fail" | "bad_pattern" | "refused"
  passage: string | null
  sentences: { text: string; start: number; end: number }[]
  heading: string | null
  next_heading: string | null
  source: "section" | "meta" | null
  dropped: { text: string; why: string }[]
  page_title: string | null
  title_similarity: number | null
  passage_sha256?: string
  text_prep: string
  headings: { text: string; level: number }[]  // s1603: the page's h1-h3, the same list page-meta-v1 returns
}

// Default overview headings seen on AU course pages (Adelaide "Why <degree>?", "Overview", "Course overview", "About this course" …).
// A university's mapping puts its own first; these are the fallback list.
export const DEFAULT_START = [
  "^(course |program(me)? |degree )?overview$",
  "^about (this|the) (course|degree|program(me)?)$",
  "^why (study|choose) .{0,80}$",  // s1603 (h): the open "^why …?$" default was dropped: it caught a policy paragraph on 45 UniSC pages
  "^(course|program(me)?) (description|summary|introduction)$",
  "^introduction$",
  "^what you('|’)?ll (study|learn)$",
]
const NOT_COURSE = /\b(course|page|program(me)?) (was )?not found\b|\b404\b|\bno longer (offered|available)\b|\bsearch results\b|\bfind a course\b/i  // s1603: a "Find a course" search page is not a course page
const CTA = /^(apply( now| today)?|enquire( now)?|download( the)? (brochure|guide)|read more|learn more|find out more|register (now|your interest)|book (a|your) .{0,30}|chat (with|to) us|share( this)?|print( this page)?|back to top|skip to .*)$/i
// Never part of a description (fees, visas, money, rankings, outcomes promises): the same topics the legacy refused-word lists hold back
const REFUSED = /\b(fees?|tuition|visa|visas|scholarships?|bursar(y|ies)|loans?|ranked|ranking|rankings|rated|qs|times higher|salary|salaries|employment rate|guaranteed?|atar|selection rank)\b|\$\s?\d/i

const ENT: Record<string, string> = { nbsp: " ", amp: "&", quot: '"', "#39": "'", apos: "'", rsquo: "’", lsquo: "‘", ldquo: "“", rdquo: "”", ndash: "–", mdash: "—", lt: "<", gt: ">", hellip: "…" }
const dec = (s: string) => s.replace(/&(#?[a-z0-9]+);/gi, (m, e: string) => ENT[e.toLowerCase()] ?? (/^#\d+$/.test(e) ? String.fromCharCode(Number(e.slice(1))) : /^#x[0-9a-f]+$/i.test(e) ? String.fromCharCode(parseInt(e.slice(2), 16)) : m))
const flat = (s: string) => dec(s.replace(/<[^>]+>/g, " ")).replace(/\s+/g, " ").trim()
const rx = (p: string, f = "i") => { try { return new RegExp(p, f) } catch { return null } }

export function pageMeta(raw: string): { title: string | null; meta: string | null; og: string | null; h1: string | null } {
  const tag = (re: RegExp) => { for (const m of raw.matchAll(/<meta\b[^>]*>/gi)) if (re.test(m[0])) { const c = /\bcontent\s*=\s*("([^"]*)"|'([^']*)')/i.exec(m[0]); if (c) return dec(c[2] ?? c[3] ?? "").trim() || null } return null }
  const t = /<title\b[^>]*>([\s\S]*?)<\/title>/i.exec(raw), h = /<h1\b[^>]*>([\s\S]*?)<\/h1>/i.exec(raw)
  return { title: t ? flat(t[1]) : null, meta: tag(/\bname\s*=\s*["']description["']/i), og: tag(/\bproperty\s*=\s*["']og:description["']/i), h1: h ? flat(h[1]) : null }
}

// Heading-aware text: the same block breaks as text-prep-v2, with each h1–h4 (HTML) or #–#### (markdown) recorded at its offset
export function prepareWithHeadings(page: string, scope?: string): { text: string; heads: { level: number; text: string; at: number }[]; items: number[] } {
  // s1603 (f, from SS-Pilot-Descriptions): NUL is reserved for the heading markers below; a NUL already in the page is dropped (Postgres jsonb refuses \u0000)
  let s = String(page || "").replace(/\u0000/g, "")
  const isHtml = /<\/?(html|body|div|p|h[1-6])\b/i.test(s)
  if (isHtml) {
    if (scope && /^[a-z][a-z0-9-]*$/i.test(scope)) { const m = new RegExp(`<${scope}\\b[^>]*>([\\s\\S]*?)</${scope}>`, "i").exec(s); if (m) s = m[1] }
    s = s.replace(/<(script|style|noscript|svg|template|nav|header|footer|form|button)\b[\s\S]*?<\/\1>/gi, " ")
    s = s.replace(/<h([1-4])\b[^>]*>([\s\S]*?)<\/h\1>/gi, (_m, l: string, inner: string) => `\n\u0000H${l}\u0000${flat(inner)}\n`)
    s = s.replace(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi, (_m, row: string) => "\n" + flat(row.replace(/\u0000H[1-4]\u0000/g, " ")) + "\n")  // a heading inside a table row loses its marker
    s = s.replace(/<li\b[^>]*>/gi, "\n\u0002")  // s1603: list items are marked, so a dropped item can take its lead-in with it
    s = s.replace(/<br\s*\/?>/gi, "\n").replace(/<\/(p|div|li|section|article|table|ul|ol|dt|dd)>/gi, "\n").replace(/<[^>]+>/g, " ")
    s = dec(s)
  } else {
    s = s.replace(/^(#{1,4})\s+(.+?)\s*#*\s*$/gm, (_m, h: string, t: string) => `\u0000H${h.length}\u0000${t.replace(/\*\*/g, "")}`)
    s = s.replace(/\[([^\]]*)\]\([^)]*\)/g, "$1").replace(/\*\*/g, "")
  }
  s = s.replace(/[ \t]+/g, " ").replace(/ *\n */g, "\n").replace(/\n{2,}/g, "\n").trim()
  const heads: { level: number; text: string; at: number }[] = []
  const items: number[] = []
  let text = ""
  for (let line of s.split("\n")) {
    if (line.startsWith("\u0002")) { line = line.slice(1).trim(); if (line) items.push(text.length) }
    line = line.replace(/\u0002/g, "")
    const h = /^\u0000H([1-4])\u0000(.*)$/.exec(line)
    if (h) { const ht = h[2].replace(/\u0000/g, "").trim(); heads.push({ level: Number(h[1]), text: ht, at: text.length }); text += ht + "\n" }
    else text += line.replace(/\u0000H[1-4]\u0000/g, " ").replace(/\u0000/g, "") + "\n"
  }
  return { text, heads, items }
}

const words = (s: string) => new Set(String(s || "").toLowerCase().replace(/\([^)]*\)/g, " ").split(/[^a-z0-9]+/).filter((w) => w.length > 2 && !["the", "and", "with", "for", "university", "course", "degree"].includes(w)))
export function titleSimilarity(a: string | null | undefined, b: string | null | undefined): number | null {
  if (!a || !b) return null
  const x = words(a), y = words(b)
  if (!x.size || !y.size) return null
  let n = 0; for (const w of x) if (y.has(w)) n++
  return Math.round((2 * n / (x.size + y.size)) * 100) / 100  // s1603 (g): symmetric, so a short title inside a longer one is not a full match
}

// whole sentences, with offsets into the prepared text
export function sentencesOf(block: string, base: number): { text: string; start: number; end: number }[] {
  const out: { text: string; start: number; end: number }[] = []
  const re = /[^.!?\n]+(?:[.!?]+["”’)]?|$)/g
  for (const m of block.matchAll(re)) {
    const raw = m[0]; const t = raw.trim()
    if (!t) continue
    const lead = raw.length - raw.trimStart().length
    out.push({ text: t, start: base + m.index! + lead, end: base + m.index! + lead + t.length })
  }
  return out
}

export async function sha256(s: string): Promise<string> {
  return [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))].map((b) => b.toString(16).padStart(2, "0")).join("")
}

export async function readDescription(page: string, m: DescriptionMapping = {}, ctx: DescriptionContext = {}): Promise<DescriptionResult> {
  const min = Math.max(40, Number(m.min_chars ?? 80)), max = Math.min(4000, Math.max(min, Number(m.max_chars ?? 1200)))
  const meta = pageMeta(page)
  const { text, heads, items } = prepareWithHeadings(page, m.html_scope)
  const itemAt = new Set(items)
  const headings = headingList(page)
  const base = (over: Partial<DescriptionResult>): DescriptionResult => ({ reader: DESCRIPTION_V1, status: "no_section", passage: null, sentences: [], heading: null, next_heading: null,
    source: null, dropped: [], page_title: meta.h1 || meta.title, title_similarity: null, text_prep: "text-prep-v2+headings", headings, ...over })

  // gate 1: a real course page (a "Course not found" or search page is never read, however it was bound)
  const head = `${meta.title || ""} ${meta.h1 || ""} ${text.slice(0, 600)}`
  if (NOT_COURSE.test(head)) return base({ status: "not_course_page" })
  // gate 2: identity, for course pages (provider pages prove the name instead)
  const sim = (m.kind ?? "course") === "course" ? titleSimilarity(ctx.title, meta.h1 || meta.title) : null
  const codeOk = (ctx.codes || []).some((c) => c && new RegExp(`(?<![0-9A-Za-z])${c.replace(/[^0-9A-Za-z]/g, "")}(?![0-9A-Za-z])`, "i").test(page))
  if ((m.kind ?? "course") === "course" && !codeOk && sim !== null && sim < 0.55) return base({ status: "identity_fail", title_similarity: sim })
  if ((m.kind ?? "course") === "provider" && (ctx.provider_names || []).length && !(ctx.provider_names || []).some((n) => n && text.toLowerCase().includes(n.toLowerCase())))
    return base({ status: "identity_fail" })

  // the section: the mapping's start patterns first, then the defaults
  const starts = [...(m.start || []), ...(m.defaults === false ? [] : DEFAULT_START)].map((p) => ({ p, re: rx(p) }))
  if (starts.some((s) => !s.re) || (m.end || []).some((p) => !rx(p))) return base({ status: "bad_pattern", title_similarity: sim })
  let hi = -1
  for (const s of starts) { hi = heads.findIndex((h) => s.re!.test(h.text)); if (hi >= 0) break }
  const dropped: { text: string; why: string }[] = []
  const take = (block: string, at: number, source: "section" | "meta", heading: string | null, nextHeading: string | null): DescriptionResult => {
    const lines = block.split("\n").reduce<{ s: string; at: number }[]>((acc, l) => { acc.push({ s: l, at: (acc.length ? acc[acc.length - 1].at + acc[acc.length - 1].s.length + 1 : at) }); return acc }, [])
      .filter((x) => x.s.trim()).map((x) => ({ ...x, item: itemAt.has(x.at), kept: [] as { text: string; start: number; end: number }[], lost: false }))
    for (const line of lines) {
      const l = line.s.trim()
      if (CTA.test(l)) { dropped.push({ text: l, why: "call_to_action" }); line.lost = true; continue }
      if (l.length < 20) { dropped.push({ text: l, why: "short_line" }); line.lost = true; continue }
      for (const s of sentencesOf(line.s, line.at)) {
        if (REFUSED.test(s.text)) { dropped.push({ text: s.text, why: "refused_topic" }); line.lost = true; continue }
        if (!/[.!?]["”’)]?$/.test(s.text)) { dropped.push({ text: s.text, why: "not_a_sentence" }); line.lost = true; continue }
        line.kept.push(s)
      }
    }
    // s1603: when items of a list were dropped, the list's lead-in line goes too, and so does a single surviving item
    for (let i = 0; i < lines.length; i++) {
      if (!lines[i].item || (i > 0 && lines[i - 1].item)) continue
      let j = i; while (j < lines.length && lines[j].item) j++
      const run = lines.slice(i, j)
      if (run.some((x) => x.lost)) {
        const lead = i > 0 && !lines[i - 1].item ? lines[i - 1] : null
        if (lead) { for (const s of lead.kept) dropped.push({ text: s.text, why: "list_lead_in" }); lead.kept = [] }
        const left = run.filter((x) => x.kept.length)
        if (left.length === 1) { for (const s of left[0].kept) dropped.push({ text: s.text, why: "single_list_item" }); left[0].kept = [] }
      }
      i = j - 1
    }
    const kept = lines.flatMap((x) => x.kept)
    // whole sentences from the start of the section, up to max
    const out: typeof kept = []; let len = 0
    for (const s of kept) { const add = (out.length ? 1 : 0) + s.text.length; if (len + add > max) break; out.push(s); len += add }
    if (!out.length && kept.length) return base({ status: "too_long", heading, next_heading: nextHeading, source, dropped, title_similarity: sim })
    const passage = out.map((s) => s.text).join(" ")
    if (/^credit points\b/i.test(passage)) return base({ status: "refused", heading, next_heading: nextHeading, source, dropped: [...dropped, { text: out[0].text, why: "credit_points" }], title_similarity: sim })  // s1603
    if (passage.length < min) return base({ status: "too_short", passage: passage || null, sentences: out, heading, next_heading: nextHeading, source, dropped, title_similarity: sim })
    return base({ status: source === "section" ? "read" : "read_meta", passage, sentences: out, heading, next_heading: nextHeading, source, dropped, title_similarity: sim })
  }
  const hashed = async (r: DescriptionResult) => ({ ...r, ...(r.passage && (r.status === "read" || r.status === "read_meta") ? { passage_sha256: await sha256(r.passage) } : {}) })
  let section: DescriptionResult | null = null
  if (hi >= 0) {
    const h = heads[hi]
    const endRes = (m.end || []).map((p) => rx(p)!)
    const nx = heads.slice(hi + 1).find((x) => endRes.some((re) => re.test(x.text)) || x.level <= Math.max(h.level, 2))
    const from = h.at + h.text.length + 1, to = nx ? nx.at : text.length
    section = take(text.slice(from, to), from, "section", h.text, nx?.text ?? null)
    if (section.status === "read" || m.fallback === "none") return hashed(section)
  }
  // "lead" (provider About pages with no headings, e.g. Avondale): the opening paragraphs after the h1, up to the next heading
  if (m.fallback === "lead" && !section) {
    const h1 = heads.find((h) => h.level === 1)
    const from = h1 ? h1.at + h1.text.length + 1 : 0
    const nx = heads.find((h) => h.at >= from)
    const lead = take(text.slice(from, nx ? nx.at : text.length), from, "section", h1?.text ?? null, nx?.text ?? null)
    if (lead.status === "read") return hashed({ ...lead, heading: null })
    section = lead
  }
  const md = m.fallback !== "none" ? (meta.meta || meta.og) : null
  if (md) {
    const r = take(md, -1, "meta", null, null)  // meta text sits outside the body: offsets -1, the quote is the meta tag itself
    if (r.status === "read_meta" || !section) return hashed({ ...r, sentences: r.sentences.map((s) => ({ ...s, start: -1, end: -1 })) })
  }
  return section ?? base({ status: "no_section", dropped, title_similarity: sim })  // the section's own reason (too_short, too_long) beats a bare "no_section"
}

// job-level: the same passage on more than `limit` courses of one university is boilerplate, never a course description
// s1603: courses that share one canonical title (the same degree listed twice, for example per campus) count once
export function boilerplate(results: { provider_id: string; passage_sha256?: string | null; title?: string | null }[], limit = 2): Set<string> {
  const n = new Map<string, Set<string>>()
  for (const [i, r] of results.entries()) if (r.passage_sha256) {
    const k = `${r.provider_id}|${r.passage_sha256}`
    const t = r.title ? String(r.title).toLowerCase().replace(/[^a-z0-9]+/g, " ").trim() : `#${i}`
    n.set(k, (n.get(k) || new Set()).add(t))
  }
  return new Set([...n].filter(([, c]) => c.size > limit).map(([k]) => k.split("|")[1]))
}
