// Untether-Core C1 operation: central deadline join (COORD-S1 UI-10 order 2; UNTETHER-01 phase 3). The container reading of today's
// security.d74_deadline_central_proofs_v1 (CF-247 s2014/s2016/s2018/s2060): one university's central key-dates page, its own stored text, read with
// the university's central layout (intakes.central_term_layout, "role=value" lines) and its printed date formats (intakes.date_formats), for one
// intake year. It returns every term the page dates (its start and its closing date, with the lines that print them) and, when an intake's terms and
// calendar start are given, the one closing date the page gives for exactly those terms, or the hold.
// It is security.central_term_dates_v1 (live md5 f63cf959…) and security.central_term_relative_dates_v1 (8f6bcc01…) read in the container, with
// reader_layout_v1 and config_date_v1 as op-term-date-join ports them, and the join the database function makes (one dated row per term, one deadline).
// The course's own section proof is operation term_date_join on the course page; the gates that are not reading (the page addresses, its own host, the
// hashes, a domestic view, the binding, exclude_title and include_level on the course's own title and level, a deadline on or after the start, a past
// deadline, a manual lock) stay with the dispatcher, exactly as the database function applies them. No university word, term, heading or date is here.
import type { KeySpec } from "./op-contract.ts";
import { configDate, readerLayout, type Names } from "./op-term-date-join.ts";

export const OP = "central_deadline_join";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = [
  { key: "intakes.central_term_layout", kind: "text_list", required: true },
  { key: "intakes.date_formats", kind: "text_list", required: true },
  { key: "all.month_names", kind: "text_list", required: true },
  { key: "all.month_abbreviations", kind: "text_list", required: true },
  { key: "all.day_ordinal_suffixes", kind: "text_list", required: false },
];

const btrim = (s: string) => s.replace(/^ +| +$/g, "");                       // btrim(x): spaces only
const lower = (s: string) => s.toLowerCase();
const left = (s: string, n: number) => (n <= 0 ? "" : s.slice(0, n));
const right = (s: string, n: number) => (n <= 0 ? "" : s.slice(-n));
const splitPart = (s: string, sep: string, k: number) => s.split(sep)[k - 1] ?? "";  // split_part(s, sep, k)

/** One dated term with the lines (1-based) that print it: the block heading or audience row, the closing date and the start. */
export type Dated = { term: string; start_date: string; deadline: string; quote: string; lines: { heading: number; deadline: number; start: number } };

/** security.central_term_dates_v1: the block layout (block_heading with {term} and {year}, line_order, separator, the deadline and start labels). */
export function centralDates(text: string | null, layout: Record<string, any>, year: number, N: Names): Dated[] {
  if (layout && "relative_terms" in layout) return relativeDates(text, layout, year, N);
  const sep: string = layout.separator ?? "", dl = typeof layout.deadline_label === "string" ? lower(btrim(layout.deadline_label)) : "";
  const sl = typeof layout.start_label === "string" ? lower(btrim(layout.start_label)) : "", bh: string = layout.block_heading ?? "", lo: string | undefined = layout.line_order;
  if (text == null || sep === "" || dl === "" || sl === "" || bh === "" || !bh.includes("{term}") || lo == null || !["date_label", "label_date"].includes(lo)
    || !Array.isArray(layout.date_formats)) return [];
  const ln = text.split(/\r?\n/).map(btrim), out: Dated[] = [];
  const terms: string[] = Array.isArray(layout.terms) ? layout.terms.map(String) : [];
  // s2265 (release 434 §1): only the configured part of the page, as the relative route: after the first audience_line (none printed: nothing is read)
  // and before the first stop line after it; with neither key the whole page
  const aud = typeof layout.audience_line === "string" ? lower(btrim(layout.audience_line)) : "";
  const stops: string[] = (Array.isArray(layout.stop) ? layout.stop : []).map((x: unknown) => lower(btrim(String(x)))).filter((x: string) => x !== "");
  let i = 1;
  if (aud !== "") { i = ln.findIndex((x) => lower(x) === aud) + 2; if (i === 1) return []; }
  const from = i, end = ln.findIndex((x, k) => k >= from - 1 && stops.includes(lower(x))), n = end < 0 ? ln.length : end;
  while (i <= n) {
    const t = terms.find((x) => ln[i - 1] === bh.split("{term}").join(x).split("{year}").join(String(year)));
    if (t === undefined) { i++; continue; }
    let d: string | null = null, s: string | null = null, dconf = false, sconf = false, q = ln[i - 1], dLine = 0, sLine = 0;
    const head = i; i++;  // a conflict is sticky (s2020)
    while (i <= n && ln[i - 1].includes(sep)) {
      const f = ln[i - 1].split(sep).map(btrim);
      if (f.length === 2) {
        const v = configDate(lo === "date_label" ? f[0] : f[1], layout.date_formats, N), lab = lower(lo === "date_label" ? f[1] : f[0]);
        if (v !== null && lab === dl) { if (d !== null || dconf) { dconf = true; d = null; } else { d = v; dLine = i; } q += " / " + ln[i - 1]; }
        else if (v !== null && lab === sl) { if (s !== null || sconf) { sconf = true; s = null; } else { s = v; sLine = i; } q += " / " + ln[i - 1]; }
      }
      i++;
    }
    if (d !== null && s !== null) out.push({ term: t, start_date: s, deadline: d, quote: q, lines: { heading: head, deadline: dLine, start: sLine } });
  }
  return out;
}

