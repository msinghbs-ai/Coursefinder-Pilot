// CF-247 s2311 Deadline-ReadInContainer (COORD-S1 releases 494 section 2 and 498): what one page prints about closing dates, read with the page's normal reading (fields_v1).
// Where a university has one of the reader rules intakes.term_row_layout, intakes.course_section_layout or intakes.central_term_layout ("role=value" lines), its page's prepared text
// (page_text_v1) is read once with them: the term rows, the course's own dated sections, and the central key-dates blocks or tables. Only what is printed comes back: each row's term, its
// date as printed, the quote, the line and the place (at: start and end, counted in characters, not UTF-16 units). No date is worked out, no intake, course, year or start is asked:
// the database compares the signed rows with those. So no month name is needed here, and one reading serves every intake of the page.
// The reading rules are today's: security.term_rows_read_v1 (through op-term-row-deadline, for every year at once), the reading part of course_section_term_proof_v1, and of
// central_term_dates_v1 with central_term_relative_dates_v1. No word, term, heading, date or year of any university is written here.
import { readerLayout } from "./op-term-date-join.ts";
import { readRows } from "./op-term-row-deadline.ts";

type At = { quote: string; line: number; at: [number, number] };
export type TermRows = { hold: string; quote?: string } | { hold: null; marker_note: boolean; rows: (At & { term: string; close: string; year?: string; start?: string; note?: string | null })[] };
export type Section = { problem: string } | (At & { code: At | null; rows: ({ unknown: true } | (At & { term: string; date: string }))[] });
export type Block = At & { term: string; year: string | null; rows: (At & { is: "deadline" | "start"; date: string })[] };
export type Central = { ended: boolean; blocks: Block[] } | {
  ended: boolean; audience: At | null;
  headings: (At & { year: string; starts: (At & { term: string; date: string })[] })[];
  closes: (At & { entry: number; term: string; date: string; offset: number })[];
};
export type ClosingRows = { rule: Record<string, unknown>; problem?: string; term_rows?: TermRows; sections?: Section[]; central?: Central };

const btrim = (s: string) => s.replace(/^ +| +$/g, "");       // btrim(x): spaces only
const ws = (s: string) => s.replace(/[ \t\n\r\f\v]+/g, " ");  // regexp_replace(x, '\s+', ' ', 'g')
const norm = (s: unknown) => ws(btrim(String(s ?? ""))).toLowerCase();
const lower = (s: unknown) => btrim(String(s ?? "")).toLowerCase();
const list = (x: unknown): string[] => (Array.isArray(x) ? x.map(String) : []);
const MAX_ROWS = 400, MAX_CHARS = 60000;  // fixed: output bounds; a page beyond them is named, not cut

/** The page's lines, each trimmed of spaces, with its place in the text counted in characters. */
function pageLines(text: string): { ln: string[]; at: (i: number) => At } {
  const raw: string[] = [], from: number[] = [];
  let u = 0;
  const parts = text.split(/(\r?\n)/);
  for (let k = 0; k < parts.length; k += 2) { raw.push(parts[k]); from.push(u); u += parts[k].length + (parts[k + 1]?.length ?? 0); }
  const astral: number[] = [];  // characters that take two UTF-16 units
  for (let i = 0; i < text.length; i++) { const c = text.charCodeAt(i); if (c >= 0xd800 && c < 0xdc00 && i + 1 < text.length) { astral.push(i); i++; } }
  const chars = (i: number) => { let lo = 0, hi = astral.length; while (lo < hi) { const m = (lo + hi) >> 1; if (astral[m] < i) lo = m + 1; else hi = m; } return i - lo; };
  const ln = raw.map(btrim);
  return { ln, at: (i) => { const s = from[i] + raw[i].match(/^ */)![0].length; return { quote: ln[i], line: i + 1, at: [chars(s), chars(s + ln[i].length)] }; } };
}
type Page = ReturnType<typeof pageLines>;

