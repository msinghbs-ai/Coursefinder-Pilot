// CF-247 s2256 (COORD-S1 release 447 §1; MANDATE-V743 §2 rule 3): the one entry clause a course page prints under its entry heading, read in the container
// from the page text, headings and links the shared reader stored. It is security.entry_clause_locate_v1 (s2226, live md5 14b61d35…) line for line: the
// same rule rows, the same holds under the same names, the same place and words. The equivalence is proved on real stored pages against that function.
//   - aer.heading_sections: the block's start, start_prefix and stop headings, the phrases that make a line a prior qualification, joining lines, skip
//     lines, audience and its markers, the longest block ("role=phrase", security.aer_heading_section_mapping_v1).
//   - aer.clause_fee_line_patterns: a line that carries a fee. aer.clause_footnote_mark_patterns: a footnote mark. Both only refuse; with no value every
//     clause is held by name.
// Every start of the page is read; a clause counts only when it is the page's one distinct clause and printed once. Whose page it is, whether the course is
// offered to international students, the write and its receipt are the database's. No heading, phrase, pattern or clause of any university is written here.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { pgRegex } from "./op-pg-regex.ts";

export const OP = "entry_clause";
export const OP_VERSION = 1;
export const KEYS: KeySpec[] = [
  { key: "aer.heading_sections", kind: "text_list", required: true },
  { key: "aer.clause_fee_line_patterns", kind: "regex_list", required: false },
  { key: "aer.clause_footnote_mark_patterns", kind: "regex_list", required: false },
];

/** btrim and lower as PostgreSQL reads them: only the space character is trimmed. */
const btrim = (s: string) => s.replace(/^ +| +$/g, "");
const low = (s: string) => btrim(s).toLowerCase();
/** A line, heading or link of the page: a carriage return at either end is blank, as a space is (s2348 EntryClause-CarriageReturnIsBlank, COORD-S1 release 587). The stored text itself stays. */
const line = (s: string) => s.replace(/^[ \r]+|[ \r]+$/g, "");
const lowLine = (s: string) => line(s).toLowerCase();
type Held = { reason: string } & Record<string, unknown>;
export type Clause = { reason: "CLAUSE_FOUND"; at: number; end: number; clause: string; lines: number; closed_by: string; start_line: number };
type Rules = { start: string[]; prefix: string[]; stop: string[]; skip: string[]; kind: string[]; conn: string[]; intl: string[]; dom: string[]; max: number | null; marker_lines: number; audience: string; unique: boolean };

/** security.aer_heading_section_mapping_v1: "role=phrase" rows, in order. */
export function rulesOf(list: string[]): Rules {
  const rows = list.filter((e) => e.includes("=")).map((e) => ({ r: low(e.slice(0, e.indexOf("="))), v: btrim(e.slice(e.indexOf("=") + 1)) }));
  const all = (r: string) => rows.filter((x) => x.r === r).map((x) => low(x.v)).filter((x) => x !== "");
  const first = (r: string) => rows.find((x) => x.r === r)?.v ?? null;
  const num = (r: string) => { const v = first(r); return v !== null && /^[0-9]+$/.test(v) ? Number(v) : null };
  return { start: all("start"), prefix: all("start_prefix"), stop: all("stop"), skip: all("skip"), kind: all("kind:prior_qualification"), conn: [...all("or"), ...all("and")],
    intl: all("international_marker"), dom: all("domestic_marker"), max: num("max_lines"), marker_lines: num("marker_lines") ?? 0,
    audience: (first("audience") ?? "").toLowerCase(), unique: (first("boundaries") ?? "").toLowerCase() === "unique" };
}

