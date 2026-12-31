// CF-247 s2349 FeeSchedule-RegisterWithoutCricos, part (b) (COORD-S1 release 573 section 5): a fee list whose rows carry the course's name and no code, read under one named year column.
//   - Only a table whose header row prints the registration's amount header in exactly one cell is read; that cell is the column, and the first cell of a row is the course's name;
//   - a row needs as many cells as its header, and one configured amount in the column. The whole printed row is its quote;
//   - which course a name is, that the row is one printed line of the stored text, that every cell belongs to a year of the heading and that the name stands on one row only is proved by the
//     database, before anything is written (security.fee_schedule_title_row_check_v1). A row that fails here or there is held with its reason.
// The year is proved by the named column. The audience and the period are proved by one line of the same stored copy, and the receipt carries that line with the heading.
// No university, country, course, word or amount is written here (RULE 0 section 5 and 7): only how to read.
import { cellText } from "./html-rows.ts";

export type TitleRow = { course_cricos: string; title: string; amount: number; raw: string };
export type TitleHeld = { codes: string[]; reason: string };
const flat = (x: string) => String(x ?? "").replace(/\s+/g, " ").trim();
const cellsOf = (tr: string) => [...tr.matchAll(/<t[hd]\b[^>]*>([\s\S]*?)<\/t[hd]>/gi)].map((m) => cellText(m[1]));

/** The rows of every table that prints the named column once. held names a row by its first cell. */
export function readTitleRows(p: { html: string; column: string; cells: RegExp[]; range: [number, number]; exclude: RegExp[] }): { rows: TitleRow[]; held: TitleHeld[]; tables: number; heading: string | null } {
  const want = flat(p.column).toLowerCase(), rows: TitleRow[] = [], why = new Map<string, string[]>();
  const hold = (name: string, reason: string) => why.set(reason, [...(why.get(reason) || []), name]);
  let tables = 0, heading: string | null = null;
  for (const tb of [...p.html.matchAll(/<table\b[\s\S]*?<\/table>/gi)].map((m) => m[0])) {
    const trs = [...tb.matchAll(/<tr\b[\s\S]*?<\/tr>/gi)].map((m) => cellsOf(m[0])).filter((c) => c.some((x) => x !== ""));
    const head = trs[0] ?? [], at = head.map((h, i) => (flat(h).toLowerCase().includes(want) ? i : -1)).filter((i) => i >= 0);
    if (!want || !at.length) continue;
    const names = trs.slice(1).map((c) => c[0] ?? "");
    if (at.length > 1 || at[0] === 0) { names.forEach((n) => hold(n, "YEAR_COLUMN_NOT_ONE")); continue; }
    tables++; heading ??= head.filter((h) => h !== "").join(" ");
    for (const c of trs.slice(1)) {
      const name = c[0] ?? "", cell = c[at[0]] ?? "";
      if (!name) { hold("", "ROW_WITHOUT_NAME"); continue; }
      if (c.length !== head.length) { hold(name, "ROW_CELLS_DIFFER_FROM_HEADER"); continue; }
      if (p.exclude.some((r) => r.test(name))) { hold(name, "TITLE_EXCLUDED"); continue; }
      if (!p.cells.some((r) => r.test(cell))) { hold(name, "AMOUNT_UNREAD"); continue; }
      const amount = Number(cell.replace(/\/.*$/, "").replace(/[^0-9.]/g, ""));
      if (!(amount >= p.range[0] && amount <= p.range[1])) { hold(name, "AMOUNT_OUT_OF_RANGE"); continue; }
      rows.push({ course_cricos: "", title: name, amount, raw: c.filter((x) => x !== "").join(" ") });
    }
  }
  // a name on two rows is no row's name: both are held (the database counts again on the stored text)
  const key = (x: string) => x.toLowerCase().replace(/[^\p{L}\p{N}]/gu, ""), n = new Map<string, number>();
  for (const r of rows) n.set(key(r.title), (n.get(key(r.title)) ?? 0) + 1);
  for (const r of rows) if (n.get(key(r.title))! > 1) hold(r.title, "NAME_ON_TWO_ROWS");
  return { rows: rows.filter((r) => n.get(key(r.title)) === 1), held: [...why].map(([reason, codes]) => ({ codes: [...new Set(codes)].sort(), reason })), tables, heading };
}

/**
 * What the receipt cites: the line of the same copy that names the international audience, the fee and the registration's period, with no other year and no other audience; then the
 * heading that prints the named year. null: not proved, and nothing is read. audience: the university's own fees.schedule_document_audience_patterns.
 */
export function titleYearContext(p: { lines: string[]; heading: string | null; year: number; period: RegExp | null; audience: RegExp[]; other: RegExp[] }): string | null {
  const years = (x: string) => (x.match(/(?<![0-9A-Za-z])20[0-9]{2}(?![0-9A-Za-z])/g) ?? []) as string[], y = String(p.year);
  if (!p.heading || !p.period || !years(p.heading).includes(y) || p.other.some((r) => r.test(p.heading!))) return null;
  const line = p.lines.find((l) => l.length <= 400 && p.period!.test(l) && l.match(/\b(tuition|fees?)\b/i) && (l.match(/\binternational\b/i) || p.audience.some((r) => r.test(l)))  // fixed: a sentence, not a page
    && !p.other.some((r) => r.test(l)) && years(l).every((s) => s === y));
  return line ? `${line}\n${p.heading}` : null;
}
