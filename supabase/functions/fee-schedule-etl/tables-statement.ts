// CF-247 s2363 FeeSchedule-YearFromTablesStatement (COORD-S1 releases 648 and 651).
// A fee list that gives its year and its audience once, in one sentence of its own, for the tables that follow it. The tables themselves print neither, and
// their amount column prints the period in the university's own short form. Every wording is configuration: the sentence (fees.schedule_tables_statement_patterns),
// the wording of another audience (fees.schedule_other_audience_patterns), the period (fees.period_patterns) and the amount heading (the registration's own).
// Nothing here names a university, a code, a year or a word of one list.
//
// The read works on the words' printed places, never on joined lines: a page set in columns joins the words of two columns into one line, so a sentence of the
// first column may stand on a lower line than a table of the second column that follows it.
//   - the sentence: exactly one printed line of the list matches a configured pattern (with the list's year in {year}); it states the international audience and
//     the fee itself, prints no other year and names no other audience;
//   - "follows": a later page; or, on the same page, a column that starts to the right of the sentence's end, or a lower line that does not start left of it;
//   - a named course: its code is printed once in the whole list, as a cell of its own, and follows the sentence;
//   - its amount: the one amount cell between its code and the next code of the line; the nearest words above that amount in its own column that are not an amount
//     are exactly the registration's amount heading, and that heading states the registration's period;
//   - nothing that follows the sentence, up to the course's page, names another audience or prints another year.
// Anything else is held with its reason; nothing is guessed.
export type Cell = { x: number; y: number; w: number; h: number; s: string };
export type StatementRules = { patterns: string[]; other: RegExp[]; period: RegExp | null; header?: string; cells: RegExp[]; range: [number, number]; floors?: Record<string, number>; exclude: RegExp[] };
export type StatementRow = { course_cricos: string; title: string; amount: number; raw: string; block: string };
export type StatementResult = { context: string | null; reason?: string; rows: StatementRow[]; rejected: string[]; held: { codes: string[]; reason: string }[] };
type Place = Cell & { page: number };

const CODE_CELL = /^\d{6}[0-9A-Z]$/;
const YEARS = /(?<![0-9A-Za-z])20[0-9]{2}(?![0-9A-Za-z])/g;
const flat = (v: string) => String(v ?? "").replace(/\s+/g, " ").trim();
const lineOf = (c: Cell) => Math.round(c.y / 2) * 2;  // the same two-unit line as the worker's rows

// a rule is checked by the database when it is set: its word edges and blanks are read here as JavaScript writes them (as fees.period_patterns are)
const jsForm = (p: string) => p.replace(/\[\[:space:\]\]/g, "\\s").replace(/\\[mMy]/g, "\\b");

export function tablesStatementConfigured(patterns: string[] | null | undefined): boolean {
  return Array.isArray(patterns) && patterns.length > 0;
}
// the printed lines of one column: cells of one line whose gap is no wider than a word space are one text (a sentence may be stored in pieces)
function segments(pages: { page: number; cells: Cell[] }[]): Place[] {
  const out: Place[] = [];
  for (const p of pages) {
    const lines = new Map<number, Cell[]>();
    for (const c of p.cells) if (flat(c.s)) lines.set(lineOf(c), [...(lines.get(lineOf(c)) ?? []), c]);
    for (const cells of lines.values()) {
      let last: Place | null = null;
      for (const c of [...cells].sort((a, b) => a.x - b.x)) {
        if (last && c.x - (last.x + last.w) <= Math.max(c.h, last.h) * 0.6) {  // fixed: a word space, as a share of the letter height
          last.s = flat(last.s + " " + c.s); last.w = Math.max(last.w, c.x + c.w - last.x); last.h = Math.max(last.h, c.h);
        } else { last = { ...c, s: flat(c.s), page: p.page }; out.push(last); }
      }
    }
  }
  return out;
}
export function followsStatement(s: Place, c: Place): boolean {
  if (c.page !== s.page) return c.page > s.page;
  return c.x >= s.x + s.w || (lineOf(c) < lineOf(s) && c.x >= s.x);
}

