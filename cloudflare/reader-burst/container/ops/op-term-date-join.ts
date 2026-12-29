// Untether-Core C1 operation 2: term-date join (UNTETHER-01 phase 3; COORD-S1 UI-6 B order 2, month-only with month_format).
// What it reads: one course page's own stored text, the university's section layout (intakes.course_section_layout, "role=value" lines) and its printed
// date formats (intakes.date_formats), for one course code, the intake terms asked for and the intake's own calendar start. What it returns: for each
// term, the row of the course's own section that proves it (dated, or month only when the layout configures month_format), with its line, or one
// hold. It is security.course_section_term_proof_v1 (live md5 91b79f74…, CF-247 s2014/s2018/s2069) with security.reader_layout_v1 and
// security.config_date_v1, read in the container. Month names, their short forms and day-number suffixes are configuration (all.month_names,
// all.month_abbreviations, all.day_ordinal_suffixes), so no language is written here; the date-pattern letters (DD, MM, YYYY, Month, Mon, FM, th) are
// the PostgreSQL to_char pattern syntax the key already uses. Intake Rule B: a printed month proves the start only when it is the start's own month;
// a day is never inferred from a month (the start is the intake's calendar start, never the page's).
import type { KeySpec } from "./op-contract.ts";

export const OP = "term_date_join";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = [
  { key: "intakes.course_section_layout", kind: "text_list", required: true },
  { key: "intakes.date_formats", kind: "text_list", required: true },
  { key: "all.month_names", kind: "text_list", required: true },          // NEW: the twelve month names, January first (to_char Month)
  { key: "all.month_abbreviations", kind: "text_list", required: true },  // NEW: the twelve short month names (to_char Mon)
  { key: "all.day_ordinal_suffixes", kind: "text_list", required: false }, // NEW: "day=suffix" and "*=suffix" (to_char th)
];

// ---- PostgreSQL text handling, as the database function does it ----------------------------------------------------------------------------------
const btrim = (s: string) => s.replace(/^ +| +$/g, "");                       // btrim(x): spaces only
const ws = (s: string) => s.replace(/[ \t\n\r\f\v]+/g, " ");                  // regexp_replace(x, '\s+', ' ', 'g')
const norm = (s: string) => ws(btrim(s)).toLowerCase();                       // lower(regexp_replace(btrim(x), '\s+', ' ', 'g'))
const left = (s: string, n: number) => s.slice(0, n);

/** security.reader_layout_v1: "role=value" lines as a layout object (single roles keep the first value; list roles keep every value in order). */
export function readerLayout(list: unknown): Record<string, unknown> {
  const SINGLE = ["open", "close", "identity", "table", "separator", "deadline_label", "start_label", "block_heading", "line_order", "row_order", "label_split", "audience_line", "start_heading"];
  const LIST: Record<string, string> = { stop: "stop", deny: "deny", term: "terms", month: "months", month_full: "months_full", non_target: "nonTarget", exclude_title: "exclude_title_patterns",
    relative_term: "relative_terms", relative_offset: "relative_offsets", include_level: "include_levels", month_format: "month_formats" };
  const out: Record<string, unknown> = {};
  for (const x of Array.isArray(list) ? list.map(String) : []) {
    const at = x.indexOf("=");
    if (at < 1) continue;
    const r = btrim(x.slice(0, at).split("=")[0]), v = x.slice(at + 1);
    if (SINGLE.includes(r)) { if (!(r in out)) out[r] = v; }
    if (r in LIST) ((out[LIST[r]] ||= []) as string[]).push(v);
    if (r === "separator") ((out.separators ||= []) as string[]).push(v);
  }
  return out;
}

