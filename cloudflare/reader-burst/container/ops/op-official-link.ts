// Untether-Core C1 operation: official course link identity (COORD-S1 UI-10 order 3; UI-20 option A; UNTETHER-01 phase 3). One stored copy of a page,
// read in the container with the shared page reader (page_text_v1, op-page-text.ts), proves or refuses that it is one course's official page:
//   - GOLD2 identity, in order: the course's CRICOS code printed and owned by this course alone (cricos_code); the university's own course code read
//     from the address path and owned by this course alone (adapter_code); the course's exact title as the page title or a level-1 heading, unique
//     among the university's courses (exact_title); for a course with no link only, a longer title containing it (partial_title, a Layer 4 item,
//     never admitted by the machine). Each basis is used only when the university's all.official_link_bases enables it (partial_title is always a
//     Layer 4 item). A printed CRICOS code owned by another course stops every basis.
//   - the page checks of security.d74_link_page_refusal_v1 (live md5 2dd20d28…), read with the link rule keys: own host, domestic view, not-found page,
//     search page, query page, old year, no title, too many codes, not the page of record.
// It is the reading part of security.d74_link_proofs_v1 (d5c96971…, CF-247 s1989 and E5) with d74_link_rules_v1 (09a371ef…),
// course_link_international_view_v1 (51b6042b…) and d74_link_feed_address_v1 (1b1ba529…). The university's facts it needs (its courses' codes and
// title owners, its own-code identifiers, its hosts and mapping views, the international-view setting and the two link settings) come with the
// request from the dispatcher, which also keeps what is not reading: locks, a rejected page, Layer 4 pending, a filled or held link, the copy chosen.
// No host, code, title, word or pattern of any university is written here.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { DEFAULT_CODES, readPageText } from "./op-page-text.ts";
import { pdfBoxText, type PdfPage } from "./op-pdf.ts";
import { visibleText } from "./op-html.ts";

export const OP = "official_link_identity";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = [
  { key: "all.official_link_bases", kind: "enum_list", required: true },
  { key: "all.link_not_found_patterns", kind: "regex_list", required: false },
  { key: "all.link_refuse_url_patterns", kind: "regex_list", required: false },
  { key: "all.link_year_url_patterns", kind: "regex_list", required: false },
  { key: "all.link_query_allowed_patterns", kind: "regex_list", required: false },
  { key: "all.course_page_preference", kind: "regex_list", required: false },
  { key: "all.domestic_view_patterns", kind: "regex_list", required: false },
  { key: "all.feed_page_template", kind: "text_list", required: false },
];
export const BASES = ["cricos_code", "adapter_code", "exact_title", "partial_title"];  // fixed: the GOLD2 order (RULE 0 §3)
export const KINDS = ["read_page", "no_link", "course_url", "rebind"];               // fixed: the D74 link work kinds

