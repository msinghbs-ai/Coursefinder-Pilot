// CF-247 s1590 (3 Dec 2026, S1-BrainMap-AER&SCh pilot; Platform Admin PC-20261203-PILOT-CONTAINER-FIRST and PC-20261203-CONTAINER-MAPPING-ALIGNMENT):
// the AER mapping reader for the reader container (route entry_tables_v1). An AER v2 proven-structure source (HTML_TABLE, pre-authorised by the Gate
// Upgrades charter, item 1): a provider entry page whose table the existing html-table-v1 reader does not prove, read with a MAPPING, which is data
// (pipeline.aer_table_mappings), never code. Two shapes:
//   label_by_level  one row per country (or board / international qualification), one column per study level, each cell a qualification statement
//                   ("Successful completion of Year 13 (NCEA Level 3)", "Senior Year 3 Certificate of Graduation with 80% average"): Manukau, NMIT.
//   band_ladder     one page per country (the country from the page address or a fixed code in the mapping), a column of Australian ranks and a column of
//                   the country's score for each rank ("Program Required Entrance Rank | Indicative score required"): ANU indicative entry pages.
//   heading_panels  (s1773, COORD-20261207-399) no table: inside a mapped section ("Undergraduate entry requirements"), one panel per country, its heading
//                   printed as "<Country> Entry Requirements" (an accordion or dropdown panel), each requirement line under it one row at the section's
//                   study level: Charles Sturt. A panel heading names a country only through the country index; a line is quoted exactly as printed.
// Shared processing is reused unchanged: htmlTableGrid (merged cells carried), the country index and label rules (entry-cells.ts), the cell minimum and
// qualification readers (entry-cells.ts). Each cell becomes a row in the shape the pinned entry-matrix model returns, quoted as one proven line, so every
// existing check runs on it unchanged (entry.ts entryMatrixParsed: quote on the page, grade and value in the quote, scale). Nothing is inferred that the
// cell does not print; an empty, "not applicable", "unavailable" or contact-us cell gives no row and is named. Pure functions only (no network, no AI).
import type { EntryCountryRef, EntryQualification } from "./entry.ts";
import { htmlTableGrid } from "./entry-html-table.ts";
import { entryCellCountryIndex, entryCellLabel, entryCellMinimum, entryCellQualification } from "./entry-cells.ts";

export const AER_TABLE_MAP_READER = "aer-table-map-v1";

export type AerTableMapping = {
  reader?: string; shape: "label_by_level" | "band_ladder" | "heading_panels";
  sections?: { heading_contains: string; study_level: string }[];        // heading_panels: each section heading (words it prints) and its study level
  panel_heading?: string;                                                // heading_panels: the words after the country in a panel heading ("Entry Requirements")
  table?: { index?: number; header_contains?: string[]; all?: boolean }; // which table: its position on the page, or words its header row prints; all: every match
  label_column?: number;                                                 // label_by_level: the column that names the country, board or qualification
  levels?: { header_contains: string; study_level: string }[];           // label_by_level: which columns, and the study level each one is
  country?: { from: "url_slug" | "fixed"; code?: string };               // band_ladder: the country the page is about
  band_header?: string; value_header?: string;                           // band_ladder: the rank column and the score column (words in the header)
  value_scale?: "percentage" | "points" | "aggregate" | "gpa" | "letter" | "rank" | "none";
  audience?: "international" | "domestic" | "all";
};
export type AerTableMapRead = { reader: string; answer: { rows: any[] }; text: string; dropped: { reason: string; country: string; quote: string }[];
  table: number | null; reason: string | null; stats: Record<string, number> };

const SKIP = /^(?:-|–|—|n\/?a|na|not applicable|not available|unavailable|none|nil|tba|tbc)\.?$/i;
const CONTACT = /\b(please )?contact\b|\benquire\b|\bassessed (?:on an )?individual(?:ly)?\b|\bcase[- ]by[- ]case\b/i;
const clean = (s: unknown) => String(s ?? "").replace(/\|/g, "/").replace(/\s+/g, " ").trim();
const low = (s: unknown) => String(s ?? "").toLowerCase();

