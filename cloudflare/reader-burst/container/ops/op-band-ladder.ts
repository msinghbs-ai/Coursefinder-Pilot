// Untether-Core C1 operation 8: band ladder and board columns (UNTETHER-01 phase 3; COORD-S1 UI-21 order 5, UI-22 §3, UI-23 §3; C1 spec §8 BL1 to
// BL5). Proven structure only: the tables of one stored HTML or Markdown page, read in the container as op 3 (table) reads them (op-table.ts
// htmlTables and markdownTables: merged cells carried, hidden cells read and flagged). Running prose is not read here (BL5): that is op 6 or op 7.
//   - English (field english): a ladder table is a table whose header cells take a role from english.observation_table_headers ("role=pattern" on
//     the lower-case header, a PostgreSQL pattern read with d74-proof.ts pgRegex; roles overall, listening, reading, writing, speaking, min_each),
//     exactly as security.engine_english_policy_observation_v1 maps a quoted row's header today (the alphabetically first role when two match).
//     A data row is a ladder when its label (the cells with no role) names exactly one test of english.tests as whole words. A role cell is a
//     number as printed; the overall or min_each cell may print words after its number, and a minimum for every band is then read from them with
//     english.observation_minimum_patterns ({n} the score), as the label may print one too (BL1: "Overall 6.5, no band below 6.0" gives overall 6.5
//     and every_band 6.0, each with its span). Any other role cell that is not a number refuses that row (VALUE_NOT_A_NUMBER), as the database
//     function returns nothing for it. An empty cell gives no value.
//   - Which test a row names, for its range, comes from english.mention_patterns_<test> (the test is the suffix of the one key whose patterns match
//     the label); the range is that test's number_pair key (BL2). A value outside it refuses that test's ladder (VALUE_OUT_OF_RANGE) and keeps the
//     rest. A test with no range key, or a label no mention pattern names, is read with its range "not_configured".
//   - english.non_academic_patterns and english.exclude_patterns (whole words, case ignored) refuse a row whose label prints one (BL3).
//   - Boards (field aer): a board table is a table whose first column labels the rows and each other column is one board (its header as printed).
//     A cell's minimum is read by the image's own entry-cells.ts (entryMinimumsUse with aer.minimum_patterns and aer.grade_scale_patterns, then
//     entryCellMinimum): one minimum per board and row with its cell span; an empty cell, or one printing no minimum, gives none (BL4).
// Nothing is converted, inferred or ranked here: values are returned as printed with their numbers. No test name, band word, board, grade form or
// language of any university is written here; role names and key names are the register's own.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { htmlTables, markdownTables, type Cell, type Table } from "./op-table.ts";
import { pgRegex } from "./op-pg-regex.ts";
import { entryCellMinimum, entryMinimumsUse } from "./op-entry-cells.ts";

export const OP = "band_ladder";
export const OP_VERSION = 1;
export const FIELDS = ["english", "aer"];
/**
 * The register's mention keys (english.mention_patterns_<test>) and, for a test whose range the register holds, its range keys: [overall, bands].
 * Only register key names: a test is never named in this code, and the test a row names is the suffix of the one mention key that matches it.
 */
export const MENTION_KEYS: Record<string, [string, string] | null> = {
  "english.mention_patterns_ielts": ["english.overall_range", "english.overall_range"],
  "english.mention_patterns_pte": ["english.pte_range", "english.pte_range"],
  "english.mention_patterns_toefl_ibt": ["english.toefl_ibt_range", "english.toefl_ibt_band_range"],
  "english.mention_patterns_oet": ["english.oet_range", "english.oet_range"],
  "english.mention_patterns_celpip": null,
  "english.mention_patterns_cambridge": null,
};
const MENTION = "english.mention_patterns_";
const RANGE_KEYS = [...new Set(Object.values(MENTION_KEYS).flatMap((x) => x ?? []))];
export const KEYS: KeySpec[] = [
  { key: "english.observation_table_headers", kind: "text_list", required: false },  // "role=pattern": a header cell's role (required for english)
  { key: "english.tests", kind: "text_list", required: false },  // the tests a row label may name, as whole words (required for english)
  { key: "english.observation_minimum_patterns", kind: "pattern_list", required: false },  // a minimum for every band, {n} the score
  { key: "english.non_academic_patterns", kind: "regex_list", required: false },
  { key: "english.exclude_patterns", kind: "regex_list", required: false },
  ...Object.keys(MENTION_KEYS).map((key) => ({ key, kind: "regex_list" as const, required: false })),
  ...RANGE_KEYS.map((key) => ({ key, kind: "number_pair" as const, required: false })),
  { key: "aer.minimum_patterns", kind: "text_list", required: false },  // "<scale>=<regex>" (required for aer)
  { key: "aer.grade_scale_patterns", kind: "text_list", required: false },
];
// the two roles that are not a band; every other role a configured header line names is a band, in the order the lines give (the live rows name four)
const OVERALL = "overall", EVERY = "min_each";
const ROLE_NAME = /^[a-z][a-z_]*$/;
const NUM = "([0-9]+(?:[.][0-9]+)?)";  // the database function's number
const NUMBER = /^[0-9]+(?:[.][0-9]+)?$/;
const LEAD = /^([0-9]+(?:[.][0-9]+)?)(?=[^0-9.]|$)/;  // a number printed first in a cell
const lower = (s: string) => s.replace(/\s+/g, " ").trim().toLowerCase();
const words = (s: string) => " " + lower(s).replace(/[^\p{L}\p{N}]+/gu, " ").trim() + " ";  // the database function's whole-word form

