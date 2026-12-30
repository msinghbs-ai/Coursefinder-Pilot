// Untether-Core C1 operation: term-row deadline (COORD-S1 UI-10 order 2; UNTETHER-01 phase 3). The container reading of today's
// security.d74_deadline_term_row_proofs_v1 (CF-247 s2023): one course page's own stored text, read with the university's term-row template
// (intakes.term_row_layout, "role=value" lines) and its printed date formats (intakes.date_formats), for the intake terms asked for, the intake year
// and the intake's own calendar start. It returns the closing date printed for exactly those terms, each row with its line, or one hold.
// It is security.term_row_layout_v1 (live md5 b842b15f…), term_row_layout_problem_v1 (6b7336d7…), term_row_template_v1 (c9e4653f…),
// term_rows_read_v1 (651104774…) and term_rows_select_v1 (0699d278…) read in the container, with config_date_v1 as op-term-date-join ports it.
// The gates that are not reading stay with the dispatcher, exactly as the database function applies them after the reading: the stored copy's hash,
// a domestic view, the official binding, a deadline on or after the start, a past deadline, a manual lock and the authorised scope. Month names are
// configuration (all.month_names, all.month_abbreviations, all.day_ordinal_suffixes); no word, term, heading or date of any university is written here.
import type { KeySpec } from "./op-contract.ts";
import { configDate, type Names } from "./op-term-date-join.ts";

export const OP = "term_row_deadline";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = [
  { key: "intakes.term_row_layout", kind: "text_list", required: true },
  { key: "intakes.date_formats", kind: "text_list", required: true },
  { key: "all.month_names", kind: "text_list", required: true },
  { key: "all.month_abbreviations", kind: "text_list", required: true },
  { key: "all.day_ordinal_suffixes", kind: "text_list", required: false },
];

// ---- PostgreSQL text handling, as the database functions do it -----------------------------------------------------------------------------------
const btrim = (s: string) => s.replace(/^ +| +$/g, "");                       // btrim(x): spaces only
const ws = (s: string) => s.replace(/[ \t\n\r\f\v]+/g, " ");                  // regexp_replace(x, '\s+', ' ', 'g')
const norm = (s: string) => ws(btrim(s)).toLowerCase();                       // lower(regexp_replace(btrim(x), '\s+', ' ', 'g'))
const right = (s: string, n: number) => (n <= 0 ? "" : s.slice(-n));          // right(s, n): the whole string when n exceeds its length
const left = (s: string, n: number) => (n <= 0 ? "" : s.slice(0, n));

const SINGLE = ["row", "scope", "marker", "marker_note", "start", "label_split"];
const LIST: Record<string, string> = { term: "terms", non_target: "nonTarget", exclude: "excludes" };
export type Layout = { row?: string; scope?: string; marker?: string; marker_note?: string; start?: string; label_split?: string; terms?: string[]; nonTarget?: string[]; excludes?: string[] };
/** security.term_row_layout_v1: single roles keep their first value; list roles keep every value in order (values trimmed of spaces). */
export function termRowLayout(list: unknown): Layout {
  const out: Record<string, unknown> = {};
  for (const x of Array.isArray(list) ? list.map(String) : []) {
    const at = x.indexOf("=");
    if (at < 1) continue;                                                      // strpos(x, '=') > 1
    const r = btrim(x.slice(0, at)), v = btrim(x.slice(at + 1));
    if (SINGLE.includes(r)) { if (!(r in out)) out[r] = v; }
    else if (r in LIST) ((out[LIST[r]] ||= []) as string[]).push(v);
  }
  return out as Layout;
}

/** security.term_row_template_v1: the row template as an anchored regular expression with its placeholders in order; null when it is not usable. */
export function rowTemplate(row: string | undefined): { rx: string; names: string[] } | null {
  let rest = row ?? "", rx = "^";
  const names: string[] = [];
  if (btrim(rest) === "") return null;
  for (;;) {
    const m = rest.match(/\{(term|year|close|start|note)\}/);
    let lit: string, pos = -1;
    if (!m) lit = rest; else { pos = rest.indexOf("{" + m[1] + "}"); lit = rest.slice(0, pos); }
    lit = lit.replace(/([.^$*+?()[\]{}|\\])/g, "\\$1");
    rx += lit.replace(/[ \t\n\r\f\v]+/g, "\\s+");
    if (!m) break;
    if (names.includes(m[1])) return null;
    names.push(m[1]);
    rx += m[1] === "year" ? "([0-9]{4})" : m[1] === "note" ? "(.*)" : "(.+?)";
    rest = rest.slice(pos + m[1].length + 2);
  }
  if (!names.includes("term") || !names.includes("close")) return null;
  return { rx: rx + "$", names };
}

/** security.term_row_layout_problem_v1: why a term_row_layout value cannot be used (null when it can). */
export function layoutProblem(list: unknown): string | null {
  const roles = [...SINGLE, ...Object.keys(LIST)];
  const arr = Array.isArray(list) ? list.map(String) : [];
  if (arr.some((x) => x.indexOf("=") < 1 || !roles.includes(btrim(x.split("=")[0])))) return "each line is role=value";
  const l = termRowLayout(list), t = rowTemplate(l.row);
  if (!t) return "row must be a template naming {term} and {close} once each";
  if (!Array.isArray(l.terms)) return "name at least one term";
  if (!["row", "intake"].includes(l.start ?? "")) return "start is row or intake";
  if ((l.start === "row") !== t.names.includes("start")) return "start=row needs {start} in the row template, and only start=row may name it";
  if (("marker" in l) !== ("marker_note" in l)) return "marker and marker_note are set together";
  return null;
}