// ---- to_char / to_date for the configured patterns -------------------------------------------------------------------------------------------------
export type Names = { months: string[]; short: string[]; suffix: (day: number) => string };
export function names(keys: Record<string, unknown>): Names {
  const months = (keys["all.month_names"] as string[]) ?? [], short = (keys["all.month_abbreviations"] as string[]) ?? [];
  const map = new Map<string, string>();
  for (const e of (keys["all.day_ordinal_suffixes"] as string[] | undefined) ?? []) { const at = e.indexOf("="); if (at > 0) map.set(btrim(e.slice(0, at)), e.slice(at + 1)); }
  return { months, short, suffix: (d) => map.get(String(d)) ?? map.get("*") ?? "" };
}
type Tok = { k: "lit"; s: string } | { k: "f"; f: string; fm: boolean; th: boolean };
function tokens(fmt: string): Tok[] {
  const out: Tok[] = [];
  let i = 0, fm = false;
  const FIELDS = ["YYYY", "MONTH", "Month", "month", "MON", "Mon", "mon", "MM", "DD"];  // fixed: to_char pattern letters
  while (i < fmt.length) {
    // s2242 Reader-DateFormatQuotedLiteral (release 421 §2): a double-quoted run is one literal with the quotes dropped, as Postgres to_char reads it (\" inside is a quote)
    if (fmt[i] === '"') {
      let s = "", j = i + 1;
      for (; j < fmt.length && fmt[j] !== '"'; j++) { if (fmt[j] === "\\" && j + 1 < fmt.length) j++; s += fmt[j]; }
      out.push({ k: "lit", s }); i = j + 1; fm = false; continue;
    }
    if (fmt.startsWith("FM", i)) { fm = true; i += 2; continue; }
    const f = FIELDS.find((p) => fmt.startsWith(p, i));
    if (f) {
      i += f.length;
      const th = fmt.startsWith("th", i) || fmt.startsWith("TH", i);
      if (th) i += 2;
      out.push({ k: "f", f, fm, th }); fm = false; continue;
    }
    out.push({ k: "lit", s: fmt[i] }); i++; fm = false;
  }
  return out;
}
const pad = (n: number, w: number) => String(n).padStart(w, "0");
/** to_char(date, fmt) for the supported patterns; null when the pattern needs names that are not configured. */
export function toChar(y: number, m: number, d: number, fmt: string, N: Names): string | null {
  let s = "";
  for (const t of tokens(fmt)) {
    if (t.k === "lit") { s += t.s; continue; }
    let v: string;
    if (t.f === "YYYY") v = pad(y, 4);
    else if (t.f === "MM") v = t.fm ? String(m) : pad(m, 2);
    else if (t.f === "DD") v = t.fm ? String(d) : pad(d, 2);
    else {
      const full = /^mon(th)?$/i.test(t.f) && t.f.length > 3, name = full ? N.months[m - 1] : N.short[m - 1];
      if (!name) return null;
      v = full && !t.fm ? name.padEnd(9, " ") : name;  // fixed: to_char pads a month name to nine characters unless FM
      v = t.f === t.f.toUpperCase() ? v.toUpperCase() : t.f === t.f.toLowerCase() ? v.toLowerCase() : v;
    }
    if (t.th) { const n = t.f === "DD" ? d : t.f === "MM" ? m : t.f === "YYYY" ? y : NaN; v += Number.isFinite(n) ? N.suffix(n) : ""; }
    s += v;
  }
  return s;
}
/** A real calendar date in YYYY-MM-DD (QA-1 06:07: shape is not enough; 2027-02-29 and 2027-03-32 are no dates). */
export function gregorian(iso: string): boolean {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  return !!m && valid(Number(m[1]), Number(m[2]), Number(m[3]));
}
/**
 * The configured month names as a reader may use them: twelve non-empty entries per list, unique once normalised, and no name meaning two months
 * across the lists the enabled formats use (QA-1 06:07: a list that maps one printed name to two months is refused, never guessed).
 */