type Bad = { ok: false; refusal: "RULE_VALUE_INVALID" | "RULE_KEY_MISSING"; key: string; detail?: string };
const list = (v: unknown): string[] => (Array.isArray(v) ? v.map(String).filter((x) => x.trim() !== "") : []);
/** A list of PostgreSQL patterns, each translated exactly (pgRegex) or the key is refused; ci: case ignored. */
function patterns(keys: Record<string, unknown>, key: string, ci: boolean, wrap: (p: string) => string = (p) => p): RegExp[] | Bad {
  const out: RegExp[] = [];
  for (const p of list(keys[key])) { const rx = pgRegex(wrap(p), ci, false); if (!rx) return { ok: false, refusal: "RULE_VALUE_INVALID", key, detail: "a pattern that does not translate exactly" }; out.push(rx) }
  return out;
}
const bad = (x: unknown): x is Bad => !!x && typeof x === "object" && (x as Bad).ok === false;

export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/html" && type !== "text/markdown") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const keys = req.rules.keys || {};
  const doc = new TextDecoder().decode(bytes);
  const tables = type === "text/html" ? htmlTables(doc) : markdownTables(doc);
  const spans: Span[] = [], unbacked: unknown[] = [];
  const spanOf = (t: Table, c: Cell, id: string): string => {
    const where = t.kind === "markdown" ? { stream: "lines" as const, row: t.lineOf![c.row], col: c.col } : { stream: "table" as const, table: t.id, row: c.row, col: c.col };
    if (!spans.some((s) => s.id === id)) spans.push({ id, kind: "cell", ...where, text: c.text, ...(c.hidden ? { hidden: true } : {}), ...(c.source ? { source: c.source } : {}) });
    return id;
  };
  return req.rules.field === "aer" ? boards(keys, tables, spans, unbacked, spanOf) : ladders(keys, tables, spans, unbacked, spanOf);
}

type SpanOf = (t: Table, c: Cell, id: string) => string;
type Refused = { reason: string; table: string; row: number; test?: string | null; role?: string; value?: number; range?: [number, number]; span: string; spans?: string[]; roles?: string[] };

