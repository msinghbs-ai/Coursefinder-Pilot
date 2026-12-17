// CF-247 s1628 (S2-Build, 5 Dec 2026; COORD-20261205-067 (2a)): page-text-v1. A read-only reader of ONE stored page (the container's route
// page_text_v1), with no AI: the prepared page text (the one text preparation, ondemand.ts prepareText), the page title, the h1 to h3 headings,
// every same-host link (address and anchor text) and the CRICOS course codes the page prints. Stored pages are gzip in storage; the container
// inflates them, so a lane with no SQL path to the bytes (scholarship pages, description and English passages, listing and search pages for the
// link pass) can read them through a job. No fetch, no writes.
// HTML pages are read with page-meta-v1's title, heading, code and link readers (the same code, so both routes agree); a markdown capture (Firecrawl)
// has its # to ### headings and [text](address) links read here. Options come with the job (settings.page_text, filled from pipeline settings by
// svc_ondemand_submit_v1): max_chars caps the text returned (its full length is reported), codes replaces the default CRICOS pattern.
import { courseInstanceBlock, JSON_LD_V1, prepareText, TEXT_PREP } from "./ondemand.ts";
import { DEFAULT_CODES, hostOf, keepsLink, readPageMeta, type CodePattern } from "./page-meta.ts";

export const PAGE_TEXT_V1 = "page-text-v1"
export type PageTextOptions = { max_chars?: number; codes?: CodePattern[]; link_hosts?: string[] }  // s1983: link_hosts, the university's own sites whose links are kept too
export type PageText = {
  reader: string
  text_prep: string
  json_ld: string | null  // s1808: the schema.org course data reader, when the page has course instances (appended after the text)
  format: "html" | "markdown"
  text: string
  text_chars: number
  text_truncated: boolean
  title: string | null
  headings: { text: string; level: number }[]
  links: { href: string; text: string }[]
  links_total: number
  host: string | null
  codes: { code: string; kind: string; quote: string }[]
  codes_status: "read" | "no_code" | "bad_pattern"
}
const MAX_LINKS = 500  // fixed: links returned per page (the total is reported), as page-meta-v1

export function isMarkdown(raw: string): boolean {
  const s = String(raw || "").slice(0, 20000)
  return !/<(html|body|head|div|p|a|h[1-6]|table|ul|li|span|meta|title)\b/i.test(s)
}

// markdown captures: # to ### headings, [text](address) links on the page's own host (and the job's link hosts), codes from the prepared text
function readMarkdown(raw: string, pageUrl: string | null, pats: CodePattern[], linkHosts?: string[]) {
  const host = hostOf(pageUrl)
  const headings = [...raw.matchAll(/^(#{1,3})[ \t]+(.+?)[ \t#]*$/gm)].map((m) => ({ text: m[2].replace(/\*\*/g, "").trim(), level: m[1].length })).filter((h) => h.text)
  const title = headings.find((h) => h.level === 1)?.text ?? null
  const links: { href: string; text: string }[] = []
  const seen = new Set<string>()
  let total = 0
  for (const m of raw.matchAll(/(?<!!)\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)/g)) {
    let abs: string
    try { abs = new URL(m[2], pageUrl || undefined).toString().replace(/#.*$/, "") } catch { continue }
    if (!/^https?:/i.test(abs) || !keepsLink(host, abs, linkHosts) || seen.has(abs)) continue
    seen.add(abs); total++
    if (links.length < MAX_LINKS) links.push({ href: abs, text: m[1].replace(/\*\*/g, "").replace(/\s+/g, " ").trim().slice(0, 160) })
  }
  const text = prepareText(raw)
  const codes: PageText["codes"] = []
  const seenCode = new Set<string>()
  for (const p of pats) {
    let re: RegExp
    try { re = new RegExp(p.re, "g") } catch { return { host, headings, title, links, total, codes: [], status: "bad_pattern" as const } }
    for (const x of text.matchAll(re)) {
      const code = (x[1] ?? x[0]).trim()
      if (!code || seenCode.has(`${p.kind}|${code}`)) continue
      seenCode.add(`${p.kind}|${code}`)
      codes.push({ code, kind: p.kind, quote: text.slice(Math.max(0, x.index! - 80), x.index! + x[0].length + 40).replace(/\s+/g, " ").trim().slice(0, 160) })
    }
  }
  return { host, headings, title, links, total, codes, status: (codes.length ? "read" : "no_code") as "read" | "no_code" }
}

export function readPageText(raw: string, pageUrl: string | null | undefined, o: PageTextOptions = {}): PageText {
  const page = String(raw || "")
  const pats = Array.isArray(o.codes) && o.codes.length ? o.codes : DEFAULT_CODES
  // s1808 (COORD-20261208-428): the page's schema.org CourseInstance entries (never a domestic-only one) follow the text as a marked section, so a
  // dated start the page states only in its JSON-LD is on the stored text a proof reads
  const ld = isMarkdown(page) ? "" : courseInstanceBlock(page)
  const full = prepareText(page.replace(/<!--[\s\S]*?-->/g, " ")) + ld  // HTML comments are not page text (a Flinders page left "-->" in it)
  const max = Number.isFinite(Number(o.max_chars)) && Number(o.max_chars) > 0 ? Math.floor(Number(o.max_chars)) : full.length
  const base = { reader: PAGE_TEXT_V1, text_prep: TEXT_PREP, json_ld: ld ? JSON_LD_V1 : null, text: full.slice(0, max), text_chars: full.length, text_truncated: full.length > max }
  if (isMarkdown(page)) {
    const md = readMarkdown(page, pageUrl ?? null, pats, o.link_hosts)
    return { ...base, format: "markdown", title: md.title, headings: md.headings, links: md.links, links_total: md.total, host: md.host, codes: md.codes, codes_status: md.status }
  }
  const meta = readPageMeta(page, pageUrl, { patterns: { codes: pats }, link_hosts: o.link_hosts })
  return { ...base, format: "html", title: meta.title?.text ?? (meta.h1[0]?.text ?? null), headings: meta.headings,
           links: meta.links.map((l) => ({ href: l.href, text: l.text })), links_total: meta.links_total, host: meta.host,
           codes: meta.codes.map((c) => ({ code: c.code, kind: c.kind, quote: c.quote })), codes_status: meta.codes_status }
}