/** security.central_term_relative_dates_v1 (s2060): the audience block's closing rows (a day and month with a year offset) against the start table. */
export function relativeDates(text: string | null, layout: Record<string, any>, year: number, N: Names): Dated[] {
  const aud = typeof layout.audience_line === "string" ? btrim(layout.audience_line) : "";
  if (text == null || aud === "" || !String(layout.start_heading ?? "").includes("{year}") || !Array.isArray(layout.relative_terms)
    || !Array.isArray(layout.relative_offsets) || !Array.isArray(layout.date_formats)) return [];
  const ln = text.split(/\r?\n/).map(btrim), n = ln.length, out: Dated[] = [];
  const clean = (k: string) => (Array.isArray(layout[k]) ? layout[k].map((x: unknown) => lower(btrim(String(x)))).filter((x: string) => x !== "") : []);
  const stops: string[] = clean("stop"), denies: string[] = clean("deny");
  const a = ln.findIndex((x) => lower(x) === lower(aud)) + 1;
  const sh = String(layout.start_heading).split("{year}").join(String(year));
  const h = ln.findIndex((x) => x === sh) + 1;
  if (a === 0 || h === 0) return [];
  for (const e of layout.relative_terms.map(String)) {
    const cl = btrim(splitPart(e, "|", 1)), sl = btrim(splitPart(e, "|", 2)) || cl;
    if (cl === "") continue;
    let s: string | null = null, sq: string | null = null, sconf = false, sLine = 0;
    for (let i = h + 1; i <= n && left(ln[i - 1], 1) !== "#"; i++) {
      if (left(ln[i - 1], sl.length + 1) === sl + " ") {
        const v = configDate(btrim(ln[i - 1].slice(sl.length + 1)), layout.date_formats, N);
        if (v === null || (s !== null && s !== v)) sconf = true; else if (s === null) { s = v; sq = ln[i - 1]; sLine = i; }
      }
    }
    if (sconf || s === null || Number(s.slice(0, 4)) !== year) continue;
    let dp: string | null = null, doff: number | null = null, dq: string | null = null, dconf = false, dLine = 0;
    for (let i = a + 1; i <= n && !stops.includes(lower(ln[i - 1])); i++) {
      if (left(ln[i - 1], cl.length + 1) === cl + " " && !denies.some((d) => lower(ln[i - 1]).includes(d))) {
        const rest = btrim(ln[i - 1].slice(cl.length + 1));
        for (const o of layout.relative_offsets.map(String)) {
          const ph = btrim(splitPart(o, "|", 1)), offTxt = btrim(splitPart(o, "|", 2));
          if (ph === "" || !/^-?[0-9]+$/.test(offTxt)) continue;
          const off = Number(offTxt);
          if (rest.length > ph.length + 1 && lower(right(rest, ph.length + 1)) === " " + lower(ph)) {
            const part = btrim(left(rest, rest.length - ph.length));
            if (dp !== null && (dp !== part || doff !== off)) dconf = true;
            else if (dp === null) { dp = part; doff = off; dq = ln[i - 1]; dLine = i; }
          }
        }
      }
    }
    if (dconf || dp === null) continue;
    const v = configDate(dp + " " + String(Number(s.slice(0, 4)) + doff!), layout.date_formats, N);
    if (v === null) continue;
    out.push({ term: sl, start_date: s, deadline: v, quote: dq + " / " + sh + " / " + sq, lines: { heading: h, deadline: dLine, start: sLine } });
  }
  return out;
}

export type Join = { hold: "CENTRAL_TERM_MISMATCH"; matched: number; deadlines: string[] } | { hold: null; deadline: string; rows: Dated[] };
/**
 * The join d74_deadline_central_proofs_v1 makes for one intake: each of its terms dated exactly once on the page with the intake's own start, and one
 * closing date across them. Anything else is CENTRAL_TERM_MISMATCH, never a guess.
 */
export function joinIntake(dated: Dated[], parts: string[], start: string): Join {
  const deadlines = [...new Set(parts.flatMap((pt) => dated.filter((c) => c.term === pt && c.start_date === start).map((c) => c.deadline)))];
  const matched = parts.filter((pt) => dated.filter((c) => c.term === pt).length === 1 && dated.some((c) => c.term === pt && c.start_date === start)).length;
  if (matched !== parts.length || deadlines.length !== 1) return { hold: "CENTRAL_TERM_MISMATCH", matched, deadlines };
  return { hold: null, deadline: deadlines[0], rows: dated.filter((c) => parts.includes(c.term) && c.start_date === start) };
}

export const layoutOf = (list: unknown, formats: unknown): Record<string, any> => ({ ...readerLayout(list), date_formats: formats });