function termRows(text: string, layout: unknown, P: Page): TermRows {
  // every year's rows: the year is a printed cell of the row, so the layout is read with no year asked and the database keeps the intake's own year
  const r = readRows(text, layout, [], null, true);
  if (r.hold !== null) return r;
  return { hold: null, marker_note: r.marker_note, rows: r.rows.map((x) => ({ ...x, at: P.at(x.line - 1).at })) };
}

function sections(P: Page, layout: unknown): Section[] {
  const L = readerLayout(layout), { ln, at } = P, [open, close, id, tab] = ["open", "close", "identity", "table"].map((k) => norm(L[k]));
  if (!open || !close || !id || !tab) return [];
  const cl = ln.map((x) => ws(x).toLowerCase()), st: number[] = [], out: Section[] = [];
  cl.forEach((l, i) => { if (l.startsWith(open)) st.push(i); });
  const deny = list(L.deny).map(norm), stop = list(L.stop).map(norm), terms = list(L.terms), seps = list(L.separators), termFirst = L.row_order === "term_date";
  for (let k = 0; k < st.length; k++) {
    const s = st[k], next = st[k + 1] ?? ln.length;
    let e = -1;
    for (let i = s + 1; i < next; i++) if (cl[i].startsWith(close)) { e = i; break; }
    if (e < 0) {
      if (k > 0 && !cl.some((l, i) => i > s && (l.startsWith(id) || l.startsWith(tab)))) continue;
      out.push({ problem: "missing_boundary" }); break;
    }
    const card = cl.slice(s, e);
    if (card.some((l) => deny.some((d) => l.includes(d)))) { out.push({ problem: "contradiction" }); continue; }
    const ids: number[] = [], tabs: number[] = [];
    card.forEach((l, i) => { if (l === id) ids.push(i); if (l.startsWith(tab)) tabs.push(i); });
    if (ids.length !== 1 || tabs.length !== 1 || tabs[0] >= ids[0]) { out.push({ problem: "identity_or_table" }); continue; }
    const rows: Exclude<Section, { problem: string }>["rows"] = [];
    for (let i = s + tabs[0] + 1; i < s + ids[0]; i++) {
      if (stop.includes(cl[i])) break;
      if (ln[i] === "") continue;
      const sep = seps.find((x) => ln[i].includes(x)), f = sep === undefined ? [] : ln[i].split(sep).map(btrim), term = termFirst ? f[0] : f[1];
      rows.push(f.length !== 2 || !terms.includes(term) ? { unknown: true } : { ...at(i), term, date: termFirst ? f[1] : f[0] });
    }
    out.push({ ...at(s), code: s + ids[0] + 1 < e ? at(s + ids[0] + 1) : null, rows });
  }
  return out;
}

const YEAR = /^[0-9]{4}$/;
/** The year a line prints where the template says {year} ("" when the template names none), or null when the line is not that template. */
function yearIn(line: string, template: string): string | null {
  const p = template.split("{year}");
  if (p.length === 1) return line === template ? "" : null;
  const y = line.slice(p[0].length, p[0].length + 4);
  return YEAR.test(y) && line === p.join(y) ? y : null;
}

