// CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1; named in release 280 §2 on the Platform Admin's answer of 27 Dec 2026, "Use the
// faculty fee", recorded in V743-DECISION-AUTHORITY.md). A registered fee list whose basis is a whole-course total may print its amounts by group
// (for example a faculty), not by course: one row per group, one amount column per registered length. This reads such a list and nothing else:
//   - the courses of each group row are the university's own configuration, fees.schedule_group_row_codes ("CODE=row label"), never guessed;
//   - each amount column is configured with the registered length it is for, fees.schedule_group_columns ("weeks=header pattern"), and is found by
//     its printed header words; a column whose header matches no entry, or two entries, is never read;
//   - a group row is read only when its first cell is exactly the configured row label, printed once in the list's own table(s);
//   - every (course, column) pair becomes one candidate row with the whole printed row as its quote; the column the course takes is chosen after this
//     read by its registered length (svc_fee_schedule_group_pick_v1), and the verified apply proves the rest (the course's own page prints the group,
//     the amount is in its column, the registered length equals the column's).
// Nothing is divided, annualised or scaled. No university, faculty, course, word or amount is written here (RULE 0 §5 and §7): only how to read.
export type GroupColumn = { weeks: number; rx: RegExp; entry: string };
export type GroupRules = { rowCodes: Map<string, string>; columns: GroupColumn[] };
export type GroupRow = { course_cricos: string; title: string; amount: number; raw: string; group_row: string; group_column: string; group_cell: number;
  group_weeks: number };
export type GroupHeld = { codes: string[]; reason: string };

const flat = (x: string) => String(x ?? "").replace(/\s+/g, " ").trim();
const texts = (v: unknown): string[] => (Array.isArray(v) ? v.map((x) => String(x)).filter((x) => x.trim()) : []);
const entry = (e: string): [string, string] | null => {
  const at = e.indexOf("=");
  if (at < 1) return null;
  const k = e.slice(0, at).trim(), v = e.slice(at + 1).trim();
  return k && v ? [k, v] : null;
};
/** How "key=pattern" entries are compiled: the worker hands in its one compiler (periodPatternMap, PostgreSQL fragments read as JavaScript). */
export type EntryCompiler = (entries: string[]) => Record<string, RegExp[]>;
const wholeNumber = (k: string) => Number.isSafeInteger(Number(k)) && Number(k) > 0 && String(Number(k)) === k;

/**
 * The group rules from their two rule key values. null: neither is set (the list is not read by group). Otherwise both must be set and valid: a code
 * named twice, a column length named twice, an entry without "=" or a pattern that does not compile refuses the whole configuration by name.
 */
export function groupRulesFrom(rowCodes: unknown, columns: unknown, compile: EntryCompiler): { ok: true; rules: GroupRules } | { ok: false; reason: string } | null {
  const rc = texts(rowCodes), cl = texts(columns);
  if (!rc.length && !cl.length) return null;
  if (!rc.length) return { ok: false, reason: "RULE_KEY_MISSING:fees.schedule_group_row_codes" };
  if (!cl.length) return { ok: false, reason: "RULE_KEY_MISSING:fees.schedule_group_columns" };
  const map = new Map<string, string>();
  for (const e of rc) {
    const kv = entry(e);
    if (!kv || kv[0].split(" ").length > 1) return { ok: false, reason: "RULE_VALUE_INVALID:fees.schedule_group_row_codes" };
    const code = kv[0].toUpperCase();
    if (map.has(code)) return { ok: false, reason: "RULE_VALUE_INVALID:fees.schedule_group_row_codes:code_twice" };
    map.set(code, flat(kv[1]));
  }
  const cols: GroupColumn[] = [];
  for (const e of cl) {
    const kv = entry(e);
    const weeks = kv && wholeNumber(kv[0]) ? Number(kv[0]) : NaN;
    if (!kv || !(weeks > 0)) return { ok: false, reason: "RULE_VALUE_INVALID:fees.schedule_group_columns" };
    if (cols.some((c) => c.weeks === weeks)) return { ok: false, reason: "RULE_VALUE_INVALID:fees.schedule_group_columns:length_twice" };
    const rx = compile([e])[kv[0]]?.[0];
    if (!rx) return { ok: false, reason: "RULE_VALUE_INVALID:fees.schedule_group_columns:pattern" };  // an entry the compiler cannot read
    cols.push({ weeks, rx, entry: e });
  }
  return { ok: true, rules: { rowCodes: map, columns: cols } };
}