function ladders(keys: Record<string, unknown>, tables: Table[], spans: Span[], unbacked: unknown[], spanOf: SpanOf): Record<string, unknown> {
  // the header roles: "role=pattern", the pattern a PostgreSQL pattern on the lower-case header (the database function's ~, case kept)
  const headerRules: { role: string; rx: RegExp }[] = [];
  const raw = list(keys["english.observation_table_headers"]);
  if (!raw.length) return { ok: false, refusal: "RULE_KEY_MISSING", key: "english.observation_table_headers" };
  for (const r of raw) {
    const at = r.indexOf("=");
    if (at < 1) continue;  // the database function skips a line with no role
    const role = r.slice(0, at);
    if (!ROLE_NAME.test(role)) continue;  // and a role that is not a role name
    const rx = pgRegex(r.slice(at + 1), false, false);
    if (!rx) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "english.observation_table_headers", detail: "a pattern that does not translate exactly" };
    headerRules.push({ role, rx });
  }
  const tests = list(keys["english.tests"]);
  if (!tests.length) return { ok: false, refusal: "RULE_KEY_MISSING", key: "english.tests" };
  const minimum = patterns(keys, "english.observation_minimum_patterns", false, (p) => p.split("{n}").join(NUM));
  const nonAcademic = patterns(keys, "english.non_academic_patterns", true, (p) => `\\m(?:${p})\\M`);
  const exclude = patterns(keys, "english.exclude_patterns", true, (p) => `\\m(?:${p})\\M`);
  for (const x of [minimum, nonAcademic, exclude]) if (bad(x)) return x;
  const bands = [...new Set(headerRules.map((r) => r.role).filter((r) => r !== OVERALL && r !== EVERY))];
  const mentions: { key: string; rx: RegExp[] }[] = [];
  for (const key of Object.keys(MENTION_KEYS)) { const rx = patterns(keys, key, true); if (bad(rx)) return rx; if (rx.length) mentions.push({ key, rx }) }
  for (const key of RANGE_KEYS) { const v = keys[key]; if (v != null && (Number((v as number[])[0]) > Number((v as number[])[1]))) return { ok: false, refusal: "RULE_VALUE_INVALID", key, detail: "lowest above highest" } }
  const range = (mention: string | null, band: boolean): [number, number] | null => {
    const k = mention ? MENTION_KEYS[mention]?.[band ? 1 : 0] : null; const v = k ? keys[k] as number[] | undefined : undefined;
    return Array.isArray(v) ? [Number(v[0]), Number(v[1])] : null;
  };
  // S3-Build QA 21 Dec 03:27: a heading that matches two distinct roles names neither (no lexical choice); its cells refuse the row as AMBIGUOUS
  const AMBIGUOUS_ROLE = "\u0000ambiguous";  // fixed: an internal marker, never a role name (ROLE_NAME refuses it)
  const rolesOf = (h: string) => [...new Set(headerRules.filter((r) => r.rx.test(lower(h))).map((r) => r.role))].sort();
  const roleOf = (h: string) => { const rs = rolesOf(h); return rs.length > 1 ? AMBIGUOUS_ROLE : rs[0] ?? null };
  const minimumIn = (text: string): { n: number; at: string } | "two" | null => {
    const found = new Set<string>();
    for (const rx of minimum as RegExp[]) for (const m of lower(text).matchAll(new RegExp(rx.source, rx.flags.replace("g", "") + "g"))) if (m[1] !== undefined) found.add(m[1]);
    if (found.size > 1) return "two";
    return found.size ? { n: Number([...found][0]), at: [...found][0] } : null;
  };
  const out: Record<string, unknown>[] = [], refusals: Refused[] = [];
  for (const t of tables) {
    const roles = t.header.map((h) => (h.text ? roleOf(h.text) : null));
    if (!roles.some((r) => r !== null)) continue;
    t.header.forEach((h, i) => { if (roles[i]) spanOf(t, h, `${t.id}.h${i}`) });
    for (const row of t.rows) {
      const label = row.filter((_, i) => !roles[i] && row[i]?.text).map((c) => c.text).join(" ");
      const labelCells = row.filter((c, i) => !roles[i] && c?.text);
      if (!labelCells.length) continue;
      const w = words(label);
      const named = tests.filter((x) => w.includes(words(x)));
      if (!named.length) continue;  // not a test's row (a sub-heading, a note)
      const rid = `${t.id}.r${row[0]?.row ?? 0}`;
      const labelSpan = spanOf(t, labelCells[0], `${rid}.c${labelCells[0].col}`);
      if (named.length > 1) { refusals.push({ reason: "AMBIGUOUS", table: t.id, row: row[0].row, span: labelSpan }); continue }
      if ((nonAcademic as RegExp[]).some((rx) => rx.test(label))) { refusals.push({ reason: "NON_ACADEMIC", table: t.id, row: row[0].row, span: labelSpan }); continue }
      if ((exclude as RegExp[]).some((rx) => rx.test(label))) { refusals.push({ reason: "EXCLUDED", table: t.id, row: row[0].row, span: labelSpan }); continue }
      const hit = mentions.filter((m) => m.rx.some((rx) => rx.test(label))).map((m) => m.key);
      const code = hit.length === 1 ? hit[0] : null;
      const ladder: Record<string, unknown> = { test: named[0], test_code: code ? code.slice(MENTION.length) : null, table: t.id, row: row[0].row, overall: null,
        bands: Object.fromEntries(bands.map((b) => [b, null])), every_band: null };
      const sp: Record<string, string> = { test: labelSpan };
      let refused: Refused | null = null;
      const check = (role: string, n: number, span: string) => {
        const r = range(code, role !== OVERALL);
        if (r && !refused && (n < r[0] || n > r[1])) refused = { reason: "VALUE_OUT_OF_RANGE", table: t.id, row: row[0].row, test: named[0], role, value: n, range: r, span };
      };
      const every = (text: string, span: string, from: string) => {
        const m = minimumIn(text);
        if (m === "two") { refused ??= { reason: "AMBIGUOUS", table: t.id, row: row[0].row, test: named[0], role: from, span }; return }
        if (!m) return;
        if (ladder.every_band !== null && ladder.every_band !== m.n) { refused ??= { reason: "AMBIGUOUS", table: t.id, row: row[0].row, test: named[0], role: "every_band", span }; return }
        ladder.every_band = m.n; sp.every_band = span; check("every_band", m.n, span);
      };
      // S3-Build QA 21 Dec 03:27: two columns of one role with different values refuse the row as AMBIGUOUS with both spans (never the last one read)
      const seen: Record<string, { n: number; span: string }> = {};
      const conflict = (role: string, n: number, span: string, row: number): boolean => {
        const was = seen[role];
        if (was && was.n !== n) { refused ??= { reason: "AMBIGUOUS", table: t.id, row, test: named[0], role, span: was.span, spans: [was.span, span] }; return true }
        seen[role] ??= { n, span }; return false;
      };
      for (const [i, c] of row.entries()) {
        const role = roles[i]; if (!role || !c?.text) continue;
        const id = spanOf(t, c, `${rid}.c${i}`);
        if (role === AMBIGUOUS_ROLE) { refused ??= { reason: "AMBIGUOUS", table: t.id, row: c.row, test: named[0], span: id, roles: rolesOf(t.header[i].text) }; continue }
        let n: number | null = null;
        if (NUMBER.test(c.text)) n = Number(c.text);
        else if ((role === OVERALL || role === EVERY) && LEAD.test(c.text)) { n = Number(LEAD.exec(c.text)![1]); every(c.text.slice(LEAD.exec(c.text)![0].length), id, role) }
        if (n === null) { refused ??= { reason: "VALUE_NOT_A_NUMBER", table: t.id, row: c.row, test: named[0], role, span: id }; continue }
        if (role !== EVERY && conflict(role, n, id, c.row)) continue;
        if (role === OVERALL) { if (ladder.overall === null) { ladder.overall = n; sp.overall = id } }
        else if (role === EVERY) { if (ladder.every_band !== null && ladder.every_band !== n) refused ??= { reason: "AMBIGUOUS", table: t.id, row: c.row, test: named[0], role, span: id }; ladder.every_band = n; sp.every_band = id }
        else if ((ladder.bands as Record<string, number | null>)[role] == null) { (ladder.bands as Record<string, number | null>)[role] = n; sp[role] = id }
        check(role, n, id);
      }
      every(label, labelSpan, "label");
      if (refused) { refusals.push(refused); continue }
      if (ladder.overall === null && ladder.every_band === null && bands.every((b) => (ladder.bands as Record<string, unknown>)[b] === null)) continue;
      ladder.range = range(code, false) ? "checked" : "not_configured";
      ladder.spans = sp;
      out.push(ladder);
    }
  }
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: out.length || refusals.length ? null : "NO_MATCH", ladders: out, boards: [], refusals } };
}