// A pattern written for PostgreSQL that JavaScript reads differently (POSIX classes, \m \M \y \Y word edges, embedded ARE options) is refused, never
// read with another meaning (the rule key is checked on save in PostgreSQL; the container uses the JavaScript engine).
const PG_ONLY = /\[\[:|\\[mMyY]|^\(\?[a-z]+\)|^\*\*\*/;
export function pgOnly(p: string): boolean { return PG_ONLY.test(p); }

/** lower(regexp_replace(x, '[^[:alnum:]]', '', 'g')): letters and digits only, lower case. */
export const normTitle = (s: string | null | undefined) => String(s ?? "").replace(/[^\p{L}\p{N}]/gu, "").toLowerCase();
const btrim = (s: string) => s.replace(/^ +| +$/g, "");
const re = (p: string, flags = "i") => { try { return new RegExp(p, flags) } catch { return null } };
/** substring(s from p): the first group when the pattern has one, else the whole match; null when it does not match. */
function substringFrom(s: string, p: string): string | null {
  const r = re(p, "");
  if (!r) return null;
  const m = s.match(r);
  return m ? (m.length > 1 ? (m[1] ?? null) : m[0]) : null;
}
const hostPart = (u: string) => (u.match(/^https?:\/\/([^/?#:]+)/i)?.[1] ?? "").toLowerCase().replace(/^www\./, "");
const pathPart = (u: string) => u.split("#")[0].match(/^https?:\/\/[^/?#]+(\/[^?#]*)/i)?.[1] ?? "/";

/** security.course_link_international_view_v1 with the setting course_link.international_views ("host|path prefix|query") handed in. */
export function internationalView(url: string, views: string[]): string {
  for (const r of views) {
    const [h = "", prefix = "", q = ""] = r.split("|");
    if (q === "") continue;
    const host = (url.match(/^https?:\/\/([^/?#]+)/i)?.[1] ?? null);
    const path = url.match(/^https?:\/\/[^/?#]+(\/[^?#]*)/i)?.[1] ?? "/";
    if (host === null || host.toLowerCase() !== h.toLowerCase() || !path.startsWith(prefix)) continue;  // like prefix || '%' (no wildcard in prefix)
    const noHash = url.split("#")[0];
    if (noHash.toLowerCase().includes(q.split("=")[0].toLowerCase() + "=")) continue;
    const hash = url.includes("#") ? "#" + url.slice(url.indexOf("#") + 1) : "";
    return noHash + (noHash.includes("?") ? "&" : "?") + q + hash;
  }
  return url;
}

export type LinkRules = { hosts: string[]; domestic: string[]; not_found: string[]; refuse: string[]; pref: string[]; query: string[]; views: string[]; year: string[];
  max_codes: number; head_chars: number; international_views: string[] };
/** security.d74_link_page_refusal_v1: why this page cannot be the course's official page (null when it can be). */
export function pageRefusal(R: LinkRules, url: string, title: string | null, text: string | null, codes: number, year: number, o: { pdf?: boolean } = {}): string | null {
  const vUrl = url.split("#")[0], host = hostPart(url), path = pathPart(url);
  const qPart = vUrl.split("?")[1] ?? "", query = qPart === "" ? null : qPart;
  const head = [title, text].filter((x) => x != null).join("\n").slice(0, Math.max(0, R.head_chars));
  const any = (list: string[], s: string) => list.some((p) => re(p)?.test(s));
  if (host === "" || !R.hosts.some((h) => h !== "" && (host === h || host.endsWith("." + h)))) return "LINK_NOT_OWN_HOST";
  if (any(R.domestic, vUrl)) return "DOMESTIC_VIEW_SELECTED";
  if (any(R.not_found, head)) return "LINK_NOT_FOUND_PAGE";
  if (any(R.refuse, vUrl)) return "LINK_SEARCH_PAGE";
  const prefHit = any(R.pref, vUrl);
  if (query !== null && !prefHit && !any(R.query, vUrl) && !R.views.includes(query.toLowerCase())
    && internationalView(vUrl.split("?")[0], R.international_views) !== vUrl) return "LINK_QUERY_PAGE";
  for (const m of path.matchAll(/(?:^|\/)((?:19|20)[0-9]{2})(?=\/|$)/g)) if (Number(m[1]) < year) return "LINK_OLD_YEAR";  // fixed: a year path segment
  for (const p of R.year) { const y = substringFrom(vUrl, p); if (y !== null && /^[0-9]{4}$/.test(y) && Number(y) < year) return "LINK_OLD_YEAR"; }
  if (!o.pdf && btrim(title ?? "") === "") return "LINK_NOT_COURSE_PAGE";  // COORD-S1 UI-25 §1: the no-title check does not apply to a PDF copy
  if (codes > R.max_codes) return "LINK_NOT_COURSE_PAGE";
  if (R.pref.length > 0 && !prefHit) return "LINK_NOT_PAGE_OF_RECORD";
  return null;
}

/** security.d74_link_feed_address_v1: a data copy's address by the university's feed_page_template [pattern, replacement], on its own host only. */
export function feedAddress(sourceUrl: string, template: unknown, hosts: string[]): string | null {
  if (!Array.isArray(template) || template.length !== 2) return null;
  const base = btrim(sourceUrl).replace(/[?#].*$/, "");
  const r = re(String(template[0]), "");
  if (!r) return null;
  // PostgreSQL's replacement: \1 to \9 and \& are the groups; a literal $ stays literal
  const rep = String(template[1]).replace(/\$/g, "$$$$").replace(/\\([1-9])/g, "$$$1").replace(/\\&/g, "$$&");
  const url = base.replace(r, rep);
  const host = hostPart(url);
  if (url === base || host === "" || !hosts.some((h) => h !== "" && (host === h || host.endsWith("." + h)))) return null;
  return url;
}

export type Facts = {
  kind: string; source_url: string; fixed_url?: string | null; year: number;
  course: { id: string; codes: string[]; title: string };           // its CRICOS codes; its canonical title (normalised here)
  code_owners: Record<string, string | null>;                       // each CRICOS code of the university's active courses: its one course, or null when shared
  title_owners: Record<string, string | null>;                      // each normalised title (8+ characters): its one course, or null when shared
  identifiers: Record<string, string[]>;                            // each own course code (as stored): the courses that carry it
  code_pattern: string | null;                                      // mapping_course_code_pattern_v1
  hosts: string[]; views: string[]; international_views: string[]; max_codes: number; head_chars: number; max_chars?: number;
};
export type Identity = { hold: string; detail?: string } | {
  hold: null; link_url: string; basis: string | null; refusal: string | null; title: string | null; quote: string | null;
  page: { codes: { code: string; quote: string }[]; titles: string[]; title: string | null }; matched_codes: string[]; title_hit: string | null };

/** The reading part of security.d74_link_proofs_v1 for one (course, stored copy, kind). */
export function linkIdentity(raw: string, F: Facts, keys: Record<string, unknown>): Identity {
  const page = readPageText(raw, F.source_url, F.max_chars ? { max_chars: F.max_chars } : {});
  // the stored page_text_v1 reading's fields, as d74_link_proofs_v1 reads them
  // the registration codes the shared reader prints (its own default pattern's kind; a code with no kind is one of them, as d74_link_proofs_v1 reads it)
  const kind = DEFAULT_CODES[0].kind;
  // S3-Build QA 21 Dec 07:31 (GOLD2): a code counts only when the page prints it. The shared reader's text can carry words from inside an attribute
  // value (a quoted ">" ends its tag early; S1-Build corrects page-meta.ts and prepareText), so each code it gives is checked against the page's
  // visible text, read on the one quote-aware tag boundary (op-html.ts). A code found only inside an attribute proves, holds and refuses nothing.
  const shown = visibleText(raw).toUpperCase();
  const pcodes = [...new Set(page.codes.filter((c) => (c.kind ?? kind) === kind && btrim(c.code ?? "") !== "").map((c) => c.code.toUpperCase()))]
    .filter((c) => shown.includes(c)).sort();
  const level1 = page.headings.filter((h) => (h.level ?? 1) === 1).map((h) => h.text);
  const rawTitles = [page.title, page.title == null ? null : page.title.split(" | ")[0], ...level1].filter((h) => (h ?? "") !== "") as string[];
  const ptitles = rawTitles.map(normTitle);
  const firstHeading = [...page.headings].filter((h) => btrim(h.text ?? "") !== "").sort((a, b) => (a.level ?? 1) - (b.level ?? 1))[0]?.text ?? null;
  const title = btrim(page.title ?? "") !== "" ? page.title : firstHeading;
  // the address the link would carry
  const linkUrl = F.kind === "rebind" || F.kind === "course_url" ? (F.fixed_url ?? null) : title !== null ? F.source_url : feedAddress(F.source_url, keys["all.feed_page_template"], F.hosts);
  if (linkUrl === null) return { hold: "LINK_DATA_COPY_NO_TEMPLATE" };
  const bases = ((keys["all.official_link_bases"] as string[]) ?? []).map(String);
  const ct = normTitle(F.course.title), ccodes = F.course.codes.map((c) => btrim(c).toUpperCase());
  // S3-Build QA 21 Dec 03:27: ownership facts must name every one of the course's own codes; a code with no owner entry holds the identity before any
  // weaker basis is tried (an empty or partial owner map never proves a printed code)
  const unowned = ccodes.filter((cc) => !Object.prototype.hasOwnProperty.call(F.code_owners, cc));
  if (unowned.length) return { hold: "OWNERSHIP_FACTS_INCOMPLETE", detail: unowned.join(" ") };
  const stranger = pcodes.some((pc) => pc in F.code_owners && F.code_owners[pc] !== F.course.id);
  const owner = F.title_owners[ct] ?? null;
  let basis: string | null = null, titleHit: string | null = null;
  const matched = pcodes.filter((c) => ccodes.includes(c));
  // the printed code proves the course only when its owner is this course alone (positive unique owner match)
  if (ccodes.length > 0 && matched.length > 0 && matched.every((m) => F.code_owners[m] === F.course.id) && !stranger && bases.includes("cricos_code")) basis = "cricos_code";
  // S3-Build QA 21 Dec 06:27: a printed code whose owner the facts do not give could be another course's; it holds the identity before any weaker
  // basis (own code, title) is tried. Only a page printing no unowned code may use a weaker basis; the owned printed code above still proves it.
  else if (!stranger && unknownPrinted(pcodes, F).length) return { hold: "OWNERSHIP_FACTS_INCOMPLETE", detail: unknownPrinted(pcodes, F).join(" ") };
  else if (F.code_pattern && bases.includes("adapter_code") && !stranger && ownCode(linkUrl, F) === F.course.id) basis = "adapter_code";
  else if (ct.length >= 8 && owner === F.course.id && ptitles.includes(ct) && shownTitle(raw).includes(ct) && !stranger && bases.includes("exact_title")) { basis = "exact_title"; titleHit = rawTitles[ptitles.indexOf(ct)]; }
  else if (F.kind === "no_link" && ct.length >= 12 && owner === F.course.id && !stranger) {
    const k = ptitles.findIndex((tt) => tt !== ct && tt.includes(ct));
    if (k >= 0) { basis = "partial_title"; titleHit = rawTitles[k]; }
  }
  const refusal = pageRefusal({ hosts: F.hosts, views: F.views, international_views: F.international_views, max_codes: F.max_codes, head_chars: F.head_chars,
    domestic: list(keys, "all.domestic_view_patterns"), not_found: list(keys, "all.link_not_found_patterns"), refuse: list(keys, "all.link_refuse_url_patterns"),
    pref: list(keys, "all.course_page_preference", String(F.year)), query: list(keys, "all.link_query_allowed_patterns"),
    year: list(keys, "all.link_year_url_patterns") }, linkUrl, title ?? page.title ?? "data copy", page.text, pcodes.length, F.year);
  const quote = basis === "cricos_code" ? matched.join(" ") : basis === "adapter_code" ? pathPart(linkUrl) : basis ? (title ?? page.title) : null;
  return { hold: null, link_url: linkUrl, basis, refusal, title, quote, matched_codes: matched, title_hit: titleHit,
    page: { codes: page.codes.map((c) => ({ code: c.code, quote: c.quote })), titles: rawTitles, title: page.title } };
}
/** The page's visible words as titles compare them (QA 07:31, GOLD2): the common entities decoded, then normTitle. A title proves only when printed. */
const shownTitle = (raw: string) => normTitle(visibleText(raw).replace(/&(nbsp|amp|quot|apos|lt|gt|#39|#\d+|#x[0-9a-f]+);/gi, (m, e: string) => {
  const k = e.toLowerCase();
  if (k[0] === "#") { try { return String.fromCodePoint(k[1] === "x" ? parseInt(k.slice(2), 16) : Number(k.slice(1))) } catch { return m } }
  return ({ nbsp: " ", amp: "&", quot: "\"", apos: "'", lt: "<", gt: ">" } as Record<string, string>)[k] ?? m;
}));
/** The printed codes the ownership facts say nothing about (not one of the course's own codes and not in code_owners). */
function unknownPrinted(pcodes: string[], F: Facts): string[] {
  const own = F.course.codes.map((c) => btrim(c).toUpperCase());
  return pcodes.filter((pc) => !own.includes(pc) && !Object.prototype.hasOwnProperty.call(F.code_owners, pc));
}
/** The one course whose own course code the address path carries (coalesce(path, '') read with the university's code pattern), or null. */
function ownCode(linkUrl: string, F: Facts): string | null {
  const path = linkUrl.split("#")[0].match(/^https?:\/\/[^/?#]+(\/[^?#]*)/i)?.[1] ?? "";
  const sub = substringFrom(path, F.code_pattern ?? "");
  const ids = sub === null ? undefined : F.identifiers[sub.toUpperCase()];
  return Array.isArray(ids) && ids.length === 1 ? ids[0] : null;
}
/** A rule list as d74_link_rules_v1 builds it: blank and unusable patterns dropped ({year} filled in first for the page of record). */
const list = (keys: Record<string, unknown>, k: string, year?: string): string[] =>
  ((keys[k] as string[]) ?? []).map(String).map((x) => (year ? x.split("{year}").join(year) : x)).filter((x) => btrim(x) !== "" && re(x, "") !== null);
/** The pattern keys an operation must never read with another engine's meaning. */
export const PATTERN_KEYS = KEYS.filter((k) => k.kind === "regex_list").map((k) => k.key);

/** The prepared text of the page, as the reader returns it (the codes' own text). */
export function pageText(raw: string, F: Facts): string { return readPageText(raw, F.source_url, F.max_chars ? { max_chars: F.max_chars } : {}).text; }

// ---- the answer (op-index dispatches here) -----------------------------------------------------------------------------------------------------------
const nonEmpty = (v: unknown) => typeof v === "string" && v.trim() !== "";
const isYear = (y: unknown) => Number.isInteger(y) && (y as number) >= 1000 && (y as number) <= 9999;
const strList = (v: unknown) => Array.isArray(v) && v.every((x) => typeof x === "string");
const strMap = (v: unknown, each: (x: unknown) => boolean) => !!v && typeof v === "object" && !Array.isArray(v) && Object.values(v as object).every(each);
/**
 * Official course link identity: one stored copy, read with the shared page reader, proves (or refuses) that it is one course's official page. The answer
 * names the address the link would carry, the GOLD2 basis (or none), the page check that refuses it (or none) and the reason the two give together, with
 * the printed codes, the title or the address part that prove the basis as spans.
 */
export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (!["text/html", "text/markdown", "text/plain"].includes(type)) return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const checked = checkRequest(req);
  if ("refusal" in checked) return checked;
  const { F, keys } = checked, c = F.course;
  const raw = new TextDecoder().decode(bytes);
  const r = linkIdentity(raw, F, keys);
  return htmlAnswer(r, raw, F, c);
}
/** The request's facts and rule keys, checked as the reading needs them (missing facts, PostgreSQL-only patterns, an unknown basis are refused). */
function checkRequest(req: OpRequest): { F: Facts; keys: Record<string, unknown> } | { ok: false; refusal: string; detail?: string; key?: string } {
  const F = (req.input ?? {}) as Facts;
  const c = (F as { course?: { id?: unknown; codes?: unknown; title?: unknown } }).course;
  const missing = [
    !KINDS.includes(String(F.kind)) && "kind", !nonEmpty(F.source_url) && "source_url", !isYear(F.year) && "year",
    !(c && nonEmpty(c.id) && strList(c.codes) && typeof c.title === "string") && "course",
    !strMap(F.code_owners, (x) => x === null || typeof x === "string") && "code_owners", !strMap(F.title_owners, (x) => x === null || typeof x === "string") && "title_owners",
    !strMap(F.identifiers, strList) && "identifiers", !(F.code_pattern === null || typeof F.code_pattern === "string") && "code_pattern",
    !strList(F.hosts) && "hosts", !strList(F.views) && "views", !strList(F.international_views) && "international_views",
    !(Number.isInteger(F.max_codes) && F.max_codes >= 0) && "max_codes", !(Number.isInteger(F.head_chars) && F.head_chars >= 0) && "head_chars",
    (F.kind === "rebind" || F.kind === "course_url") && !nonEmpty(F.fixed_url) && "fixed_url"].filter(Boolean);
  if (missing.length) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: missing.join(", ") };
  const keys = req.rules.keys || {};
  for (const k of PATTERN_KEYS) if (((keys[k] as string[] | undefined) ?? []).some((p) => pgOnly(String(p)))) return { ok: false, refusal: "RULE_VALUE_INVALID", key: k, detail: "a PostgreSQL-only pattern" };
  if (F.code_pattern && pgOnly(F.code_pattern)) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "code_pattern", detail: "a PostgreSQL-only pattern" };
  const bases = (keys["all.official_link_bases"] as string[]) ?? [];
  if (bases.some((b) => !BASES.includes(String(b)))) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.official_link_bases" };
  return { F, keys };
}
function htmlAnswer(r: Identity, raw: string, F: Facts, c: Facts["course"]): Record<string, unknown> {
  if (r.hold !== null) return { ok: true, spans: [], unbacked_values: [], result: { hold: r.hold, course: c!.id, kind: F.kind, ...(r.detail ? { detail: r.detail } : {}) } };
  const spans: Span[] = [], unbacked: unknown[] = [];
  const text = pageText(raw, F);
  if (r.basis === "cricos_code") r.matched_codes.forEach((code, i) => {
    const at = text.search(new RegExp(`(?<![0-9A-Za-z])${code.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}(?![0-9A-Za-z])`, "i"));
    spans.push({ id: `code${i}`, kind: "char", stream: "lines", row: 0, start: at, end: at < 0 ? null : at + code.length, text: at < 0 ? code : text.slice(at, at + code.length) });
    if (at < 0) unbacked.push({ code, span: `code${i}` });
  });
  if (r.basis === "exact_title" || r.basis === "partial_title") {
    spans.push({ id: "title", kind: "line", stream: "headings", row: r.page.titles.indexOf(r.title_hit ?? ""), text: r.title_hit ?? "" });
    if (!r.title_hit || !r.page.titles.includes(r.title_hit)) unbacked.push({ title: r.title_hit, span: "title" });
  }
  if (r.basis === "adapter_code") {
    const path = r.quote ?? "", at = r.link_url.indexOf(path);
    spans.push({ id: "address", kind: "char", row: 0, start: at, end: at + path.length, text: path });
    if (at < 0) unbacked.push({ address: path, span: "address" });
  }
  const reason = r.refusal ?? (r.basis === null ? "IDENTITY_UNPROVED" : null);
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: null, course: c!.id, kind: F.kind, link_url: r.link_url, basis: r.basis, refusal: r.refusal, reason,
    layer4: r.basis === "partial_title", quote: r.quote, codes_on_page: r.page.codes.length, title: r.title } };
}

// ---- a PDF copy (COORD-S1 UI-25 §1 option A, inside the Untether-Core C1 approval) ----------------------------------------------------------------------
// A stored PDF is read through the one PDF prover's positioned pages (op 5's context, the page allowance; a longer document is TRUNCATED, never a partial
// read). Only the CRICOS-code basis (the code printed on the PDF's own text layer, its span the box of the item that prints it, owned by this course
// alone) and the own-code basis (the address) are read from it; exact_title and partial_title are unavailable (a PDF has no heading of record, and its
// metadata Title is not printed text, so it is never read). The no-title page check does not apply; every other page check does.
export type PdfPositioned = (bytes: Uint8Array, maxPages: number) => Promise<{ numPages: number; pages: PdfPage[] }>;
type PdfLine = { page: number; text: string; parts: { at: number; end: number; box: [number, number, number, number] }[] };
/** The printed lines of the text layer: items on one baseline (within half the item height) in left-to-right order, each item's place kept. */
export function pdfLines(pages: PdfPage[]): PdfLine[] {
  const out: PdfLine[] = [];
  for (const pg of pages) {
    const its = pg.items.filter((i) => String(i.s || "").trim()).map((i) => ({ ...i, s: String(i.s).replace(/\s+/g, " ").trim() }))
      .sort((a, b) => b.y - a.y || a.x - b.x);
    let cur: typeof its = [];
    const flush = () => {
      if (!cur.length) return;
      cur.sort((a, b) => a.x - b.x);
      let text = ""; const parts: PdfLine["parts"] = [];
      for (const it of cur) { if (text) text += " "; parts.push({ at: text.length, end: text.length + it.s.length, box: [it.x, it.y, it.x + it.w, it.y + it.h] }); text += it.s; }
      out.push({ page: pg.p, text, parts }); cur = [];
    };
    for (const it of its) { if (cur.length && Math.abs(cur[0].y - it.y) > Math.max(1, cur[0].h / 2)) flush(); cur.push(it); }  // fixed: half a line height is one baseline
    flush();
  }
  return out;
}
/** The registration codes printed on the text layer (the shared reader's default code patterns), each with the box of the items that print it. */
export function pdfCodes(lines: PdfLine[]): { code: string; page: number; box: [number, number, number, number] }[] {
  const out: { code: string; page: number; box: [number, number, number, number] }[] = [], seen = new Set<string>();
  for (const p of DEFAULT_CODES) {
    const rx = new RegExp(p.re, "g");
    for (const l of lines) for (const m of l.text.matchAll(rx)) {
      const code = String(m[1] ?? m[0]).trim(), at = m.index! + m[0].lastIndexOf(code), end = at + code.length;
      const by = l.parts.filter((x) => x.at < end && x.end > at);
      if (!code || !by.length || seen.has(code.toUpperCase())) continue;
      seen.add(code.toUpperCase());
      out.push({ code: code.toUpperCase(), page: l.page, box: [Math.min(...by.map((b) => b.box[0])), Math.min(...by.map((b) => b.box[1])), Math.max(...by.map((b) => b.box[2])), Math.max(...by.map((b) => b.box[3]))] });
    }
  }
  return out;
}
/** The answer for a stored PDF copy (op-index dispatches here with the container's PDF context). */
export async function answerPdf(req: OpRequest, bytes: Uint8Array, ctx: { maxPages: number; pdfPositioned?: PdfPositioned }): Promise<Record<string, unknown>> {
  const checked = checkRequest(req);
  if ("refusal" in checked) return checked;
  const { F, keys } = checked, c = F.course;
  if (!ctx.pdfPositioned) return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED", detail: "no PDF reader in this build" };
  if (!(ctx.maxPages >= 1)) return { ok: false, refusal: "TRUNCATED", detail: "no page allowance" };
  let doc: { numPages: number; pages: PdfPage[] };
  try { doc = await ctx.pdfPositioned(bytes, ctx.maxPages) } catch { return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED", detail: "not a readable PDF" } }
  if (doc.numPages > ctx.maxPages) return { ok: false, refusal: "TRUNCATED", detail: `pages ${doc.numPages}, allowance ${ctx.maxPages}, read ${doc.pages.length}` };
  const lines = pdfLines(doc.pages);
  // a document with no text layer prints nothing to prove (no OCR)
  if (!lines.length) return { ok: true, spans: [], unbacked_values: [], result: { hold: "NO_MATCH", detail: "no text layer", course: c.id, kind: F.kind } };
  const ccodes = c.codes.map((x) => btrim(x).toUpperCase());
  const unowned = ccodes.filter((cc) => !Object.prototype.hasOwnProperty.call(F.code_owners, cc));
  if (unowned.length) return { ok: true, spans: [], unbacked_values: [], result: { hold: "OWNERSHIP_FACTS_INCOMPLETE", detail: unowned.join(" "), course: c.id, kind: F.kind } };
  const printed = pdfCodes(lines), pcodes = [...new Set(printed.map((x) => x.code))].sort();
  // a PDF copy carries its own address (or the fixed address to rebind); it is never a data copy
  const linkUrl = F.kind === "rebind" || F.kind === "course_url" ? (F.fixed_url ?? null) : F.source_url;
  if (linkUrl === null) return { ok: true, spans: [], unbacked_values: [], result: { hold: "LINK_DATA_COPY_NO_TEMPLATE", course: c.id, kind: F.kind } };
  const bases = ((keys["all.official_link_bases"] as string[]) ?? []).map(String);
  const stranger = pcodes.some((pc) => pc in F.code_owners && F.code_owners[pc] !== c.id);
  const matched = pcodes.filter((x) => ccodes.includes(x));
  let basis: string | null = null;
  if (ccodes.length > 0 && matched.length > 0 && matched.every((m) => F.code_owners[m] === c.id) && !stranger && bases.includes("cricos_code")) basis = "cricos_code";
  // S3-Build QA 21 Dec 06:27: a printed code the ownership facts do not name holds before the address basis (only a PDF printing no code, or only
  // codes the facts name, reaches it), as for an HTML copy
  else if (!stranger && unknownPrinted(pcodes, F).length)
    return { ok: true, spans: [], unbacked_values: [], result: { hold: "OWNERSHIP_FACTS_INCOMPLETE", detail: unknownPrinted(pcodes, F).join(" "), course: c.id, kind: F.kind, copy: "pdf" } };
  else if (F.code_pattern && bases.includes("adapter_code") && !stranger && ownCode(linkUrl, F) === c.id) basis = "adapter_code";
  const text = lines.map((l) => l.text).join("\n");
  const refusal = pageRefusal({ hosts: F.hosts, views: F.views, international_views: F.international_views, max_codes: F.max_codes, head_chars: F.head_chars,
    domestic: list(keys, "all.domestic_view_patterns"), not_found: list(keys, "all.link_not_found_patterns"), refuse: list(keys, "all.link_refuse_url_patterns"),
    pref: list(keys, "all.course_page_preference", String(F.year)), query: list(keys, "all.link_query_allowed_patterns"),
    year: list(keys, "all.link_year_url_patterns") }, linkUrl, null, text, pcodes.length, F.year, { pdf: true });
  const spans: Span[] = [], unbacked: unknown[] = [];
  if (basis === "cricos_code") matched.forEach((code, i) => {
    const at = printed.find((x) => x.code === code)!, pg = doc.pages.find((x) => x.p === at.page)!;
    const back = pdfBoxText(pg, at.box);
    spans.push({ id: `code${i}`, kind: "line", stream: "lines", row: 0, page: at.page, bbox: at.box, text: code });
    if (!back.toUpperCase().includes(code)) unbacked.push({ code, span: `code${i}` });
  });
  if (basis === "adapter_code") {
    const path = pathPart(linkUrl), at = linkUrl.indexOf(path);
    spans.push({ id: "address", kind: "char", row: 0, start: at, end: at + path.length, text: path });
    if (at < 0) unbacked.push({ address: path, span: "address" });
  }
  const reason = refusal ?? (basis === null ? "IDENTITY_UNPROVED" : null);
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: null, course: c.id, kind: F.kind, link_url: linkUrl, basis, refusal, reason, layer4: false,
    quote: basis === "cricos_code" ? matched.join(" ") : basis === "adapter_code" ? pathPart(linkUrl) : null, codes_on_page: printed.length, title: null, copy: "pdf" } };
}