/**
 * Reads the group rows of one list. rows: the list's table rows (cells joined with " | "), heads: each row's own table header row in the same form
 * (htmlRows). codes: the registration's listed codes (none: every configured code). cells and range: the university's amount cell patterns and range.
 */
export function readGroupRows(p: { rows: string[]; heads: (string | undefined)[]; codes?: string[]; cells: RegExp[]; range: [number, number]; rules: GroupRules }):
  { rows: GroupRow[]; held: GroupHeld[] } {
  const targets = (p.codes?.length ? p.codes : [...p.rules.rowCodes.keys()]).map((c) => c.toUpperCase());
  const held: GroupHeld[] = [];
  const hold = (codes: string[], reason: string) => { if (codes.length) held.push({ codes: [...codes].sort(), reason }) };
  const byLabel = new Map<string, string[]>();
  hold(targets.filter((c) => !p.rules.rowCodes.has(c)), "GROUP_CODE_NOT_CONFIGURED");
  for (const c of targets) { const l = p.rules.rowCodes.get(c); if (l) byLabel.set(l, [...(byLabel.get(l) || []), c]) }
  const out: GroupRow[] = [];
  for (const [label, codes] of [...byLabel].sort((a, b) => a[0].localeCompare(b[0]))) {
    const at = p.rows.map((r, i) => (flat(r.split(" | ")[0] ?? "") === label ? i : -1)).filter((i) => i >= 0);
    if (at.length !== 1) { hold(codes, at.length ? "GROUP_ROW_NOT_UNIQUE" : "GROUP_ROW_NOT_PRINTED"); continue; }
    const raw = p.rows[at[0]], head = p.heads[at[0]];
    const cells = raw.split(" | ").map((x) => x.trim());
    const headCells = String(head ?? "").split(" | ").map((x) => x.trim());
    if (!head || headCells.length !== cells.length) { hold(codes, "GROUP_ROW_CELLS_DIFFER_FROM_HEADER"); continue; }
    // each configured column: exactly one header cell (never the row label's own column) matches its pattern, and no header cell matches two entries
    const picks = p.rules.columns.map((col) => ({ col, idx: headCells.map((h, i) => (i > 0 && col.rx.test(h) ? i : -1)).filter((i) => i >= 0) }));
    const taken = picks.flatMap((x) => x.idx);
    if (new Set(taken).size !== taken.length) { hold(codes, "GROUP_COLUMN_AMBIGUOUS"); continue; }
    const rowsOfLabel: GroupRow[] = [];
    for (const { col, idx } of picks) {
      if (idx.length !== 1) { hold(codes, `GROUP_COLUMN_NOT_PRINTED:${col.weeks}`); continue; }
      const cell = cells[idx[0]];
      if (!p.cells.some((r) => r.test(cell))) { hold(codes, `GROUP_AMOUNT_UNREAD:${col.weeks}`); continue; }
      const amount = Number(cell.replace(/\/.*$/, "").replace(/[^0-9.]/g, ""));
      if (!(amount >= p.range[0] && amount <= p.range[1])) { hold(codes, `GROUP_AMOUNT_OUT_OF_RANGE:${col.weeks}`); continue; }
      for (const code of codes) rowsOfLabel.push({ course_cricos: code, title: label, amount, raw, group_row: label, group_column: headCells[idx[0]],
        group_cell: idx[0] + 1, group_weeks: col.weeks });
    }
    out.push(...rowsOfLabel);
  }
  // the rows of one code stay together (the apply is cut only between codes)
  out.sort((a, b) => a.course_cricos.localeCompare(b.course_cricos) || a.group_weeks - b.group_weeks);
  return { rows: out, held };
}