export function monthNamesValid(N: Names, formats: string[]): { ok: true } | { ok: false; key: string } {
  const lists: [string, string[], boolean][] = [["all.month_names", N.months, formats.some((f) => /month/i.test(f))], ["all.month_abbreviations", N.short, formats.some((f) => /mon(?!th)/i.test(f))]];
  const seen = new Map<string, number>();
  for (const [key, list, used] of lists) {
    const norm = list.map((x) => ws(btrim(String(x ?? ""))).toLowerCase());
    if (list.length !== 12 || norm.some((x) => x === "") || new Set(norm).size !== 12) return { ok: false, key };  // fixed: a year has twelve months
    if (!used) continue;
    for (const [i, x] of norm.entries()) { if (seen.has(x) && seen.get(x) !== i) return { ok: false, key }; seen.set(x, i); }
  }
  return { ok: true };
}
const valid = (y: number, m: number, d: number) => m >= 1 && m <= 12 && d >= 1 && d <= new Date(Date.UTC(y, m, 0)).getUTCDate();
/** security.config_date_v1: exactly one date whose formatting, in one of the formats, gives back the printed text. */
export function configDate(text: string, formats: unknown, N: Names): string | null {
  const t = norm(text ?? "");
  if (t === "" || !Array.isArray(formats)) return null;
  let r: string | null = null, n = 0;
  for (const f of formats.map(String)) {
    // candidates: every (year, month, day) a strict reading of the text by this format allows; the round trip decides
    // s2242: literal text is compared case-insensitively (the printed text is compared lower-cased, as security.config_date_v1 compares it)
    const re = tokens(f).map((x) => (x.k === "lit" ? x.s.toLowerCase().replace(/[.*+?^${}()|[\]\\]/g, "\\$&") : (x.f === "YYYY" ? "(\\d{4})" : x.f === "MM" || x.f === "DD" ? "(\\d{1,2})" : "([^ ,.\\-/\\d]+)")
      + (x.th ? "[^\\d ,.\\-/]*" : "")))
      .join("").replace(/ /g, " ?");
    const m = t.match(new RegExp("^" + ws(re) + "$"));
    if (!m) continue;
    const toks = tokens(f).filter((x) => x.k === "f") as Extract<Tok, { k: "f" }>[];
    let y = NaN, mo = NaN, d = NaN;
    toks.forEach((x, i) => {
      const v = m[i + 1];
      if (x.f === "YYYY") y = Number(v);
      else if (x.f === "MM") mo = Number(v);
      else if (x.f === "DD") d = Number(v.replace(/\D+$/, ""));
      else { const list = /^mon(th)?$/i.test(x.f) && x.f.length > 3 ? N.months : N.short; const k = list.findIndex((nm) => nm.toLowerCase() === v.toLowerCase()); if (k >= 0) mo = k + 1; }
    });
    // QA-1 06:07: the dated path proves a day only when the format prints one; a dayless format never invents day 1 (month precision is the month path's)
    if (!toks.some((x) => x.f === "DD")) continue;
    if (!Number.isFinite(y) || !Number.isFinite(mo) || !Number.isFinite(d) || !valid(y, mo, d)) continue;
    const back = toChar(y, mo, d, f, N);
    if (back === null || ws(back).toLowerCase() !== t) continue;
    const iso = `${pad(y, 4)}-${pad(mo, 2)}-${pad(d, 2)}`;
    if (r === null) { r = iso; n = 1; } else if (r !== iso) n++;
  }
  return n === 1 ? r : null;
}