// the mapping is checked before use: a mapping that does not say what it reads is refused, never guessed
export function aerTableMappingProblem(m: unknown): string | null {
  const x = m as AerTableMapping;
  if (!x || typeof x !== "object") return "no mapping";
  if (x.shape === "label_by_level") {
    if (!Array.isArray(x.levels) || !x.levels.length) return "label_by_level needs levels";
    if (x.levels.some((l) => !l || !String(l.header_contains || "").trim() || !String(l.study_level || "").trim())) return "every level needs header_contains and study_level";
    if (x.label_column != null && !(Number.isInteger(x.label_column) && x.label_column >= 0 && x.label_column < 20)) return "label_column is a column number";  // fixed: a table width bound
    return null;
  }
  if (x.shape === "band_ladder") {
    if (!x.country || !["url_slug", "fixed"].includes(x.country.from)) return "band_ladder needs country.from url_slug or fixed";
    if (x.country.from === "fixed" && !/^[A-Z]{2}$/.test(String(x.country.code || ""))) return "a fixed country is an ISO alpha-2 code";
    if (!String(x.band_header || "").trim() || !String(x.value_header || "").trim()) return "band_ladder needs band_header and value_header";
    return null;
  }
  if (x.shape === "heading_panels") {
    if (!Array.isArray(x.sections) || !x.sections.length) return "heading_panels needs sections";
    if (x.sections.some((l) => !l || !String(l.heading_contains || "").trim() || !String(l.study_level || "").trim())) return "every section needs heading_contains and study_level";
    if (!String(x.panel_heading || "").trim()) return "heading_panels needs panel_heading";
    return null;
  }
  return "shape is label_by_level, band_ladder or heading_panels";
}