export function locate(text: string, headings: string[], links: string[], R: Rules, fee: RegExp[], mark: RegExp[]): Clause & { starts: number } | Held {
  if (text === "") return { reason: "PAGE_TEXT_NOT_READ" };
  const heads = new Set(headings.map(lowLine).filter((x) => x !== "")), linkSet = new Set(links.map(lowLine).filter((x) => x !== ""));
  const start = new Set(R.start), stop = new Set(R.stop), conn = new Set(R.conn), perCourse = R.audience === "per_course";
  const has = (l: string, xs: string[]) => xs.some((x) => l.includes(x));
  if (R.start.length + R.prefix.length === 0 || R.kind.length === 0) return { reason: "NO_ENTRY_SECTION_RULE" };
  if (R.audience === "domestic") return { reason: "AUDIENCE_DOMESTIC" };
  if (perCourse && R.intl.length === 0) return { reason: "NO_ENTRY_SECTION_RULE" };
  if (!fee.length) return { reason: "CURRENCY_RULE_NOT_SET" };
  if (!mark.length) return { reason: "FOOTNOTE_RULE_NOT_SET" };
  // lines are numbered from 1, as the database numbers them
  const raw = ["", ...text.split("\n")], n = raw.length - 1, pos: number[] = [0], L = raw.map(lowLine);
  for (let i = 1, p = 0; i <= n; i++) { pos[i] = p; p += raw[i].length + 1; }
  const starts: number[] = [];
  for (let i = 1; i <= n; i++) if (L[i] !== "" && (start.has(L[i]) || R.prefix.some((x) => L[i].startsWith(x)))) starts.push(i);
  if (!starts.length) return { reason: "NO_START_HEADING" };
  if (R.unique && starts.length > 1) return { reason: "START_NOT_UNIQUE", starts: starts.length };
  const found: Clause[] = [], held: Held[] = [];
  for (const s of starts) { const r = block(s); if (r.reason === "CLAUSE_FOUND") found.push(r as Clause); else held.push(r as Held); }

  function block(s: number): Clause | Held {
    const body: number[] = [];
    let closed: string | null = null, content = false;
    for (let i = start.has(L[s]) ? s + 1 : s; i <= n; i++) {
      const l = L[i];
      if (l === "") continue;
      if (i > s && stop.has(l)) { closed = "stop"; break; }
      if (i > s && heads.has(l)) {
        if (!stop.size || !content) { closed = "heading"; break; }
        return { reason: "HEADING_INSIDE_BLOCK", start_line: s, heading_line: i };
      }
      if (!(linkSet.has(l) || conn.has(l) || has(l, R.skip))) content = true;
      body.push(i);
      if (R.max !== null && body.length > R.max) return { reason: "BLOCK_OVER_MAX_LINES", max_lines: R.max };
    }
    if (closed === null) return { reason: "BLOCK_NOT_CLOSED", lines: body.length };
    let clause: number[] = [], afterSkip = false;
    for (const i of body) {
      const l = L[i], isSkip = has(l, R.skip);
      if (afterSkip) { if (!isSkip && !conn.has(l)) return { reason: "SKIP_LINE_INSIDE_BLOCK", closed_by: closed, start_line: s, line: i }; continue; }
      if (isSkip) { if (clause.some((c) => !conn.has(L[c]))) afterSkip = true; else clause = []; continue; }
      clause.push(i);
    }
    const own = clause.filter((x) => !conn.has(L[x]));
    if (!own.length) return { reason: "NO_ENTRY_CLAUSE", closed_by: closed, lines: 0 };
    const a = Math.min(...own), z = Math.max(...own);
    let anyKind = false, allMenu = true, anyFee = false, domHit = false, intlHit = false;
    for (let i = Math.max(1, s - R.marker_lines); i <= z; i++) {
      const l = L[i];
      if (i < s || i >= a) { if (has(l, R.dom)) domHit = true; if (has(l, R.intl)) intlHit = true; }
      if (i < a || l === "") continue;
      if (has(l, R.kind)) anyKind = true;
      if (!(linkSet.has(l) || conn.has(l))) allMenu = false;
      if (fee.some((f) => f.test(raw[i]))) anyFee = true;
    }
    const cl: string[] = [], cn: boolean[] = [];
    for (let i = a; i <= z; i++) if (line(raw[i]) !== "") { cl.push(L[i]); cn.push(conn.has(L[i])); }
    let rep: Held | null = null;
    outer: for (let k = 1; k <= Math.floor(cl.length / 2); k++) for (let j = 0; j + 2 * k <= cl.length; j++) {
      let same = true;
      for (let t = 0; t < k && same; t++) same = cl[j + t] === cl[j + k + t];
      if (same && cn.slice(j, j + k).includes(false)) { rep = { reason: "CLAUSE_REPEATED", back_to_back: true, run_lines: k, closed_by: closed, start_line: s }; break outer; }
    }
    // a mark opening a line is that mark's explanation; a mark elsewhere needs one inside the clause
    const opens = (l: string, f: RegExp) => { const m = new RegExp("^(?:" + f.source + ")", f.flags).exec(l); return m && btrim(m[0]) !== "" ? m[0] : null };
    const expl = new Set<string>();
    for (let i = a; i <= z; i++) for (const f of mark) { const m = opens(line(raw[i]), f); if (m !== null) expl.add(low(m)); }
    let note: Held | null = null;
    fn: for (let i = a; i <= z; i++) for (const f of mark) {
      if (line(raw[i]) === "") continue;
      let rest = line(raw[i]);
      const m = opens(rest, f);
      if (m !== null) rest = rest.slice(m.length);
      for (const h of rest.matchAll(new RegExp(f.source, f.flags + "g"))) if (btrim(h[0]) !== "" && !expl.has(low(h[0]))) {
        note = { reason: "FOOTNOTE_MARK_UNRESOLVED", mark: btrim(h[0]), line: i, closed_by: closed, start_line: s }; break fn;
      }
    }
    if (domHit) return { reason: "AUDIENCE_DOMESTIC", closed_by: closed };
    if (perCourse && !intlHit) return { reason: "INTERNATIONAL_NOT_MARKED", closed_by: closed };
    if (allMenu) return { reason: "MENU_NOT_CLAUSE", closed_by: closed };
    if (anyFee) return { reason: "FEE_LINE_NOT_ENTRY", closed_by: closed };
    if (!anyKind) return { reason: "NO_ENTRY_CLAUSE", closed_by: closed, lines: z - a + 1 };
    if (rep) return rep;
    if (note) return note;
    const end = pos[z] + raw[z].replace(/\r+$/, "").length;  // s2348: the clause ends before the line's own carriage return
    return { reason: "CLAUSE_FOUND", at: pos[a], end, clause: text.slice(pos[a], end), lines: clause.filter((x) => x >= a && x <= z).length, closed_by: closed, start_line: s };
  }

  const count = starts.length, HOLDS = new Set(["HEADING_INSIDE_BLOCK", "SKIP_LINE_INSIDE_BLOCK", "CLAUSE_REPEATED", "FOOTNOTE_MARK_UNRESOLVED"]);
  if (held.some((h) => h.reason === "AUDIENCE_DOMESTIC")) return { reason: "AUDIENCE_DOMESTIC", starts: count };
  const stops = held.find((h) => HOLDS.has(h.reason));
  if (stops) return { ...stops, starts: count };
  if (new Set(found.map((f) => f.clause)).size > 1) return { reason: "CLAUSES_DIFFER", starts: count, clauses: found.length };
  if (found.length) {
    if (found.length > 1 || text.split(found[0].clause).length > 2) return { reason: "CLAUSE_REPEATED", starts: count, clauses: found.length };
    return { ...found[0], starts: count };
  }
  return { ...(held[0] ?? { reason: "NO_ENTRY_CLAUSE" }), starts: count };
}

