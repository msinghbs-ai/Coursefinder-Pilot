// CF-247 s1628 (S2-Build, 5 Dec 2026; COORD-20261205-067 (2a)): page-text-v1. A read-only reader of ONE stored page (the container's route
// page_text_v1), with no AI: the prepared page text (the one text preparation, ondemand.ts prepareText), the page title, the h1 to h3 headings,
// every same-host link (address and anchor text) and the CRICOS course codes the page prints. Stored pages are gzip in storage; the container
// inflates them, so a lane with no SQL path to the bytes (scholarship pages, description and English passages, listing and search pages for the
// link pass) can read them through a job. No fetch, no writes.
// HTML pages are read with page-meta-v1's title, heading, code and link readers (the same code, so both routes agree); a markdown capture (Firecrawl)
// has its # to ### headings and [text](address) links read here. Options come with the job (settings.page_text, filled from pipeline settings by
// svc_ondemand_submit_v1): max_chars caps the text returned (its full length is reported), codes replaces the default CRICOS pattern.
import { prepareText, TEXT_PREP } from "./ondemand.ts";
import { DEFAULT_CODES, hostOf, providerLink, readPageMeta, type CodePattern } from "./page-meta.ts";

import { htmlTableGrid } from "./entry-html-table.ts";

export const PAGE_TEXT_V1 = "page-text-v1"
export type PageTextOptions = { max_chars?: number; codes?: CodePattern[]; provider_hosts?: string[] }
export type PageText = {
  reader: string
  text_prep: string
  format: "html" | "markdown"
  text: string
  tables: string[][][]
  tables_truncated: boolean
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

// markdown captures: # to ### headings, [text](address) links on the page's own host, codes from the prepared text
function readMarkdown(raw: string, pageUrl: string | null, pats: CodePattern[], hosts: string[]) {
  const host = hostOf(pageUrl)
  const headings = [...raw.matchAll(/^(#{1,3})[ \t]+(.+?)[ \t#]*$/gm)].map((m) => ({ text: m[2].replace(/\*\*/g, "").trim(), level: m[1].length })).filter((h) => h.text)
  const title = headings.find((h) => h.level === 1)?.text ?? null
  const links: { href: string; text: string }[] = []
  const seen = new Set<string>()
  let total = 0
  for (const m of raw.matchAll(/(?<!!)\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)/g)) {
    let abs: string
    try { abs = new URL(m[2], pageUrl || undefined).toString().replace(/#.*$/, "") } catch { continue }
    if (!providerLink(abs, host, hosts) || seen.has(abs)) continue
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

// FIB-028. Preserve column positions, including blank cells. Return complete tables only within the job's output budget.
function pageTables(page: string, markdown: boolean, max: number) {
  const tables: string[][][] = []
  let remaining = max
  const blocks = markdown ? page.matchAll(/(?:^\s*\|[^\n]*\|[ \t]*$(?:\n|$))+/gm) : page.matchAll(/<table\b[\s\S]*?<\/table>/gi)
  for (const [block] of blocks) {
    if (block.length > max * 8) return { tables, tables_truncated: true }
    let grid: string[][]
    if (markdown) {
      const rows = block.trim().split(/\r?\n/).map(line => line.trim().slice(1, -1).split(/(?<!\\)\|/).map(cell => cell.trim().replace(/\\\|/g, "|")))
      if (rows.length < 2 || !rows[1].every(cell => /^:?-{3,}:?$/.test(cell))) continue
      grid = [rows[0], ...rows.slice(2)]
    } else {
      grid = htmlTableGrid(block).grid
    }
    if (!grid.length) continue
    remaining -= JSON.stringify(grid).length
    if (remaining < 0) return { tables, tables_truncated: true }
    tables.push(grid)
  }
  return { tables, tables_truncated: false }
}

export function readPageText(raw: string, pageUrl: string | null | undefined, o: PageTextOptions = {}): PageText {
  const page = String(raw || "")
  const pats = Array.isArray(o.codes) && o.codes.length ? o.codes : DEFAULT_CODES
  const full = prepareText(page.replace(/<!--[\s\S]*?-->/g, " "))  // HTML comments are not page text (a Flinders page left "-->" in it)
  const max = Number.isFinite(Number(o.max_chars)) && Number(o.max_chars) > 0 ? Math.floor(Number(o.max_chars)) : full.length
  const markdown = isMarkdown(page)
  const base = { ...pageTables(page, markdown, max), reader: PAGE_TEXT_V1, text_prep: TEXT_PREP, text: full.slice(0, max), text_chars: full.length, text_truncated: full.length > max }
  if (markdown) {
    const md = readMarkdown(page, pageUrl ?? null, pats, o.provider_hosts || [])
    return { ...base, format: "markdown", title: md.title, headings: md.headings, links: md.links, links_total: md.total, host: md.host, codes: md.codes, codes_status: md.status }
  }
  const meta = readPageMeta(page, pageUrl, { patterns: { codes: pats }, provider_hosts: o.provider_hosts })
  return { ...base, format: "html", title: meta.title?.text ?? (meta.h1[0]?.text ?? null), headings: meta.headings,
           links: meta.links.map((l) => ({ href: l.href, text: l.text })), links_total: meta.links_total, host: meta.host,
           codes: meta.codes.map((c) => ({ code: c.code, kind: c.kind, quote: c.quote })), codes_status: meta.codes_status }
}