export function tablesStatementRead(pages: { page: number; cells?: Cell[] }[], codes: string[], feeYear: number, r: StatementRules): StatementResult {
  const out: StatementResult = { context: null, rows: [], rejected: [], held: [] };
  const no = (reason: string) => ({ ...out, reason });
  const year = String(feeYear), header = flat(r.header ?? "");
  if (!/^\d{4}$/.test(year)) return no("YEAR_INVALID");
  if (!codes.length) return no("STATEMENT_LIST_NAMES_NO_CODES");
  if (r.patterns.some((p) => !p.includes("{year}"))) return no("STATEMENT_RULE_NEEDS_YEAR");
  if (!r.other.length) return no("STATEMENT_NEEDS_OTHER_AUDIENCE_WORDS");
  if (!header) return no("STATEMENT_NEEDS_AMOUNT_HEADING");
  if (!r.period || !r.period.test(header)) return no("STATEMENT_PERIOD_UNPROVED");
  if (!pages.length || pages.some((p) => !Array.isArray(p.cells))) return no("STATEMENT_NEEDS_PRINTED_PLACES");
  const placed = pages as { page: number; cells: Cell[] }[];
  const all = segments(placed);
  const otherYear = (t: string) => (t.match(YEARS) ?? []).some((y) => y !== year);
  const bad = (t: string) => otherYear(t) || r.other.some((p) => p.test(t));
  // the sentence, once
  const withYear = (y: string) => r.patterns.map((p) => new RegExp(jsForm(p).split("{year}").join(y), "i"));
  let said: Place[];
  try { said = all.filter((s) => withYear("20[0-9]{2}").some((p) => p.test(s.s))); } catch { return no("STATEMENT_RULE_INVALID"); }
  if (said.length !== 1) return no(said.length ? "STATEMENT_NOT_ONE" : "STATEMENT_NOT_PRINTED");
  const st = said[0];
  if (!withYear(year).some((p) => p.test(st.s)) || !(st.s.match(YEARS) ?? []).includes(year) || otherYear(st.s)) return no("STATEMENT_OTHER_YEAR");
  if (!/\binternational\b/i.test(st.s) || r.other.some((p) => p.test(st.s))) return no("STATEMENT_NOT_THE_AUDIENCE");
  if (!/\b(tuition|fees?)\b/i.test(st.s)) return no("STATEMENT_NOT_ABOUT_FEES");
  out.context = `${st.s}\n${header}`;

  const cellsOf = (page: number) => placed.find((p) => p.page === page)!.cells.filter((c) => flat(c.s)).map((c) => ({ ...c, s: flat(c.s), page }));
  const isAmount = (t: string) => r.cells.some((p) => p.test(t));
  for (const code of [...new Set(codes)]) {
    const hold = (reason: string) => { out.held.push({ codes: [code], reason }); };
    const printed = all.reduce((n, s) => n + (s.s.match(/\b\d{6}[0-9A-Z]\b/g) ?? []).filter((x) => x === code).length, 0);
    if (printed !== 1) { hold(printed ? "CODE_NOT_UNIQUE_IN_LIST" : "CODE_NOT_PRINTED"); continue; }
    const at = placed.flatMap((p) => cellsOf(p.page)).find((c) => c.s === code);
    if (!at) { hold("CODE_NOT_A_CELL_OF_ITS_OWN"); continue; }
    if (!followsStatement(st, at)) { hold("ROW_BEFORE_STATEMENT"); continue; }
    if (all.some((s) => s !== st && s.page <= at.page && followsStatement(st, s) && bad(s.s))) { hold("OTHER_AUDIENCE_OR_YEAR_AFTER_STATEMENT"); continue; }
    const page = cellsOf(at.page), line = page.filter((c) => lineOf(c) === lineOf(at)).sort((a, b) => a.x - b.x);
    const raw = line.map((c) => c.s).join(" | "), k = line.indexOf(line.find((c) => c.x === at.x && c.s === code)!);
    const next = line.findIndex((c, i) => i > k && CODE_CELL.test(c.s)), before = line.slice(0, k).map((c) => CODE_CELL.test(c.s)).lastIndexOf(true);
    const amounts = line.slice(k + 1, next < 0 ? line.length : next).filter((c) => isAmount(c.s));
    if (amounts.length !== 1) { hold(amounts.length ? "ROW_AMOUNT_NOT_ONE" : "ROW_AMOUNT_NOT_PRINTED"); continue; }
    const a = amounts[0];
    // the nearest words above the amount in its own column
    const above = page.filter((c) => lineOf(c) > lineOf(a) && c.x < a.x + a.w && c.x + c.w > a.x && !isAmount(c.s)).sort((p, q) => p.y - q.y)[0];
    if (!above || above.s.toLowerCase() !== header.toLowerCase()) { hold("AMOUNT_HEADING_NOT_ABOVE_AMOUNT"); continue; }
    if (!followsStatement(st, above)) { hold("AMOUNT_HEADING_BEFORE_STATEMENT"); continue; }
    const own = line.slice(before + 1, k).filter((c) => !isAmount(c.s)), text = own.map((c) => c.s).join(" ");
    const title = own.map((c) => c.s).filter((s) => /[A-Za-z]{3,}.*\s/.test(s)).pop() ?? "";
    if (r.exclude.some((p) => p.test(text))) { out.rejected.push(raw); continue; }
    const amount = Number(a.s.replace(/\/.*$/, "").replace(/[^0-9.]/g, ""));
    if (!(amount >= (r.floors?.[code] ?? r.range[0]) && amount <= r.range[1])) { out.rejected.push(raw); continue; }
    out.rows.push({ course_cricos: code, title, amount, raw, block: out.context });
  }
  return out;
}
