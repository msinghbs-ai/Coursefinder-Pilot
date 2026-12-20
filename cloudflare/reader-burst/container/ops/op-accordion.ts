// Untether-Core C1 operation 4: accordion (UNTETHER-01 phase 3; COORD-S1 UI-21 order 1; AER v2 HTML_ACCORDION, Charter §1). One stored page's
// collapsible sections, read in the container: every <details>/<summary> panel (open or collapsed, nested or not) and every ARIA accordion (a
// control naming its panel with aria-controls, the panel found by its id, hidden or shown), each with its heading, its body as printed, its level and
// its parent, and spans into the stored page that re-slice to the same words. A section is matched only by its heading, read with the rule keys
// (all.section_heading_patterns, and the start / start_prefix / stop lines of aer.heading_sections): the words of a body never select a section.
// Baseline: provider-document-structure.ts (its <details> accordions, which refuse a nested panel), entry-chunks.ts (the accordion label as context) and
// policy.ts (one accordion item per test). The printed text is provider-document-structure's own reading (tags to spaces, &nbsp; and &amp;, spaces
// collapsed). No heading, word or pattern of any university is written here.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";

export const OP = "accordion";
export const OP_VERSION = 1;
export const FIELDS = ["aer", "english", "intakes", "fees"];
export const KEYS: KeySpec[] = [
  { key: "all.section_heading_patterns", kind: "pattern_list", required: false },  // NEW: headings that select a section (C1 spec §11)
  { key: "aer.heading_sections", kind: "text_list", required: false },             // start=, start_prefix=, stop= heading lines (live key)
];

/** provider-document-structure.ts printed(): the words a browser shows, as today's accordion reader takes them. */
export const printed = (markup: string) =>
  markup.replace(/<[^>]+>/g, " ").replace(/&nbsp;|&#160;/gi, " ").replace(/&amp;/gi, "&").replace(/\s+/g, " ").trim();
/** aer-table-map.ts sectionKey(): a heading as the heading-section rules compare it. */
const sectionKey = (s: string) => s.toLowerCase().replace(/\s+/g, " ").replace(/\s*:\s*$/, "").trim();
const PG_ONLY = /\[\[:|\\[mMyY]|^\(\?[a-z]+\)|^\*\*\*/;

/** Comments, scripts, styles, templates and noscript blocks are blanked to spaces of the same length, so every offset is the stored page's own. */
export function masked(html: string): string {
  return html.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, (m) => " ".repeat(m.length));
}

export type Section = { id: string; kind: "details" | "aria"; heading: string; body: string; level: number; parent: string | null; children: string[];
  head: [number, number]; bodyAt: [number, number] };

/** The elements an ARIA accordion control may be (fixed: HTML element names, not a catalogue value). */
const CONTROL_TAGS = new Set(["button", "a", "div", "span", "h1", "h2", "h3", "h4", "h5", "h6", "li", "dt"]);
// one start tag as the HTML tokeniser reads it: its name, then attributes, each a name alone or with a double-quoted, single-quoted or unquoted value
const START_TAG = /<([A-Za-z][A-Za-z0-9-]*)((?:\s+[^\s"'>\/=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)*)\s*\/?>/g;
const ATTR = /([^\s"'>\/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
/** An element's own attributes by lower-case name (the first of a repeated name wins, as in HTML); text inside a quoted value is never an attribute. */
export function tagAttrs(attrText: string): Map<string, string> {
  const out = new Map<string, string>();
  for (const m of attrText.matchAll(ATTR)) { const k = m[1].toLowerCase(); if (!out.has(k)) out.set(k, m[2] ?? m[3] ?? m[4] ?? ""); }
  return out;
}
/** Every start tag of a (masked) page: its lower-case name, its offset and its attributes. */
export function startTags(src: string): { name: string; at: number; attrs: Map<string, string> }[] {
  return [...src.matchAll(START_TAG)].map((m) => ({ name: m[1].toLowerCase(), at: m.index!, attrs: tagAttrs(m[2] ?? "") }));
}
/** The element that opens at `at` (its tag name given) and the offset just after its matching close tag, counting nested elements of the same name. */
function closeOf(src: string, at: number, tag: string): { innerStart: number; innerEnd: number; end: number } | null {
  const open = src.slice(at).match(/^<[^>]*>/);
  if (!open) return null;
  const re = new RegExp(`<(/?)${tag}\\b[^>]*>`, "gi");
  re.lastIndex = at + open[0].length;
  let depth = 1;
  for (let m = re.exec(src); m; m = re.exec(src)) {
    if (m[0].endsWith("/>")) continue;
    depth += m[1] ? -1 : 1;
    if (depth === 0) return { innerStart: at + open[0].length, innerEnd: m.index, end: m.index + m[0].length };
  }
  return null;
}

export function readSections(raw: string): { sections: Section[]; unclosed: number; duplicate_targets: string[] } {
  const src = masked(raw), found: Omit<Section, "id" | "level" | "parent" | "children">[] = [], duplicates = new Set<string>();
  let unclosed = 0;
  // <details> panels: open or collapsed alike; the summary is the first element inside
  for (const m of src.matchAll(/<details\b[^>]*>/gi)) {
    const c = closeOf(src, m.index!, "details");
    if (!c) { unclosed++; continue; }
    const s = src.slice(c.innerStart, c.innerEnd).match(/^\s*<summary\b[^>]*>([\s\S]*?)<\/summary\s*>/i);
    if (!s) continue;
    const hs = c.innerStart + s[0].indexOf(s[1], s[0].indexOf(">") + 1), he = hs + s[1].length;
    const bs = c.innerStart + s[0].length, be = c.innerEnd;
    const heading = printed(s[1]), body = printed(src.slice(bs, be));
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
    const ctl = closeOf(src, t.at, t.name);
    if (!ctl) { unclosed++; continue; }
    const targets = tags.filter((x) => x.attrs.get("id") === want);
    if (targets.length > 1) { duplicates.add(want); continue; }
    const pm = targets[0];
    if (!pm) continue;
    const panel = closeOf(src, pm.at, pm.name);
    if (!panel) { unclosed++; continue; }
    const heading = printed(src.slice(ctl.innerStart, ctl.innerEnd)), body = printed(src.slice(panel.innerStart, panel.innerEnd));
    if (heading && body) found.push({ kind: "aria", heading, body, head: [ctl.innerStart, ctl.innerEnd], bodyAt: [panel.innerStart, panel.innerEnd] });
  }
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
  const role = (r: string) => lines.filter((x) => x.startsWith(r + "=")).map((x) => sectionKey(x.slice(r.length + 1)));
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
  if (lines.some((x) => !/^(start|start_prefix|stop)=\S/.test(String(x)))) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "aer.heading_sections", detail: "each line is start=, start_prefix= or stop=" };
  const raw = new TextDecoder().decode(bytes);
  const { sections, unclosed, duplicate_targets } = readSections(raw);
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
