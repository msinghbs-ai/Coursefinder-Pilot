// Untether-Core C1 operation 4: accordion (UNTETHER-01 phase 3; COORD-S1 UI-21 order 1; AER v2 HTML_ACCORDION, Charter §1). One stored page's
// collapsible sections, read in the container: every <details>/<summary> panel (open or collapsed, nested or not) and every ARIA accordion (a
// control naming its panel with aria-controls, the panel found by its id, hidden or shown), each with its heading, its body as printed, its level and
// its parent, and spans into the stored page that re-slice to the same words. A section is matched only by its heading, read with the rule keys
// (all.section_heading_patterns, and the start / start_prefix / stop lines of aer.heading_sections): the words of a body never select a section.
// Baseline: provider-document-structure.ts (its <details> accordions, which refuse a nested panel), entry-chunks.ts (the accordion label as context) and
// policy.ts (one accordion item per test). The printed text is provider-document-structure's own reading (tags to spaces, &nbsp; and &amp;, spaces
// collapsed). No heading, word or pattern of any university is written here.
// AdmitNow-Field-AcademicEntry run 2 (s2226, COORD-S1 release 354 §1): when the rule key all.section_plain_headings names plain heading kinds (h2 to h6,
// or "bold": a paragraph whose only content is one <strong> or <b>), each such heading is a section too (kind "heading"): its block runs from the end of
// the heading to the next h1 to h6 (or bold line, when "bold" is named) of the same or a higher level, or to the end of the element that holds the
// heading, whichever comes first. The key is optional and off when absent: a page read without it gives the same answer as before, byte for byte.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { closeOf as closeTag, stripTags, tagList, type Tag } from "./op-html.ts";

export const OP = "accordion";
export const OP_VERSION = 1;
export const FIELDS = ["aer", "english", "intakes", "fees"];
export const KEYS: KeySpec[] = [
  { key: "all.section_heading_patterns", kind: "pattern_list", required: false },  // NEW: headings that select a section (C1 spec §11)
  { key: "aer.heading_sections", kind: "text_list", required: false },             // start=, start_prefix=, stop= heading lines (live key)
  { key: "all.section_plain_headings", kind: "enum_list", required: false },        // s2226: plain heading kinds read as sections (off when absent)
];
/** The registered values of all.section_plain_headings (fixed: HTML heading element names and "bold"; pipeline.reader_rule_keys.allowed). */
export const PLAIN_HEADING_KINDS = ["h2", "h3", "h4", "h5", "h6", "bold"];
/** Elements with no end tag (fixed: the HTML standard's void elements); they never open a block. */
const VOID = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]);
const HEADING_LEVEL: Record<string, number> = { h1: 1, h2: 2, h3: 3, h4: 4, h5: 5, h6: 6 };
const BOLD_LEVEL = 7;  // fixed: a bold line ranks below every h1 to h6

/** provider-document-structure.ts printed(): the words a browser shows, as today's accordion reader takes them, with each tag ending where the HTML
 *  tokeniser ends it (op-html.ts, S3-Build QA 21 Dec 07:31): words inside an attribute value are never printed text. */