export type ProofRow = { term: string; line: number; quote: string; month_only?: true };
export type Proof = { hold: string } | { hold: null; proof: { section: string; code: string; rows: ProofRow[] } };
/** security.course_section_term_proof_v1 (s2014, s2018, s2069). Lines are numbered from 1, as the database numbers them. */
export function termProof(text: string | null, layout: Record<string, any> | null, code: string | null, terms: string[] | null, start: string | null, N: Names,
  found: { codeLine?: number } = {}): Proof {
  const order = layout?.row_order;
  // a start that is not a real Gregorian date is no scope (QA-1 06:07; the database receives only real dates)
  if (start != null && !gregorian(start)) return { hold: "invalid_scope" };
  if (text == null || layout == null || btrim(code ?? "") === "" || start == null || !(terms?.length) || !["term_date", "date_term"].includes(order) || !Array.isArray(layout.date_formats)) return { hold: "invalid_scope" };
  const T: string[] = Array.isArray(layout.terms) ? layout.terms : [], NT: string[] = Array.isArray(layout.nonTarget) ? layout.nonTarget : [];
  if (terms.some((t) => !T.includes(t) || NT.includes(t)) || new Set(terms).size !== terms.length) return { hold: "invalid_scope" };
  const [cOpen, cClose, cId, cTab] = ["open", "close", "identity", "table"].map((k) => (typeof layout[k] === "string" ? norm(layout[k]) : ""));
  if (!cOpen || !cClose || !cId || !cTab) return { hold: "invalid_scope" };
  const ln = text.split(/\r?\n/).map(btrim), cl = ln.map((x) => ws(x).toLowerCase()), n = ln.length;
  const at = (i: number) => ln[i - 1], atc = (i: number) => cl[i - 1];  // 1-based, as in the database
  const starts: number[] = []; for (let i = 1; i <= n; i++) if (left(atc(i), cOpen.length) === cOpen) starts.push(i);
  if (!starts.length) return { hold: "no_section" };
  const list = (k: string): string[] => (Array.isArray(layout[k]) ? layout[k].map(String) : []);
  const [sy, sm, sd] = start.split("-").map(Number);
  const proofs: { section: string; code: string; rows: ProofRow[] }[] = [];
  for (let k = 0; k < starts.length; k++) {
    const st = starts[k], nx = starts[k + 1] ?? n + 1;
    let en: number | null = null;
    for (let i = st + 1; i < nx; i++) if (left(atc(i), cClose.length) === cClose) { en = i; break; }
    if (en === null) {
      let later = false; for (let i = st + 1; i <= n; i++) if (left(atc(i), cId.length) === cId || left(atc(i), cTab.length) === cTab) { later = true; break; }
      if (k > 0 && !later) continue;
      return { hold: "missing_boundary" };
    }
    const card = ln.slice(st - 1, en - 1), ccl = cl.slice(st - 1, en - 1);  // card[0] is line st
    if (ccl.some((l) => list("deny").some((d) => l.includes(norm(d))))) return { hold: "contradiction" };
    const ids: number[] = [], tabs: number[] = [];
    ccl.forEach((l, i) => { if (l === cId) ids.push(i); if (left(l, cTab.length) === cTab) tabs.push(i); });
    if (ids.length !== 1 || tabs.length !== 1 || card[ids[0] + 1] !== code || tabs[0] >= ids[0]) return { hold: "identity_or_table" };
    const hits = new Map<string, ProofRow>();
    for (let i = tabs[0] + 1; i <= ids[0] - 1; i++) {
      const line = card[i];
      if (list("stop").some((s) => norm(s) === ccl[i])) break;
      if (line === "") continue;
      const sep = list("separators").find((s) => line.includes(s));
      if (sep === undefined) return { hold: "unknown_row" };
      const f = (sep === "" ? [line] : line.split(sep)).map(btrim);
      if (f.length !== 2) return { hold: "unknown_row" };
      const term = order === "term_date" ? f[0] : f[1], dtxt = order === "term_date" ? f[1] : f[0];
      if (!T.includes(term)) return { hold: "unknown_row" };
      if (!terms.includes(term)) continue;
      let iso = configDate(dtxt, layout.date_formats, N), monthOnly = false;
      if (iso === null && Array.isArray(layout.month_formats)) {
        const mfs: string[] = layout.month_formats.map(String);
        if (mfs.some((mf) => !/^(FM)?(Month|MONTH|month|Mon|MON|mon)$/.test(mf))) return { hold: "invalid_scope" };
        const printed = btrim(dtxt).toLowerCase();
        if (mfs.some((mf) => btrim(toChar(sy, sm, sd, mf, N) ?? "\u0000").toLowerCase() === printed)) { iso = start; monthOnly = true; }
        else if (mfs.some((mf) => Array.from({ length: 12 }, (_, i) => i + 1).some((mo) => btrim(toChar(2000, mo, 1, mf, N) ?? "\u0000").toLowerCase() === printed))) return { hold: "different_start" };  // fixed: the months of a year
      }
      if (iso === null) return { hold: "unproved_date" };
      if (iso !== start) return { hold: "different_start" };
      if (!hits.has(term)) hits.set(term, { term, line: st + i, quote: line, ...(monthOnly ? { month_only: true as const } : {}) });
    }
    if (hits.size !== terms.length) return { hold: "missing_term" };
    proofs.push({ section: at(st), code: code!, rows: [...hits.values()].sort((a, b) => a.line - b.line) });
    found.codeLine = st + ids[0] + 1;  // the line printing the course code (1-based), its identity span
  }
  return proofs.length === 1 ? { hold: null, proof: proofs[0] } : { hold: "ambiguous_section" };
}