function boards(keys: Record<string, unknown>, tables: Table[], spans: Span[], unbacked: unknown[], spanOf: SpanOf): Record<string, unknown> {
  if (!list(keys["aer.minimum_patterns"]).length) return { ok: false, refusal: "RULE_KEY_MISSING", key: "aer.minimum_patterns" };
  const refused = entryMinimumsUse(keys["aer.minimum_patterns"], keys["aer.grade_scale_patterns"] ?? null);
  if (refused.length) return { ok: false, refusal: "RULE_VALUE_INVALID", key: list(keys["aer.minimum_patterns"]).includes(refused[0]) ? "aer.minimum_patterns" : "aer.grade_scale_patterns", detail: "not <kind>=<regex>" };
  const out: Record<string, unknown>[] = [];
  for (const t of tables) {
    if (t.header.length < 2 || !t.header[0]) continue;
    const found: Record<string, unknown>[] = [];
    for (const row of t.rows) {
      const label = row[0]?.text ?? "";
      if (!label) continue;
      for (let col = 1; col < t.header.length; col++) {
        const c = row[col]; if (!c?.text || !t.header[col]?.text) continue;
        const m = entryCellMinimum(c.text);
        if (!m) continue;
        const rid = `${t.id}.r${c.row}`;
        found.push({ table: t.id, row: c.row, column: col, board_as_printed: t.header[col].text, board_span: spanOf(t, t.header[col], `${t.id}.h${col}`),
          row_label: label, row_label_span: spanOf(t, row[0], `${rid}.c0`), minimum_as_printed: m.grade, value: m.value, scale: m.scale,
          ...(m.out_of != null ? { out_of: m.out_of } : {}), span: spanOf(t, c, `${rid}.c${col}`), at: [m.start, m.end] });
        if (c.text.slice(m.start, m.end).trim() !== m.grade) unbacked.push({ span: `${rid}.c${col}` });
      }
    }
    out.push(...found);
  }
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: out.length ? null : "NO_MATCH", ladders: [], boards: out, refusals: [] } };
}
