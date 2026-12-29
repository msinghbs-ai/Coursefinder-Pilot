// CF-247 s2269 Entry-CountryRowsOnCoursePage (COORD-S1 releases 439 §4, 445 §1 and 447 §1; MANDATE-V743 §2 rule 3: pages are read in the container). What one
// course page's stored text prints of the entry marks of a country's qualification, by the university's own rule key aer.course_country_rows only:
//   row:<country>|<scale>|<below or beside>|<qualification>=<pattern>  a printed label and where its mark stands. below: the whole line is the label and the mark
//     is the whole next line; beside: label and mark stand on one line and the first capture group is the mark. The whole printed line goes with such a mark.
//   note=<pattern>  a line under a repeated label that states no mark; year=<pattern>  the words that name the intake year (first capture group).
//   data=json_rows, code=<pattern>, address=<pattern with {code}>  the marks stand in data, not in this text (s2274): here only the university's own code is
//     read (first capture group) and, where the pattern has a second group, the register code printed beside it.
// The answer is each label with the one mark printed for it and the span that prints it, or the reason it is held: two marks for one label, a mark that is no
// plain number or only part of one, a sign that contradicts the scale, a year not printed once. Whose page it is, its view, audience and locks, the write and
// its receipt are the database's. A PostgreSQL pattern is read by d74-proof.ts pgRegex, exactly or not at all.
// No country, university, qualification, label, mark, scale value or code is written here.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { pgRegex } from "./op-pg-regex.ts";
import { inRange } from "./op-mark-range.ts";

export const OP = "course_country_rows";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = [{ key: "aer.course_country_rows", kind: "text_list", required: true }];