export const printed = (markup: string) =>
  stripTags(markup, " ").replace(/&nbsp;|&#160;/gi, " ").replace(/&amp;/gi, "&").replace(/\s+/g, " ").trim();
/** aer-table-map.ts sectionKey(): a heading as the heading-section rules compare it. */
const sectionKey = (s: string) => s.toLowerCase().replace(/\s+/g, " ").replace(/\s*:\s*$/, "").trim();
const PG_ONLY = /\[\[:|\\[mMyY]|^\(\?[a-z]+\)|^\*\*\*/;

/** The registered grammar of aer.heading_sections (reader_rule_keys, v7.2 PR-A A1 and CF-247 s2034; security.reader_rule_check_v1): every line is
 *  "role=phrase". Sections are selected by start, start_prefix and stop; the other roles belong to the reader that proposes rows inside the block
 *  and to the per-course audience proof, and pass through unread (COORD-S1 release 157). */
export const HEADING_SECTION_ROLES = ["start", "start_prefix", "stop", "or", "and", "skip", "audience", "max_lines", "international_marker", "domestic_marker", "edition", "boundaries"];
export const HEADING_SECTION_AUDIENCES = ["international", "domestic", "all", "per_course"];
export const HEADING_SECTION_KIND = /^kind:[a-z_]+$/;
/** One line as the database reads it (security.aer_heading_section_mapping_v1: the role lower-cased and trimmed, the phrase trimmed). */
export function headingLine(x: unknown): { role: string; value: string } | null {
  const t = String(x ?? ""), i = t.indexOf("=");
  return i > 0 ? { role: t.slice(0, i).trim().toLowerCase(), value: t.slice(i + 1).trim() } : null;
}
/** Why a line is outside the registered grammar, or null: an unregistered role, an empty phrase, or a role whose registered form it breaks. */
export function headingLineProblem(x: unknown): string | null {
  const l = headingLine(x);
  if (!l) return "a line is role=phrase";
  if (!HEADING_SECTION_ROLES.includes(l.role) && !HEADING_SECTION_KIND.test(l.role)) return `the role ${l.role.slice(0, 40)} is not registered`;
  if (!l.value) return `the ${l.role} line has no phrase`;
  if (l.role === "audience" && !HEADING_SECTION_AUDIENCES.includes(l.value)) return `audience is one of ${HEADING_SECTION_AUDIENCES.join(", ")}`;
  if (l.role === "boundaries" && l.value !== "unique") return "boundaries is unique";
  if (l.role === "max_lines" && !/^[0-9]+$/.test(l.value)) return "max_lines is a number of lines";
  return null;
}

/** Comments, scripts, styles, templates and noscript blocks are blanked to spaces of the same length, so every offset is the stored page's own. */
export function masked(html: string): string {
  return html.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, (m) => " ".repeat(m.length));
}

export type Section = { id: string; kind: "details" | "aria" | "heading"; heading: string; body: string; level: number; parent: string | null; children: string[];
  head: [number, number]; bodyAt: [number, number] };

/** The elements an ARIA accordion control may be (fixed: HTML element names, not a catalogue value). */
const CONTROL_TAGS = new Set(["button", "a", "div", "span", "h1", "h2", "h3", "h4", "h5", "h6", "li", "dt"]);
/** Every start tag of a (masked) page: its lower-case name, its offset and its attributes, read on the one quote-aware tag boundary (op-html.ts). */
export function startTags(src: string): { name: string; at: number; attrs: Map<string, string> }[] {
  return tagList(src).filter((t) => !t.close && t.name !== "!").map((t) => ({ name: t.name, at: t.at, attrs: t.attrs }));
}
/**
 * The element that opens at `at` and the offset just after its matching close tag, counting nested elements of the same name, every tag read on the
 * one quote-aware tag boundary (S3-Build QA 21 Dec 07:31): a ">" inside an attribute value neither ends the opening tag nor closes the element.
 */
function closeOf(tags: Tag[], at: number): { innerStart: number; innerEnd: number; end: number } | null {
  const open = tags.find((t) => t.at === at && !t.close && t.name !== "!");
  return open ? closeTag(tags, open) : null;
}

/**
 * s2226: the plain heading sections of a (masked) page for the kinds named. A heading is an h2 to h6 of a named kind, or (with "bold") a <p> whose only
 * content, white space aside, is one <strong> or <b>. Its block ends at the first later h1 to h6, or bold line when "bold" is named, of the same or a
 * higher level, or at the close of the element that holds the heading, whichever comes first.
 */
export function plainSections(src: string, all: Tag[], kinds: string[]): { kind: "heading"; heading: string; body: string; head: [number, number]; bodyAt: [number, number] }[] {
  const want = new Set(kinds), bold = want.has("bold"), out: { kind: "heading"; heading: string; body: string; head: [number, number]; bodyAt: [number, number] }[] = [];
  // every heading on the page (h1 to h6 always, bold lines when named): [index in all, level, heading inner start, inner end, element end, selected]
  const heads: { i: number; level: number; hs: number; he: number; end: number; sel: boolean }[] = [];
  all.forEach((t, i) => {
    if (t.close || t.name === "!") return;
    if (HEADING_LEVEL[t.name]) {
      const c = closeTag(all, t);
      if (c) heads.push({ i, level: HEADING_LEVEL[t.name], hs: c.innerStart, he: c.innerEnd, end: c.end, sel: want.has(t.name) });
      return;
    }
    if (bold && t.name === "p") {
      const c = closeTag(all, t);
      if (!c) return;
      const inner = all.filter((x) => x.at >= c.innerStart && x.at < c.innerEnd);
      const first = inner[0];
      if (!first || first.close || (first.name !== "strong" && first.name !== "b") || src.slice(c.innerStart, first.at).trim() !== "") return;
      const bc = closeTag(all, first);
      if (!bc || src.slice(bc.end, c.innerEnd).trim() !== "") return;
      heads.push({ i, level: BOLD_LEVEL, hs: bc.innerStart, he: bc.innerEnd, end: c.end, sel: true });
    }
  });
  for (const h of heads) {
    if (!h.sel) continue;
    // the close of the element that holds the heading: the first close tag after it that no element opened after the heading accounts for
    let depth = 0, holder = src.length;
    for (let j = h.i + 1; j < all.length; j++) {
      const t = all[j];
      if (t.at < h.end || t.name === "!") continue;
      if (!t.close) { if (!t.self && !VOID.has(t.name)) depth++; continue; }
      if (depth > 0) { depth--; continue; }
      holder = t.at; break;
    }
    const next = heads.find((o) => o.hs > h.he && all[o.i].at >= h.end && o.level <= h.level);
    const stop = Math.min(holder, next ? all[next.i].at : src.length);
    const heading = printed(src.slice(h.hs, h.he)), body = stop > h.end ? printed(src.slice(h.end, stop)) : "";
    if (heading && body) out.push({ kind: "heading", heading, body, head: [h.hs, h.he], bodyAt: [h.end, stop] });
  }
  return out;
}

export function readSections(raw: string, plain: string[] = []): { sections: Section[]; unclosed: number; duplicate_targets: string[] } {
  const src = masked(raw), found: Omit<Section, "id" | "level" | "parent" | "children">[] = [], duplicates = new Set<string>();
  const all = tagList(src);
  let unclosed = 0;
  // <details> panels: open or collapsed alike; the summary is the first element inside
  for (const d of all.filter((t) => !t.close && t.name === "details")) {
    const c = closeOf(all, d.at);
    if (!c) { unclosed++; continue; }
    // the summary is the first tag inside, with only white space before it, and its own close tag
    const first = all.find((t) => t.at >= c.innerStart && t.at < c.innerEnd);
    if (!first || first.close || first.name !== "summary" || src.slice(c.innerStart, first.at).trim() !== "") continue;
    const sc = closeTag(all, first);
    if (!sc || sc.end > c.innerEnd) continue;
    const hs = sc.innerStart, he = sc.innerEnd;
    const bs = sc.end, be = c.innerEnd;
    const heading = printed(src.slice(hs, he)), body = printed(src.slice(bs, be));
    if (heading && body) found.push({ kind: "details", heading, body, head: [hs, he], bodyAt: [bs, be] });
  }
  // ARIA accordions: a control with aria-controls naming a panel id on the same page (a hidden panel is read as a shown one)
  // S3-Build QA 21 Dec 03:27 and 06:27: attributes are read as the HTML tokeniser reads them (startTags), so id text inside another attribute's quoted
  // value, data-id or a *-id never counts; the panel is the one element whose own id attribute carries exactly this value, case and all, quoted or
  // unquoted; two such elements are refused (held), never resolved to one of them
  const tags = startTags(src);
  for (const t of tags) {
    if (!CONTROL_TAGS.has(t.name)) continue;
    const want = t.attrs.get("aria-controls");
    if (want === undefined || want === "" || /\s/.test(want)) continue;
    const ctl = closeOf(all, t.at);
    if (!ctl) { unclosed++; continue; }
    const targets = tags.filter((x) => x.attrs.get("id") === want);
    if (targets.length > 1) { duplicates.add(want); continue; }
    const pm = targets[0];
    if (!pm) continue;
    const panel = closeOf(all, pm.at);
    if (!panel) { unclosed++; continue; }
    const heading = printed(src.slice(ctl.innerStart, ctl.innerEnd)), body = printed(src.slice(panel.innerStart, panel.innerEnd));
    if (heading && body) found.push({ kind: "aria", heading, body, head: [ctl.innerStart, ctl.innerEnd], bodyAt: [panel.innerStart, panel.innerEnd] });
  }
  if (plain.length) found.push(...plainSections(src, all, plain));
  found.sort((a, b) => a.head[0] - b.head[0] || a.kind.localeCompare(b.kind));
  const sections: Section[] = found.map((f, i) => ({ ...f, id: `sec${i}`, level: 1, parent: null, children: [] }));
  // nesting: a section whose heading sits inside another section's body is its child (the innermost such section is its parent)
  for (const s of sections) {
    const outer = sections.filter((o) => o !== s && o.bodyAt[0] <= s.head[0] && s.head[1] <= o.bodyAt[1]);
    s.level = outer.length + 1;
    const p = outer.sort((a, b) => (b.bodyAt[0] - a.bodyAt[0]) || (a.bodyAt[1] - b.bodyAt[1]))[0];
    if (p) { s.parent = p.id; p.children.push(s.id); }
  }
  return { sections, unclosed, duplicate_targets: [...duplicates].sort() };
}

/** The sections the rules select, by heading only. */
export function matchSections(sections: Section[], keys: Record<string, unknown>): string[] {
  const pats = ((keys["all.section_heading_patterns"] as string[]) ?? []).map((p) => new RegExp(p, "i"));
  const lines = ((keys["aer.heading_sections"] as string[]) ?? []).map(String);
  const role = (r: string) => lines.map(headingLine).filter((l) => l?.role === r).map((l) => sectionKey(l!.value));
  const starts = new Set(role("start")), prefixes = role("start_prefix"), stops = role("stop");
  return sections.filter((s) => {
    const k = sectionKey(s.heading);
    if (stops.some((w) => k === w || k.startsWith(w))) return false;
    return pats.some((p) => p.test(s.heading)) || starts.has(k) || prefixes.some((p) => k.startsWith(p));
  }).map((s) => s.id);
}

/** The answer (op-index dispatches here). */
export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/html") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const keys = req.rules.keys || {};
  for (const p of ((keys["all.section_heading_patterns"] as string[]) ?? [])) if (PG_ONLY.test(String(p))) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.section_heading_patterns", detail: "a PostgreSQL-only pattern" };
  const lines = (keys["aer.heading_sections"] as string[]) ?? [];
  const bad = lines.map(headingLineProblem).find((x) => x !== null);
  if (bad) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "aer.heading_sections", detail: bad };
  const plain = ((keys["all.section_plain_headings"] as string[]) ?? []).map(String);
  const odd = plain.find((k) => !PLAIN_HEADING_KINDS.includes(k));
  if (odd !== undefined) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.section_plain_headings", detail: `one of ${PLAIN_HEADING_KINDS.join(", ")}` };
  const raw = new TextDecoder().decode(bytes);
  const { sections, unclosed, duplicate_targets } = readSections(raw, [...new Set(plain)]);
  const matched = matchSections(sections, keys);
  const spans: Span[] = [], unbacked: unknown[] = [];
  const out = sections.map((s) => {
    spans.push({ id: `${s.id}h`, kind: "char", row: 0, start: s.head[0], end: s.head[1], text: s.heading });
    spans.push({ id: `${s.id}b`, kind: "char", row: 0, start: s.bodyAt[0], end: s.bodyAt[1], text: s.body });
    // the spans re-slice from the stored page to the same printed words
    const src = masked(raw);
    if (printed(src.slice(s.head[0], s.head[1])) !== s.heading || printed(src.slice(s.bodyAt[0], s.bodyAt[1])) !== s.body) unbacked.push({ section: s.id });
    return { id: s.id, kind: s.kind, heading: s.heading, heading_span: `${s.id}h`, body_text: s.body, body_span: `${s.id}b`, level: s.level, parent: s.parent, children: s.children };
  });
  return { ok: true, spans, unbacked_values: unbacked,
    result: { hold: sections.length ? null : "no_sections", sections: out, matched, unclosed, duplicate_targets, complete: unclosed === 0 && duplicate_targets.length === 0 } };
}