// s1773 heading_panels: the page as a list of headings and the lines under them (headings h1-h6, button and summary labels; lines from p, li, div, dd)
const ENT = (s: string) => s.replace(/&amp;/gi, "&").replace(/&nbsp;|&#160;/gi, " ").replace(/&#39;|&rsquo;|&#8217;/gi, "'").replace(/&ndash;|&#8211;/gi, "–")
  .replace(/&quot;/gi, '"').replace(/&lt;/gi, "<").replace(/&gt;/gi, ">");
function headingBlocks(html: string): { kind: "h" | "l"; level: number; text: string }[] {
  const src = String(html || "").replace(/<(script|style|noscript|svg|template|nav|footer|aside|select)\b[\s\S]*?<\/\1>/gi, " ");
  const out: { kind: "h" | "l"; level: number; text: string }[] = [];
  const re = /<(h[1-6]|button|summary)\b[^>]*>([\s\S]*?)<\/\1>|<(p|li|dd|td)\b[^>]*>([\s\S]*?)<\/\3>/gi;
  for (const m of src.matchAll(re)) {
    const t = clean(ENT(String(m[2] ?? m[4] ?? "").replace(/<br\s*\/?>/gi, " ").replace(/<[^>]+>/g, " ")));
    if (!t || t.length > 1200) continue;  // fixed: a requirement line is a sentence or a short list item
    if (m[1]) out.push({ kind: "h", level: /^h[1-6]$/i.test(m[1]) ? Number(m[1].slice(1)) : 7, text: t });
    else out.push({ kind: "l", level: 0, text: t });
  }
  return out;
}

function headingPanelsRead(html: string, m: AerTableMapping, idx: Map<string, string>, quals: EntryQualification[], out: AerTableMapRead, add: (l: string) => string) {
  const blocks = headingBlocks(html), aud = m.audience || "international", suffix = low(m.panel_heading).trim();
  for (const sec of m.sections!) {
    const start = blocks.findIndex((b) => b.kind === "h" && low(b.text).includes(low(sec.heading_contains)));
    if (start < 0) { out.dropped.push({ reason: "section_not_found", country: "", quote: sec.heading_contains }); continue }
    const secLevel = blocks[start].level;
    let label = "", lab: any = null, heading = "", lines = 0;
    const closePanel = () => { if (label && lab && lab.kind !== "unknown" && lines === 0) out.dropped.push({ reason: "panel_without_lines", country: label, quote: heading }) };
    for (let i = start + 1; i < blocks.length; i++) {
      const b = blocks[i];
      if (b.kind === "h" && b.level <= secLevel && b.level <= 6) break;  // the next section of the same or higher rank ends this one
      if (b.kind === "h") {
        const t = low(b.text);
        closePanel();
        if (t.endsWith(" " + suffix)) {
          heading = b.text; label = clean(b.text.slice(0, b.text.length - suffix.length)); lines = 0;
          lab = entryCellLabel(label, idx, quals);
          if (lab.kind === "unknown") { out.dropped.push({ reason: "unknown_country", country: label, quote: heading }); out.stats.unknown_label = (out.stats.unknown_label || 0) + 1 }
        } else { label = ""; lab = null; heading = "" }
        continue;
      }
      if (!label || !lab || lab.kind === "unknown") continue;
      const cell = b.text;
      if (SKIP.test(cell)) continue;
      lines++;
      const line = add(cell);
      if (CONTACT.test(cell)) { out.dropped.push({ reason: "no_minimum_published", country: label, quote: line.slice(0, 300) }); continue }
      const min = entryCellMinimum(cell);
      out.answer.rows.push({
        country_code: lab.country ?? "", country_name: lab.kind === "qualification" ? "" : label, study_level: sec.study_level,
        qualification_name: lab.kind === "qualification" ? label : entryCellQualification(cell).slice(0, 200),
        min_grade: (min?.grade ?? cell).slice(0, 200), min_value: min?.value ?? null, grade_scale: min ? min.scale : "none",
        benchmark_band: null, course_name: null, confidence: 0.9,  // fixed: as for the other shapes
        conditions: { reader: AER_TABLE_MAP_READER, audience: aud, section: sec.heading_contains, panel: heading,
                      ...(lab.kind === "qualification" && lab.qualification ? { qualification_code: lab.qualification } : {}) },
        quote: line.slice(0, 300) });
    }
    closePanel();
  }
}

function pickTables(html: string, m: AerTableMapping): { index: number; grid: string[][]; th: boolean[] }[] {
  const tables = String(html || "").match(/<table\b[\s\S]*?<\/table>/gi) || [];
  const want = (m.table?.header_contains || []).map(low).filter(Boolean), out: { index: number; grid: string[][]; th: boolean[] }[] = [];
  for (let i = 0; i < tables.length; i++) {
    if (m.table?.index != null && m.table.index !== i) continue;
    const g = htmlTableGrid(tables[i]);
    if (!g.grid.length) continue;
    const head = low(g.grid.slice(0, 2).flat().join(" "));
    if (want.every((w) => head.includes(w))) { out.push({ index: i, ...g }); if (!m.table?.all) break }
  }
  return out;
}

// the header row: the first row whose cells name every mapped column (label_by_level) or both mapped columns (band_ladder)
function headerRow(grid: string[][], need: string[]): number {
  for (let r = 0; r < Math.min(grid.length, 4); r++) {  // fixed: a header is in the first rows of a table
    const cells = grid[r].map(low);
    if (need.every((n) => cells.some((c) => c.includes(low(n))))) return r;
  }
  return -1;
}

// the country a band-ladder page is about, from the last part of its address ("indicative-entry-requirement/bosnia-herzegovina-secondary-school-leaving-certificate")
export function aerCountryFromSlug(url: string, idx: Map<string, string>): string | null {
  let last = ""; try { last = decodeURIComponent(new URL(url).pathname.replace(/\/+$/, "").split("/").pop() || "") } catch { return null }
  const w = low(last).replace(/[^a-z0-9]+/g, " ").trim().split(" ");
  // an address drops "and" and "the" ("bosnia-herzegovina" for Bosnia and Herzegovina): the index is compared without them too
  const bare = new Map<string, string>();
  for (const [k, v] of idx) { const b = k.split(" ").filter((x) => x !== "and" && x !== "the").join(" "); if (b && !bare.has(b)) bare.set(b, v) }
  // the longest leading run of words that names one country ("united arab emirates", "hong kong", "bosnia herzegovina")
  for (let n = Math.min(4, w.length); n >= 1; n--) {  // fixed: a country name is at most four words
    const k = w.slice(0, n).join(" ");
    if (idx.has(k)) return idx.get(k)!;
    if (bare.has(k)) return bare.get(k)!;
  }
  return null;
}

export function aerTableMapRead(html: string, url: string, m: AerTableMapping, refs: EntryCountryRef[], quals: EntryQualification[] = [],
                                aliases: Record<string, string> = {}): AerTableMapRead {
  const out: AerTableMapRead = { reader: AER_TABLE_MAP_READER, answer: { rows: [] }, text: "", dropped: [], table: null, reason: null, stats: {} };
  const problem = aerTableMappingProblem(m);
  if (problem) { out.reason = `mapping refused: ${problem}`; return out }
  if (m.shape === "heading_panels") {
    const idx0 = entryCellCountryIndex(refs, aliases), lines0: string[] = [];
    headingPanelsRead(html, m, idx0, quals, out, (line: string) => { lines0.push(line); return line });
    out.text = lines0.join("\n");
    out.stats.rows = out.answer.rows.length; out.stats.dropped = out.dropped.length; out.stats.lines = lines0.length;
    if (!out.answer.rows.length) out.reason = out.reason || "the mapped panels gave no row";
    return out;
  }
  const ts = pickTables(html, m);
  if (!ts.length) { out.reason = "no table matches the mapping"; return out }
  out.table = ts[0].index; out.stats.tables = ts.length;
  const idx = entryCellCountryIndex(refs, aliases), lines: string[] = [], aud = m.audience || "international";
  const add = (line: string) => { lines.push(line); return line };
  for (const t of ts) {
  if (m.shape === "label_by_level") {
    const hr = headerRow(t.grid, m.levels!.map((l) => l.header_contains));
    if (hr < 0) { out.reason = "the header row does not name every mapped level"; continue }
    const head = t.grid[hr], lc = m.label_column ?? 0, labelHead = clean(head[lc]) || "Country";
    const cols = m.levels!.map((l) => ({ ...l, col: head.findIndex((c, j) => j !== lc && low(c).includes(low(l.header_contains))) }));
    if (cols.some((c) => c.col < 0)) { out.reason = "a mapped level has no column"; continue }
    for (let r = hr + 1; r < t.grid.length; r++) {
      const row = t.grid[r], label = clean(row[lc]);
      if (!label || row.every((c, j) => j === lc || !clean(c))) continue;
      const lab = entryCellLabel(label, idx, quals);
      if (lab.kind === "unknown") { out.dropped.push({ reason: "unknown_country", country: label, quote: label }); out.stats.unknown_label = (out.stats.unknown_label || 0) + 1; continue }
      for (const c of cols) {
        const cell = clean(row[c.col]), colHead = clean(head[c.col]);
        if (!cell || SKIP.test(cell)) { out.stats.empty = (out.stats.empty || 0) + 1; continue }
        const line = add(`${labelHead}: ${label} | ${colHead}: ${cell}`);
        if (CONTACT.test(cell)) { out.dropped.push({ reason: "no_minimum_published", country: label, quote: line.slice(0, 300) }); continue }
        const min = entryCellMinimum(cell);
        out.answer.rows.push({
          country_code: lab.country ?? "", country_name: lab.kind === "qualification" ? "" : label, study_level: c.study_level,
          qualification_name: lab.kind === "qualification" ? label : entryCellQualification(cell).slice(0, 200),
          min_grade: (min?.grade ?? cell).slice(0, 200), min_value: min?.value ?? null, grade_scale: min ? min.scale : "none",
          benchmark_band: null, course_name: null, confidence: 0.9,  // fixed: a mapped, proven cell is read as printed (the database's own floor still applies)
          conditions: { reader: AER_TABLE_MAP_READER, audience: aud, table: t.index, column: colHead, ...(lab.kind === "qualification" && lab.qualification ? { qualification_code: lab.qualification } : {}) },
          quote: line.slice(0, 300) });
      }
    }
  } else {
    const hr = headerRow(t.grid, [m.band_header!, m.value_header!]);
    if (hr < 0) { out.reason = "the header row does not name the rank and score columns"; continue }
    const head = t.grid[hr], bc = head.findIndex((c) => low(c).includes(low(m.band_header))), vc = head.findIndex((c, j) => j !== bc && low(c).includes(low(m.value_header)));
    if (bc < 0 || vc < 0) { out.reason = "the rank or score column is missing"; continue }
    const cc = m.country!.from === "fixed" ? String(m.country!.code) : aerCountryFromSlug(url, idx);
    if (!cc) { out.reason = "the page address names no country"; return out }
    const qual = clean(((html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i) || [])[1] || "").replace(/<[^>]+>/g, " ").replace(/&amp;/gi, "&").replace(/&nbsp;|&#160;/gi, " "));
    for (let r = hr + 1; r < t.grid.length; r++) {
      const band = clean(t.grid[r][bc]), val = clean(t.grid[r][vc]);
      if (!band || !val) continue;
      const line = add(`${clean(head[bc])}: ${band} | ${clean(head[vc])}: ${val}`);
      if (SKIP.test(val)) { out.dropped.push({ reason: "no_minimum_published", country: cc, quote: line }); continue }
      const one = /^\d{1,3}(?:\.\d{1,2})?$/.test(val), range = /^\d{1,3}(?:\.\d{1,2})?\s*[-–]\s*\d{1,3}(?:\.\d{1,2})?$/.test(val);
      if (!one && !range) { out.dropped.push({ reason: "unreadable_minimum", country: cc, quote: line }); continue }
      out.answer.rows.push({
        country_code: cc, country_name: "", study_level: "Bachelor", qualification_name: qual.slice(0, 200) || "",
        min_grade: val, min_value: one ? Number(val) : null, grade_scale: m.value_scale || "points",
        benchmark_band: band, course_name: null, confidence: 0.9,  // fixed: as above
        conditions: { reader: AER_TABLE_MAP_READER, audience: aud, table: t.index, band_column: clean(head[bc]), ...(range ? { range: val } : {}) },
        quote: line.slice(0, 300) });
    }
  }
  }
  out.text = lines.join("\n");
  out.stats.rows = out.answer.rows.length; out.stats.dropped = out.dropped.length; out.stats.lines = lines.length;
  if (!out.answer.rows.length) out.reason = out.reason || "the mapped table gave no row";
  return out;
}

// the read's own completeness: every mapped cell gave a row or a named drop the gate accepts (no_minimum_published); anything else is incomplete
export function aerTableMapCompleteness(r: AerTableMapRead): { status: "complete" | "incomplete"; basis: string; expected: number; matched: number; reason: string | null } {
  const lost = r.dropped.filter((d) => d.reason !== "no_minimum_published" && d.reason !== "panel_without_lines");
  const expected = r.answer.rows.length + r.dropped.length;
  return { status: lost.length || !r.answer.rows.length ? "incomplete" : "complete", basis: AER_TABLE_MAP_READER, expected, matched: r.answer.rows.length,
           reason: lost.length ? `${lost.length} mapped cell(s) gave no row: ${[...new Set(lost.map((d) => d.reason))].join(", ")}` : (r.answer.rows.length ? null : r.reason) };
}