function central(P: Page, layout: unknown): Central {
  const L = readerLayout(layout), { ln, at } = P, aud = lower(L.audience_line), stops = list(L.stop).map(lower).filter(Boolean);
  const a = aud ? ln.findIndex((x) => x.toLowerCase() === aud) : -1;
  const stopAt = (from: number) => ln.findIndex((x, i) => i >= from && stops.includes(x.toLowerCase()));
  const ended = a >= 0 && stopAt(a + 1) >= 0;
  if ("relative_terms" in L) {
    const heading = String(L.start_heading ?? ""), denies = list(L.deny).map(lower).filter(Boolean);
    const out: Central = { ended, audience: a >= 0 ? at(a) : null, headings: [], closes: [] };
    if (a < 0 || !heading.includes("{year}")) return out;
    const entries = list(L.relative_terms).map((e) => { const [c, s] = e.split("|").map(btrim); return { close: c, start: s || c }; });
    const seen = new Set<string>();
    ln.forEach((x, h) => {
      const year = yearIn(x, heading);
      if (!year || seen.has(year)) return;  // the first heading of each year, as today
      seen.add(year);
      const starts: { quote: string; line: number; at: [number, number]; term: string; date: string }[] = [], terms = [...new Set(entries.filter((e) => e.close).map((e) => e.start))];
      for (let i = h + 1; i < ln.length && !ln[i].startsWith("#"); i++) for (const t of terms) if (ln[i].startsWith(t + " ")) starts.push({ ...at(i), term: t, date: btrim(ln[i].slice(t.length + 1)) });
      out.headings.push({ ...at(h), year, starts });
    });
    const end = stopAt(a + 1), offsets = list(L.relative_offsets).map((o) => o.split("|").map(btrim)).filter((o) => o[0] && /^-?[0-9]+$/.test(o[1] ?? ""));
    entries.forEach((e, entry) => {
      if (!e.close) return;
      for (let i = a + 1; i < (end < 0 ? ln.length : end); i++) {
        if (!ln[i].startsWith(e.close + " ") || denies.some((d) => ln[i].toLowerCase().includes(d))) continue;
        const rest = btrim(ln[i].slice(e.close.length + 1));
        for (const [ph, off] of offsets) if (rest.length > ph.length + 1 && rest.toLowerCase().endsWith(" " + ph.toLowerCase()))
          out.closes.push({ ...at(i), entry: entry + 1, term: e.start, date: btrim(rest.slice(0, rest.length - ph.length)), offset: Number(off) });
      }
    });
    return out;
  }
  const out: { ended: boolean; blocks: Block[] } = { ended, blocks: [] };
  const sep = String(L.separator ?? ""), head = String(L.block_heading ?? ""), dl = lower(L.deadline_label), sl = lower(L.start_label), dateFirst = L.line_order === "date_label";
  if (!sep || !dl || !sl || !head.includes("{term}") || !["date_label", "label_date"].includes(String(L.line_order)) || (aud && a < 0)) return out;
  const from = aud ? a + 1 : 0, stop = stopAt(from), n = stop < 0 ? ln.length : stop, terms = list(L.terms);
  const hit = (i: number) => { for (const t of terms) { const y = yearIn(ln[i], head.split("{term}").join(t)); if (y !== null) return { t, y }; } return null; };
  const years = new Set<string>();
  for (let i = from; i < n; i++) { const h = hit(i); if (h) years.add(h.y); }
  // each printed year is read on its own, as today's reading is asked one year at a time: a line of another year's block never ends or opens this year's
  for (const y of years) for (let i = from; i < n;) {
    const h = hit(i);
    if (!h || h.y !== y) { i++; continue; }
    const b: Block = { ...at(i), term: h.t, year: y || null, rows: [] };
    for (i++; i < n && ln[i].includes(sep); i++) {
      const f = ln[i].split(sep).map(btrim);
      if (f.length !== 2) continue;
      const label = (dateFirst ? f[1] : f[0]).toLowerCase(), date = dateFirst ? f[0] : f[1];
      if (label === dl || label === sl) b.rows.push({ ...at(i), is: label === dl ? "deadline" : "start", date });
    }
    out.blocks.push(b);
  }
  return out;
}

/** What the page prints under the university's closing-date layouts, or null when it has none (the reading is then exactly as before). */
export function closingRows(text: string, rule: unknown): ClosingRows | null {
  if (!rule || typeof rule !== "object" || Array.isArray(rule)) return null;
  const R = rule as Record<string, unknown>, has = (k: string) => Array.isArray(R[k]) && (R[k] as unknown[]).length > 0;
  if (!["term_row_layout", "course_section_layout", "central_term_layout"].some(has)) return null;
  const P = pageLines(text), out: ClosingRows = { rule: R };
  if (has("term_row_layout")) out.term_rows = termRows(text, R.term_row_layout, P);
  if (has("course_section_layout")) out.sections = sections(P, R.course_section_layout);
  if (has("central_term_layout")) out.central = central(P, R.central_term_layout);
  const { rule: _r, ...read } = out;
  if ((JSON.stringify(read).match(/"at":/g) ?? []).length > MAX_ROWS || JSON.stringify(read).length > MAX_CHARS) return { rule: R, problem: "TOO_LARGE" };
  return out;
}