type Row = { country: string; scale: string; place: string; qualification: string; re: RegExp };
export type Rules = { rows: Row[]; notes: RegExp[]; years: RegExp[]; data: boolean; code: RegExp | null };
const MARK = /^([0-9]{1,4}(?:\.[0-9]{1,3})?)[ \t\n\r\f\v]*(%?)$/;  // fixed: a plain printed number, with or without a percent sign
const GROUP = /\((?!\?)/;
const trim = (s: string) => s.replace(/^ +| +$/g, "");  // blanks only, as the page text was joined with them

/** The rule's lines, or the first one that cannot be used (the database refuses the same lines when a value is saved). */
export function readRules(value: unknown): Rules | string {
  if (!Array.isArray(value) || !value.length) return "a list of lines is needed";
  const R: Rules = { rows: [], notes: [], years: [], data: false, code: null };
  for (const line of value.map(String)) {
    const at = line.indexOf("="), role = trim(at < 0 ? "" : line.slice(0, at)), src = trim(at < 0 ? "" : line.slice(at + 1));
    if (!role || !src) return "a line needs a role, = and a value";
    if (role === "data") { if (src !== "json_rows") return "the data shape is not known"; R.data = true; continue }
    if (role === "address") { if (!src.includes("{code}")) return "the address does not name the code"; continue }  // the database looks the address up
    const whole = role.startsWith("row:") && trim(role.slice(4).split("|")[2] ?? "") === "below" || role === "note";
    const got = pgRegex(whole ? `^(?:${src})$` : src, true, false);
    if (!got) return "a pattern does not translate exactly";
    const rx = (flags: string) => new RegExp(got.source, flags + (got.flags.includes("i") ? "i" : ""));
    if (role === "note") { R.notes.push(rx("s")); continue }
    if (role === "year") { if (!GROUP.test(src)) return "the year needs a capture group"; R.years.push(rx("gs")); continue }
    // the code is looked for line by line ("." stops at a line's end), so that one pattern never runs over several lines and hides a second code
    if (role === "code") { if (!GROUP.test(src) || R.code) return "one code line with a capture group"; R.code = rx("gm"); continue }
    const f = role.startsWith("row:") ? role.slice(4).split("|").map(trim) : [];
    if (f.length !== 4 || !/^[A-Z]{2}$/.test(f[0]) || !["percentage", "points", "aggregate", "gpa", "rank"].includes(f[1]) || !["below", "beside"].includes(f[2]) || !f[3]) return "a row names country|scale|place|qualification";
    if (f[2] === "beside" && !GROUP.test(src)) return "a mark beside its label needs a capture group";
    R.rows.push({ country: f[0], scale: f[1], place: f[2], qualification: f[3], re: rx(f[2] === "below" ? "s" : "gds") });
  }
  if (!R.rows.length && !R.data) return "a row line, or data, is needed";
  if (R.rows.length && R.data) return "row lines and data are not used together";
  return R;
}

type Hit = { hold: string | null; mark: string | null; value: number | null; percent: boolean; at: number; end: number; line?: string };
export type Found = { country: string; scale: string; qualification: string; hold: string | null; times: number; printed?: (string | null)[]; mark?: string; value?: number; percent?: boolean; at?: number; end?: number; line?: string };
/** Every label of the rules on one text. `width` is the longest quote the database keeps. */
export function readRows(text: string, R: Rules, width: number): { hold: string; detail?: unknown } | { hold: null; year: number | null; rows: Found[] } {
  if (!text) return { hold: "NO_TEXT" };
  let year: number | null = null;
  if (R.years.length) {
    const seen = [...new Set(R.years.flatMap((y) => [...text.matchAll(y)].map((m) => m[1]).filter((x) => x !== undefined)))];
    if (!seen.length) return { hold: "YEAR_NOT_PRINTED" };
    if (seen.length > 1) return { hold: "YEAR_AMBIGUOUS", detail: seen };
    if (!/^[0-9]{4}$/.test(seen[0])) return { hold: "YEAR_NOT_READ", detail: seen };
    year = Number(seen[0]);
  }
  const lines: { at: number; s: string }[] = [];
  let pos = 0;
  for (const s of text.split("\n")) { lines.push({ at: pos, s }); pos += s.length + 1 }
  const groups = new Map<string, Row[]>();
  for (const r of R.rows) { const k = [r.country, r.scale, r.qualification].join("|"); groups.set(k, [...(groups.get(k) ?? []), r]) }
  const rows: Found[] = [];
  for (const res of groups.values()) {
    const { country, scale, qualification } = res[0], hits: Hit[] = [];
    const judge = (raw: string | null, at: number, end: number, cut: boolean, line?: string, range = false) => {
      const m = MARK.exec(raw ?? ""), v = m ? Number(m[1]) : null;
      const hold = cut ? "MARK_CUT" : range ? "MARK_IS_A_RANGE" : !m ? "MARK_NOT_READ" : m[2] && scale !== "percentage" ? "SCALE_DIFFERS" : v! <= 0 || scale === "percentage" && v! > 100  // fixed: a percentage
        ? "MARK_OUT_OF_RANGE" : [...text.slice(at, end)].length > width ? "QUOTE_TOO_LONG" : null;
      hits.push({ hold, mark: raw, value: v, percent: !!m?.[2], at, end, ...(line && line !== text.slice(at, end) ? { line } : {}) });
    };
    for (const r of res) lines.forEach(({ at, s }, i) => {
      if (r.place === "below") {
        const label = trim(s);
        if (!label || !r.re.test(label)) return;
        let k = i + 1;
        while (k < lines.length && !trim(lines[k].s)) k++;
        const raw = k < lines.length ? trim(lines[k].s) : null;
        // the label again, as the heading of an explanation the university's own configuration names: no mark is stated there
        if (raw !== null && R.notes.some((n) => n.test(raw))) return;
        const a = at + s.indexOf(label);
        judge(raw, a, raw === null ? a + label.length : lines[k].at + lines[k].s.indexOf(raw) + raw.length, false);
      } else {
        for (const m of s.matchAll(r.re)) {
          const g = (m as RegExpMatchArray & { indices?: ([number, number] | undefined)[] }).indices?.[1], a = at + m.index!;
          // the mark is the whole printed number: a pattern that takes part of one (or leaves its sign outside) is refused
          const cut = !!g && (/^(?:[0-9]|[.,][0-9]|[ \t\n\r\f\v]*%)/.test(s.slice(g[1])) || /[0-9][.,]?$/.test(s.slice(0, g[0])));
          judge(g ? trim(s.slice(...g)) : null, a, a + m[0].length, cut, trim(s), !!g && inRange(s, ...g));  // the whole printed line goes with the mark: what else it asks for is never lost
        }
      }
    });
    const held = hits.map((h) => h.hold).filter((h): h is string => !!h).sort()[0];
    const hold = !hits.length ? "LABEL_NOT_PRINTED" : held ?? (new Set(hits.map((h) => h.value)).size > 1 ? "TWO_MARKS_FOR_ONE_LABEL" : new Set(hits.map((h) => h.line ?? "")).size > 1 ? "ONE_MARK_IN_DIFFERENT_WORDS" : null);
    const h = hits[0];
    rows.push({ country, scale, qualification, hold, times: hits.length, ...(hold ? { printed: [...new Set(hits.map((x) => x.mark))] } : { mark: h.mark!, value: h.value!, percent: h.percent, at: h.at, end: h.end, ...(h.line ? { line: h.line } : {}) }) });
  }
  return { hold: null, year, rows };
}

/** The university's own code the text prints, with the register code printed beside it where the pattern names one: each distinct pair, as printed. */
export function readCodes(text: string, R: Rules): { own: string; beside: string | null; at: number; end: number }[] {
  const out = new Map<string, { own: string; beside: string | null; at: number; end: number }>();
  if (R.code) for (const m of text.matchAll(R.code)) {
    if (m[1] === undefined) continue;
    const own = m[1].toUpperCase(), beside = m[2] === undefined ? null : m[2].toUpperCase(), k = `${own}|${beside ?? ""}`;
    if (!out.has(k)) out.set(k, { own, beside, at: m.index!, end: m.index! + m[0].length });
  }
  return [...out.values()];
}

export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/plain") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };  // the stored page text, never the page itself
  const input = (req.input ?? {}) as { course?: unknown; width?: unknown };
  if (typeof input.course !== "string" || !input.course.trim()) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "course" };
  if (!Number.isInteger(input.width) || (input.width as number) < 1) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "width" };
  const R = readRules((req.rules.keys || {})["aer.course_country_rows"]);
  if (typeof R === "string") return { ok: false, refusal: "RULE_VALUE_INVALID", key: "aer.course_country_rows", detail: R };
  const text = new TextDecoder().decode(bytes), r = readRows(text, R, input.width as number);
  // places are counted in characters, not in UTF-16 units, so that the database cuts the same words at the same place
  const chars = (n: number) => [...text.slice(0, n)].length, spans: Span[] = [], unbacked: unknown[] = [];
  const span = (id: string, at: number, end: number) => { spans.push({ id, kind: "char", stream: "lines", row: 0, start: chars(at), end: chars(end), text: text.slice(at, end) } as Span); return id };
  const codes = readCodes(text, R).map((c, i) => ({ own: c.own, beside: c.beside, span: span(`c${i}`, c.at, c.end) }));
  if (r.hold !== null) return { ok: true, spans, unbacked_values: [], result: { hold: r.hold, course: input.course, ...(r.detail ? { detail: r.detail } : {}), codes } };
  const rows = r.rows.map(({ at, end, ...x }, i) => {
    if (x.hold) return x;
    const id = span(`r${i}`, at!, end!);
    if (!text.slice(at!, end!).includes(x.mark!)) unbacked.push({ mark: x.mark, span: id });
    return { ...x, span: id };
  });
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: null, course: input.course, year: r.year, rows, codes, data: R.data } };
}