export type TermRow = { line: number; quote: string; term: string; close: string; year?: string; start?: string; note?: string | null };
export type Read = { hold: string; quote?: string } | { hold: null; rows: TermRow[]; marker_note: boolean; scopeLine: number | null; noteLine: number | null };
/** security.term_rows_read_v1: the rows the configured template reads on one page (under the configured heading when there is one). Lines are 1-based. */
// everyYear (s2311 Deadline-ReadInContainer): every year's rows, each with its printed year; the database keeps the intake's own year
export function readRows(text: string | null, list: unknown, formats: unknown, year: number | null, everyYear = false): Read {
  if (text == null || (!everyYear && (year == null || !Number.isInteger(year))) || layoutProblem(list) !== null || !Array.isArray(formats)) return { hold: "invalid_scope" };
  const L = termRowLayout(list);
  let cScope: string | null = null;
  if ((L.scope ?? "") !== "") {
    cScope = norm(L.scope!);
    if (!text.replace(/[ \t]+/g, " ").toLowerCase().includes(cScope)) return { hold: "no_scope" };
  }
  const tpl = rowTemplate(L.row)!, re = new RegExp(tpl.rx, "i");
  const ln = text.split(/\r?\n/).map((x) => ws(btrim(x))), cl = ln.map((x) => x.toLowerCase()), n = ln.length;
  let s = 1, scopeLine: number | null = null;
  if (cScope !== null) {
    const hits = cl.map((x, i) => (x === cScope ? i + 1 : 0)).filter(Boolean);
    if (hits.length === 0) return { hold: "no_scope" };
    if (hits.length > 1) return { hold: "ambiguous_scope" };
    scopeLine = hits[0]; s = hits[0] + 1;
  }
  let note = false, noteLine: number | null = null;
  if ("marker_note" in L) { const want = norm(L.marker_note ?? ""); const k = cl.indexOf(want); note = k >= 0; noteLine = k >= 0 ? k + 1 : null; }
  const T = L.terms ?? [], NT = L.nonTarget ?? [];
  const rows: TermRow[] = [];
  let matched = 0;
  for (let i = s; i <= n; i++) {
    const line = ln[i - 1];
    if (line === "") continue;
    const m = line.match(re);
    if (!m) { if (cScope !== null) break; continue; }  // under a heading the rows are contiguous; the first other line ends them
    matched++;
    const row: Record<string, unknown> = { line: i, quote: line };
    tpl.names.forEach((k, j) => { row[k] = m[j + 1] == null ? null : btrim(m[j + 1]); });
    const term = String(row.term);
    if (!T.includes(term)) { if (NT.includes(term)) continue; return { hold: "unknown_term", quote: line }; }
    if (!everyYear && "year" in row && Number(row.year) !== year) continue;  // another year's row is not this intake's (never transferred)
    rows.push(row as TermRow);
  }
  if (matched === 0) return { hold: "no_rows" };
  return { hold: null, rows, marker_note: note, scopeLine, noteLine };
}

export type Picked = TermRow & { deadline: string };
export type Select = { hold: string; quote?: string } | { hold: null; deadline: string; start_source: string; rows: Picked[] };
/** security.term_rows_select_v1: the closing date printed for exactly these terms (holds are reasons, never guesses). */
export function selectRows(read: Read, list: unknown, formats: unknown, terms: string[] | null, start: string | null, N: Names): Select {
  if (read.hold !== null) return read;
  const L = termRowLayout(list), T = L.terms ?? [], NT = L.nonTarget ?? [];
  if (start == null || !(terms?.length) || terms.some((t) => !T.includes(t) || NT.includes(t)) || new Set(terms).size !== terms.length) return { hold: "invalid_scope" };
  let deadline: string | null = null;
  const picked: Picked[] = [];
  for (const term of terms) {
    const hits = read.rows.filter((r) => r.term === term);
    if (hits.length === 0) return { hold: "missing_term" };
    if (hits.length > 1) return { hold: "repeated_row" };
    const hit = hits[0];
    if ((L.excludes ?? []).some((x) => hit.quote.toLowerCase().includes(norm(x)))) return { hold: "excluded_row", quote: hit.quote };
    let close = hit.close;
    const mk = L.marker;
    if (mk != null && right(close, mk.length) === mk) {
      if (read.marker_note !== true) return { hold: "marker_unproved", quote: hit.quote };
      close = btrim(left(close, close.length - mk.length));
    }
    const d = configDate(close, formats, N);
    if (d === null) return { hold: "unproved_date", quote: hit.quote };
    if (L.start === "row") {
      const sd = configDate(hit.start ?? "", formats, N);
      if (sd === null) return { hold: "unproved_date", quote: hit.quote };
      if (sd !== start) return { hold: "different_start", quote: hit.quote };
    }
    if (deadline !== null && deadline !== d) return { hold: "conflict" };
    deadline = d;
    picked.push({ ...hit, deadline: d });
  }
  return { hold: null, deadline: deadline!, start_source: L.start!, rows: picked };
}

/** The dispatcher's own pre-check (d74_deadline_term_row_proofs_v1): a term the layout does not name, or a non-target term, is not read. */
export function labelSupported(list: unknown, terms: string[]): boolean {
  const L = termRowLayout(list), T = L.terms ?? [], NT = L.nonTarget ?? [];
  return !terms.some((t) => !T.includes(t) || NT.includes(t));
}