function compile(v: unknown): RegExp[] | null {
  const out: RegExp[] = [];
  for (const p of (v as string[] | undefined) ?? []) {
    if (btrim(String(p)) === "") continue;
    const r = pgRegex(String(p), true, true);
    if (!r) return null;
    out.push(new RegExp(r.source, r.flags.replace(/[gdy]/g, "")));
  }
  return out;
}
const strList = (v: unknown): v is string[] => Array.isArray(v) && v.every((x) => typeof x === "string");

export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/plain") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };  // the stored page text, never the page itself
  const input = (req.input ?? {}) as { course?: unknown; headings?: unknown; links?: unknown };
  if (typeof input.course !== "string" || !input.course.trim()) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "course" };
  if (!strList(input.headings) || !strList(input.links)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "headings and links" };
  const keys = req.rules.keys || {}, fee = compile(keys["aer.clause_fee_line_patterns"]), mark = compile(keys["aer.clause_footnote_mark_patterns"]);
  if (!fee || !mark) return { ok: false, refusal: "RULE_VALUE_INVALID", key: fee ? "aer.clause_footnote_mark_patterns" : "aer.clause_fee_line_patterns", detail: "a pattern that does not translate exactly" };
  const text = new TextDecoder().decode(bytes), r = locate(text, input.headings, input.links, rulesOf(keys["aer.heading_sections"] as string[]), fee, mark);
  if (r.reason !== "CLAUSE_FOUND") { const { reason, ...detail } = r; return { ok: true, spans: [], unbacked_values: [], result: { hold: reason, course: input.course, detail } }; }
  // places are counted in characters, not in UTF-16 units, so that the database cuts the same words at the same place
  const c = r as Clause & { starts: number }, chars = (k: number) => [...text.slice(0, k)].length, start = chars(c.at), end = chars(c.end);
  const spans: Span[] = [{ id: "clause", kind: "char", stream: "lines", row: c.start_line - 1, start, end, text: c.clause } as Span];
  const backed = [...text].slice(start, end).join("") === c.clause;
  return { ok: true, spans, unbacked_values: backed ? [] : [{ span: "clause" }],
    result: { hold: null, course: input.course, span: "clause", lines: c.lines, closed_by: c.closed_by, start_line: c.start_line, starts: c.starts } };
}
