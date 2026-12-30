// Untether-Core C1 operation 1: fee-schedule block (UNTETHER-01 phase 3; COORD-S1 UI-6 B order 1; feeds C3 slice 1, release 54).
// What it reads: the rows of one stored fee schedule (a PDF, HTML or Markdown capture turned into rows by ops/rows.ts) for one registration's fee year,
// period and listed codes. What it returns: the fee rows read, the rows rejected and the codes held, each with the line it came from, and the
// year/audience/table proof. It is the reading half of supabase/functions/fee-schedule-etl (v0.9.30: parseRows, scheduleRules, cellCodes,
// documentAudienceLine, schedulePeriodRx, retainedScheduleYearContext, scheduleTableScope, tableBlockProvenance, split-block.ts), with every wording
// and pattern those functions held moved to reader rule keys (RULE 0 §5 and §7): nothing here names a university, a code scheme, a currency, a period
// word, an audience or a fee word. Kept in code only: markup handling and a four-digit year token (fixed: a calendar year is four digits).
// The behaviour rules carried over unchanged:
//   - PR-A A5: an amount is kept as printed with the registration's period, never converted;
//   - a row printing a range is skipped; a code with two different amounts is skipped; one row per code;
//   - s2010: a multi-code cell gives one row per code with the row's amount; a code from it printed elsewhere, or a cell of several codes beside text, is held;
//   - s2000/s2005/s2007/s2012/s2021: the year, the fee word and the period are proved by the table's own heading; the audience by that heading or the
//     document's opening; a heading naming another audience or year fails closed; an amount header declared by the registration picks its own table;
//   - s2013/s2017/s2020: a listed-code schedule reads only the proven table block; codes not printed exactly once there, or on a contradicting row, are held;
//   - s2061: a split-block list is read block by block; year and audience come from the document's opening.
// No imports beyond ./contract.ts: the same module runs in the container (Deno) and in the specs (Node).
import { canonicalJson, sha256Hex, type KeySpec } from "./op-contract.ts";

export const OP = "fee_schedule_block";
export const OP_VERSION = 1;

/** The reader rule keys this operation reads (pipeline.reader_rule_keys). NEW marks a key S1-Build registers before qualification. */
export const KEYS: KeySpec[] = [
  { key: "all.cricos_code_patterns", kind: "regex_list", required: true },            // a registry code as a whole cell (anchored)
  { key: "fees.schedule_amount_cell_patterns", kind: "regex_list", required: true },
  { key: "fees.schedule_amount_range", kind: "number_pair", required: true },
  { key: "fees.schedule_range_patterns", kind: "regex_list", required: true },          // NEW: a printed range of amounts (skipped, never one fee)
  { key: "fees.schedule_amount_marker_patterns", kind: "regex_list", required: true },  // NEW: a line carrying an amount is a data line, never a heading
  { key: "fees.schedule_heading_fee_patterns", kind: "regex_list", required: true },    // NEW: the fee word a table heading prints
  { key: "fees.schedule_heading_audience_patterns", kind: "regex_list", required: true },  // NEW: the audience a table heading states itself
  { key: "fees.schedule_period_heading_patterns", kind: "text_list", required: true },  // NEW: "period=pattern", how a heading states each period
  { key: "fees.schedule_table_end_patterns", kind: "regex_list", required: true },      // NEW: a non-data line that opens the next table
  { key: "fees.schedule_exclude_title_patterns", kind: "regex_list", required: false },
  { key: "fees.schedule_document_audience_patterns", kind: "regex_list", required: false },
  { key: "fees.schedule_other_audience_patterns", kind: "regex_list", required: false },
  { key: "fees.period_patterns", kind: "text_list", required: false },                  // the university's own extra periods (first_year …)
  { key: "fees.schedule_block_year_patterns", kind: "text_list", required: false },
  { key: "fees.schedule_block_fee_patterns", kind: "text_list", required: false },
  { key: "fees.schedule_block_heading_patterns", kind: "regex_list", required: false },
  { key: "fees.schedule_block_end_patterns", kind: "regex_list", required: false },
  { key: "fees.schedule_inline_amount_patterns", kind: "regex_list", required: false },  // NEW: the amount after a split-block fee label (one capture group)
  { key: "fees.schedule_amount_footnote_patterns", kind: "regex_list", required: false },  // NEW: an amount cell with a footnote mark (group 1 is kept)
  { key: "fees.schedule_bare_amount_patterns", kind: "regex_list", required: false },     // NEW: a cell that is wholly a bare amount
  { key: "fees.schedule_bare_amount_prefix", kind: "text_list", required: false },        // NEW: the sign a bare-amount registration adds to such a cell
  { key: "fees.schedule_amount_unit_patterns", kind: "text_list", required: true },       // NEW (QA-1 07:06): "period=pattern", the unit an amount cell prints
  { key: "fees.schedule_not_fee_year_patterns", kind: "regex_list", required: false },   // registered by s2189 (release 212 §2 case 4): a printed phrase whose year is not a fee year (an issue date)
  { key: "fees.schedule_own_code_cell_patterns", kind: "regex_list", required: false },  // registered by s2225 (release 287 §1): the university's own course code as a whole list cell
];

const YEAR = /\b20[0-9]{2}\b/g;  // fixed: a four-digit calendar year token
const yearsIn = (t: string) => t.match(YEAR) ?? [];
// s2189 (Untether-Core, release 212 §2 case 4): the years a line states as a fee year: each phrase the university's own
// fees.schedule_not_fee_year_patterns matches (for example a printed issue date) is taken out first. With no value set, every year counts, as before.
// Read by provenWindows, boundary and the row check only; a year after a month name is never skipped in general (no pattern is held in code).
const feeYearsIn = (R: FeeRules, t: string) => yearsIn(R.notYear.reduce((x, p) => x.replace(p, " "), t));

/** The compiled rules (from rule key values only). */
export type FeeRules = {
  codeCell: RegExp[]; codeText: RegExp; cells: RegExp[]; range: [number, number]; rangeText: RegExp[]; marker: RegExp[]; headFee: RegExp[]; headAudience: RegExp[];
  periodHeading: Record<string, RegExp[]>; amountUnit: Record<string, RegExp[]>; tableEnd: RegExp[]; exclude: RegExp[]; docAudience: RegExp[]; otherAudience: RegExp[]; periodPatterns: Record<string, RegExp[]>; notYear: RegExp[];
  ownCell: RegExp[];  // s2225 (release 287 §1): the university's own course code as a whole cell, read only for a registration whose rows are keyed by it
  split: { yearPatterns: string[]; feePatterns: string[]; headingPatterns: RegExp[]; endPatterns: RegExp[]; amount: RegExp[] } | null;
};
const list = (v: unknown): string[] => (Array.isArray(v) ? v.map(String).filter((x) => x.trim()) : []);
const rxs = (v: unknown, flags = "i"): RegExp[] => list(v).map((x) => new RegExp(x, flags));
/** "period=pattern" entries (PostgreSQL fragments are accepted: [[:space:]] and \m \M \y become their JavaScript forms) by period. */
export function periodMap(v: unknown): Record<string, RegExp[]> {
  const out: Record<string, RegExp[]> = {};
  for (const e of list(v)) {
    const at = e.indexOf("="), period = e.slice(0, at).trim(), body = e.slice(at + 1).trim();
    if (at < 1 || !body) continue;
    try { (out[period] ||= []).push(new RegExp(body.replace(/\[\[:space:\]\]/g, "\\s").replace(/\[\[:alpha:\]\]/g, "A-Za-z").replace(/\\[mMy]/g, "\\b"), "i")); } catch { /* an invalid entry reads nothing */ }
  }
  return out;
}
export function compileRules(keys: Record<string, unknown>): FeeRules {
  const codeCell = rxs(keys["all.cricos_code_patterns"], "");
  const codeText = codeTextOf(codeCell);
  const range = list(keys["fees.schedule_amount_range"]).map(Number);
  const feeP = list(keys["fees.schedule_block_fee_patterns"]);
  return {
    codeCell, codeText, cells: rxs(keys["fees.schedule_amount_cell_patterns"]), range: [range[0], range[1]],
    rangeText: rxs(keys["fees.schedule_range_patterns"]), marker: rxs(keys["fees.schedule_amount_marker_patterns"]),
    headFee: rxs(keys["fees.schedule_heading_fee_patterns"]), headAudience: rxs(keys["fees.schedule_heading_audience_patterns"]),
    periodHeading: periodMap(keys["fees.schedule_period_heading_patterns"]), amountUnit: periodMap(keys["fees.schedule_amount_unit_patterns"]), tableEnd: rxs(keys["fees.schedule_table_end_patterns"]),
    exclude: rxs(keys["fees.schedule_exclude_title_patterns"]), docAudience: rxs(keys["fees.schedule_document_audience_patterns"]),
    otherAudience: rxs(keys["fees.schedule_other_audience_patterns"]), periodPatterns: periodMap(keys["fees.period_patterns"]),
    notYear: rxs(keys["fees.schedule_not_fee_year_patterns"], "gi"), ownCell: rxs(keys["fees.schedule_own_code_cell_patterns"], ""),
    split: feeP.length ? { yearPatterns: list(keys["fees.schedule_block_year_patterns"]), feePatterns: feeP, headingPatterns: rxs(keys["fees.schedule_block_heading_patterns"]),
      endPatterns: rxs(keys["fees.schedule_block_end_patterns"]), amount: rxs(keys["fees.schedule_inline_amount_patterns"]) } : null,
  };
}

// the code schemes of whole cells, found inside text: the anchors become word boundaries
function codeTextOf(cells: RegExp[]): RegExp {
  return new RegExp(cells.map((r) => "\\b(?:" + r.source.replace(/^\^/, "").replace(/\$$/, "") + ")\\b").join("|"), "g");
}
/**
 * s2225 FeeSchedule-OwnCodeRows (COORD-S1 release 287 §1): the rules for a registration whose rows are keyed by the university's own course code. The
 * own code (fees.schedule_own_code_cell_patterns, the provider's own value) takes the place of the registry code everywhere a row is found: the code
 * cell, a data line and the codes a table prints. With no value set there is no reading (null), never a fall back to the registry code. A registration
 * that does not state own-code rows never reaches here, so every other list reads byte for byte as before.
 */
export function ownCodeRules(R: FeeRules): FeeRules | null {
  if (!R.ownCell.length) return null;
  return { ...R, codeCell: R.ownCell, codeText: codeTextOf(R.ownCell) };
}
const codesIn = (R: FeeRules, t: string) => { R.codeText.lastIndex = 0; return t.match(R.codeText) ?? [] };
/** s2288 (release 484 §2): how often a list prints one code, over all its lines; a row of an own-code list belongs to a course only when its code is printed once. */
export const codePrints = (R: FeeRules, lines: string[], code: string) => lines.reduce((n, r) => n + codesIn(R, r).filter((x) => x === code).length, 0);
const isCodeCell = (R: FeeRules, c: string) => R.codeCell.some((r) => r.test(c));
/** A cell of one code, a cell of several codes separated by commas, or a cell holding two or more codes beside other text (mixed). */
export function cellCodes(R: FeeRules, c: string): { codes: string[]; multi: boolean; mixed: boolean } {
  const v = c.trim();
  if (isCodeCell(R, v)) return { codes: [v], multi: false, mixed: false };
  const parts = v.split(",").map((x) => x.trim());
  if (parts.length > 1 && parts.every((x) => isCodeCell(R, x))) return { codes: parts, multi: true, mixed: false };
  return { codes: [], multi: false, mixed: codesIn(R, v).length >= 2 };
}
// CF-247 s2275 (COORD-S1 release 443 §5; today's reader since s2173): a currency sign printed as its own cell beside its amount (a PDF text item of the
// sign alone) is one amount cell, so the configured amount cell patterns decide it as they decide a sign and an amount in one cell. A sign is any Unicode
// currency symbol, with an optional prefix of up to three capital letters; nothing else is joined. The row's own
// line is kept as printed; at receives each cell's printed position (the amount's own cell for a joined one), so its quote is the cell the page prints.
const SIGN_CELL = /^[A-Z]{0,3}\s?\p{Sc}$/u;
export function joinCurrencySign(cells: string[], at: number[] = []): string[] {
  const out: string[] = [];
  for (let i = 0; i < cells.length; i++) {
    if (SIGN_CELL.test(cells[i]) && /^[0-9]/.test(cells[i + 1] ?? "")) { out.push(`${cells[i]} ${cells[i + 1]}`); i++; } else out.push(cells[i]);
    at.push(i);
  }
  return out;
}
const dataLine = (R: FeeRules, line: string) => codesIn(R, line).length > 0 || R.marker.some((p) => p.test(line));
// Untether-Core (release 215 §4 (v)): a row that prints a course code, an amount marker or an amount cell (the cells parseRows reads a fee from) is a
// data row. A year printed inside it bounds only that row (bindRows' own row check), never a heading window or the walk of other rows to their heading.
// Read by provenWindows, headerBlocks, nearestHeading and headerAbove's stacking only; today's reading (readSchedule, tableScope) is unchanged.
const amountLine = (R: FeeRules, line: string) => joinCurrencySign(line.split(" | ").map((c) => c.trim())).some((c) => { const v = c.trim(); return !!v && R.cells.some((r) => r.test(v)); });
const isRow = (R: FeeRules, line: string) => dataLine(R, line) || amountLine(R, line);
const titleLine = (R: FeeRules, line: string) => !isRow(R, line) && R.tableEnd.some((p) => p.test(line));
// An HTML capture's heading lines print each table cell on its own line, so a data row's title cell can stand alone there: a heading line that is
// exactly a cell of one of the document's data rows is that row's text, and its year bounds only that row (release 215 §4 (v), case 9's 38).
const flatCell = (x: string) => x.replace(/\s+/g, " ").trim();
const rowCellCache = new WeakMap<object, Set<string>>();
function rowCells(R: FeeRules, P: { rows: string[] }): Set<string> {
  let s = rowCellCache.get(P);
  if (!s) { s = new Set(P.rows.filter((r) => isRow(R, r)).flatMap((r) => r.split(" | ").map(flatCell)).filter(Boolean)); rowCellCache.set(P, s); }
  return s;
}

// codeAt and feeAt are the cells of the code and the amount, codeCol and feeCol their printed positions (s2275); amountCells counts the amount cells the code's segment prints; blockLine is a split block's opener
export type Row = { code: string; title: string; amount: number; raw: string; line: number; multi?: boolean; block?: string; blockLine?: number;
  codeAt?: number; feeAt?: number; codeCol?: number; feeCol?: number; cell?: string; cellCount?: number; amountCells?: number;
  codeLine?: number; placed?: true };  // codeLine (s2285): the line below the row that prints its code; placed (s2308): the amount was read under the named heading by its place
export type Held = { codes: string[]; reason: string };

/** Rows that hold course codes, each code read with the first amount cell after it (the reading of parseRows). */
export function parseRows(R: FeeRules, rows: string[]): { rows: Row[]; rejected: { line: number; raw: string }[]; held: Held[] } {
  const isFee = (c: string) => R.cells.some((r) => r.test(c));
  const out: Row[] = [], rejected: { line: number; raw: string }[] = [], held: Held[] = [];
  const isTitle = (c: string) => /[A-Za-z]{3,}.*\s/.test(c) && !cellCodes(R, c).codes.length && !isFee(c);  // fixed: a title has words
  rows.forEach((raw, line) => {
    const at: number[] = [], cells = joinCurrencySign(raw.split(" | ").map((x) => x.trim()).filter(Boolean), at);  // s2275
    const mixed = cells.filter((c) => cellCodes(R, c).mixed);
    if (mixed.length) { held.push({ codes: mixed.flatMap((c) => codesIn(R, c)), reason: "MULTI_CODE_CELL_WITH_TEXT" }); rejected.push({ line, raw }); return; }
    const idx = cells.map((c, i) => (cellCodes(R, c).codes.length ? i : -1)).filter((i) => i >= 0);
    if (!idx.length) return;
    let segStart = 0;
    for (let k = 0; k < idx.length; k++) {
      const end = k + 1 < idx.length ? idx[k + 1] : cells.length;
      const feeAt = cells.findIndex((c, i) => i > idx[k] && i < end && isFee(c));
      if (feeAt < 0) { rejected.push({ line, raw }); segStart = end; continue; }
      const amount = Number(cells[feeAt].replace(/\/.*$/, "").replace(/[^0-9.]/g, ""));
      if (!(amount >= R.range[0] && amount <= R.range[1])) { rejected.push({ line, raw }); segStart = feeAt + 1; continue; }
      const title = cells.slice(segStart, feeAt).find(isTitle) || "";
      if (R.exclude.some((r) => r.test(cells.slice(segStart, feeAt).join(" ")))) { rejected.push({ line, raw }); segStart = feeAt + 1; continue; }
      const cc = cellCodes(R, cells[idx[k]]);
      const amountCells = cells.filter((c, i) => i > idx[k] && i < end && isFee(c)).length;
      for (const code of cc.codes) out.push({ code, title, amount, raw, line, ...(cc.multi ? { multi: true } : {}), codeAt: idx[k], feeAt, codeCol: at[idx[k]], feeCol: at[feeAt], cell: cells[feeAt], cellCount: cells.length, amountCells });
      segStart = feeAt + 1;
    }
  });
  const printed = (code: string) => rows.reduce((n, r) => n + codesIn(R, r).filter((x) => x === code).length, 0);
  const conflict = new Set(out.filter((r) => r.multi && printed(r.code) !== 1).map((r) => r.code));
  if (conflict.size) held.push({ codes: [...conflict], reason: "MULTI_CODE_PRINTED_ELSEWHERE" });
  return { rows: out.filter((r) => !conflict.has(r.code)), rejected, held };
}

/**
 * Ranges skipped, codes with differing amounts skipped, one row per code; the amount is never converted (PR-A A5).
 * resolve false (QA-1 11:14, scope before conflicts): ranges are still skipped, but every candidate row is kept, so the operation binds each one to its
 * own proven heading first and decides conflicts only between rows of the same proven scope (resolveBound). Today's reading is resolve true.
 */
export function scheduleRules(R: FeeRules, p: { rows: Row[]; rejected: { line: number; raw: string }[]; held?: Held[] }, period: string, resolve = true) {
  const ranges: string[] = [];
  let rows = p.rows.filter((r) => { if (R.rangeText.some((x) => x.test(r.raw))) { ranges.push(r.code); return false } return true });
  if (!resolve) return { rows, rejected: p.rejected, skipped: { ranges: [...new Set(ranges)], differing_fees: [] as string[], held_identity: p.held ?? [] }, period };
  const amounts = new Map<string, Set<number>>();
  for (const r of rows) amounts.set(r.code, (amounts.get(r.code) || new Set()).add(r.amount));
  const differing = [...amounts].filter(([, a]) => a.size > 1).map(([k]) => k);
  rows = rows.filter((r) => !differing.includes(r.code));
  const seen = new Set<string>();
  rows = rows.filter((r) => { if (seen.has(r.code)) return false; seen.add(r.code); return true });
  return { rows, rejected: p.rejected, skipped: { ranges: [...new Set(ranges)], differing_fees: differing, held_identity: p.held ?? [] }, period };
}

/** The document's own audience line: printed before its first data row. */
export function documentAudienceLine(R: FeeRules, rows: string[]): string | null {
  if (!R.docAudience.length) return null;
  const first = rows.findIndex((r) => r.split(" | ").some((c) => { const cc = cellCodes(R, c); return cc.codes.length > 0 }));
  return rows.slice(0, first < 0 ? rows.length : first).find((r) => R.docAudience.some((p) => p.test(r)))?.trim() || null;
}
/** How a heading states the registration's period: the configured heading patterns, else the university's own period patterns. */
export function periodRx(R: FeeRules, unit: string): RegExp | null {
  const pats = R.periodHeading[unit]?.length ? R.periodHeading[unit] : R.periodPatterns[unit];
  return pats?.length ? new RegExp(pats.map((p) => p.source).join("|"), "i") : null;
}

/** The year, fee word, period and audience proof from the table's own heading (or the document's opening for the audience). */
export function yearContext(R: FeeRules, rows: string[], sc: { fee_year: number; fee_period?: string }, preferHeader?: string): { context: string | null; start: number } {
  const year = String(sc.fee_year);
  if (!/^\d{4}$/.test(year)) return { context: null, start: -1 };
  const period = periodRx(R, sc.fee_period || "year");
  if (!period) return { context: null, start: -1 };
  let headingStart = -1;
  const norm = (t: string) => t.replace(/\s+/g, " ").trim().toLowerCase();
  const prefer = preferHeader ? norm(preferHeader) : "";
  const region = (start: number) => { const out: string[] = []; for (let i = start; i < rows.length && out.length < 6; i++) { if (dataLine(R, rows[i])) break; out.push(rows[i]); } return norm(out.join(" ")); };
  const heading = (needAudience: boolean, strict = true): string | null => {
    let first: { start: number; candidate: string } | null = null;
    const pick = (start: number, candidate: string): boolean => {
      if (!prefer || region(start).includes(prefer)) { headingStart = start; first = null; return true; }
      if (!strict) first ??= { start, candidate };
      return false;
    };
    for (let start = 0; start < rows.length; start++) {
      for (let width = 1; width <= 3 && start + width <= rows.length; width++) {
        const candidate = rows.slice(start, start + width).join("\n").trim();
        if (candidate.length > 400) break;  // fixed: a heading is short
        const shown = yearsIn(candidate);
        if (rows.slice(start, start + width).some((line) => dataLine(R, line))) break;
        if (R.otherAudience.some((p) => p.test(candidate))) continue;
        if (shown.includes(year) && shown.every((s) => s === year) && (!needAudience || R.headAudience.some((p) => p.test(candidate)))
          && R.headFee.some((p) => p.test(candidate)) && period.test(candidate)) {
          if (pick(start, candidate)) return candidate;
          break;
        }
      }
    }
    if (first) { headingStart = (first as { start: number }).start; return (first as { candidate: string }).candidate; }
    return null;
  };
  const own = heading(true);
  if (own) return { context: own, start: headingStart };
  const audienceLine = documentAudienceLine(R, rows);
  const audienceOk = !!audienceLine && !yearsIn(audienceLine).some((s) => s !== year);
  let table = audienceOk ? heading(false) : null;
  if (!table && prefer) {
    const anyOwn = heading(true, false);
    if (anyOwn) return { context: anyOwn, start: headingStart };
    table = audienceOk ? heading(false, false) : null;
  }
  if (!audienceOk) return { context: null, start: -1 };
  if (!table || R.otherAudience.some((p) => p.test(table!))) return { context: null, start: -1 };
  const above = rows.slice(Math.max(0, headingStart - 2), Math.max(0, headingStart)).join("\n");
  if (R.otherAudience.some((p) => p.test(above)) || yearsIn(above).some((s) => s !== year)) return { context: null, start: -1 };
  return { context: `${audienceLine}\n${table}`, start: headingStart };
}

/** A listed-code schedule reads only the proven table block (scheduleTableScope). */
export function tableScope(R: FeeRules, rows: string[], context: string | null, sc: { codes?: string[]; fee_year: number; fee_period?: string }) {
  const fail = (hold: string) => ({ hold, rows: [] as string[], from: -1, excluded: [] as string[], contradicted: [] as string[], header: [] as string[], table: "" });
  if (!context || !sc.codes?.length) return fail("scope");
  const lines = context.split("\n"), year = String(sc.fee_year);
  let at = -1, width = 0;
  for (let w = Math.min(3, lines.length); w >= 1 && at < 0; w--) {
    const want = lines.slice(lines.length - w).join("\n").trim();
    const hits: number[] = [];
    for (let i = 0; i + w <= rows.length; i++) if (rows.slice(i, i + w).join("\n").trim() === want) hits.push(i);
    if (hits.length > 1) return fail("heading_not_unique");
    if (hits.length === 1) { at = hits[0]; width = w; }
  }
  if (at < 0) return fail("heading_not_found");
  const otherYear = (t: string) => yearsIn(t).some((y) => y !== year);
  const bad = (t: string) => R.otherAudience.some((p) => p.test(t)) || otherYear(t);
  const first = rows.findIndex((r, i) => i >= at + width && dataLine(R, r));
  if (first < 0) return fail("no_rows");
  const header = rows.slice(at, first);
  if (header.some(bad)) return fail("conflicting_heading");
  // the periods the header states, by the configured heading patterns; another period than the registration's holds the read
  const want = sc.fee_period || "year", headerText = header.join("\n");
  if (Object.entries(R.periodHeading).some(([unit, pats]) => unit !== want && pats.some((p) => p.test(headerText)))) return fail("period");
  const period = periodRx(R, want);
  let end = first;
  const sameForm = (t: string) => !!period && period.test(t) && R.headFee.some((p) => p.test(t)) && yearsIn(t).includes(year);
  while (end < rows.length && (dataLine(R, rows[end]) || !(R.tableEnd.some((p) => p.test(rows[end])) || bad(rows[end]) || sameForm(rows[end])))) end++;
  const block = rows.slice(at, end);
  const counts = new Map<string, number>();
  for (const line of block) for (const c of codesIn(R, line)) counts.set(c, (counts.get(c) ?? 0) + 1);
  const contradicted = sc.codes.filter((c) => block.slice(first - at).some((line) => dataLine(R, line) && codesIn(R, line).includes(c) && bad(line)));
  return { hold: null as string | null, rows: block, from: at, excluded: sc.codes.filter((c) => counts.get(c) !== 1 || contradicted.includes(c)), contradicted,
    header: rows.slice(at, first), table: rows.slice(at, at + width).join("\n") };
}

/** A split-block list: year and audience printed once for the document, one configured fee line per code block (split-block.ts). */
export function splitBlockRead(R: FeeRules, lines: string[], feeYear: number) {
  const out = { context: null as string | null, reason: undefined as string | undefined, rows: [] as Row[], rejected: [] as { line: number; raw: string }[], held: [] as Held[] };
  const s = R.split;
  const year = String(feeYear);
  if (!s || !/^\d{4}$/.test(year)) return { ...out, reason: "YEAR_INVALID" };
  if (!s.yearPatterns.length || !R.docAudience.length || !s.feePatterns.length || !s.amount.length) return { ...out, reason: "SPLIT_BLOCK_RULES_INCOMPLETE" };
  if (s.feePatterns.some((p) => !p.includes("{year}")) || s.yearPatterns.some((p) => !p.includes("{year}"))) return { ...out, reason: "SPLIT_BLOCK_RULES_NEED_YEAR" };
  const withYear = (p: string) => new RegExp(p.split("{year}").join(year), "i");
  const anyYear = (p: string) => new RegExp(p.split("{year}").join("(20[0-9]{2})"), "i");
  const N = lines.map((l) => String(l ?? "").replace(/\s*\|\s*/g, " ").replace(/\s+/g, " ").trim());
  const starts = N.map((l, i) => (codesIn(R, l).length ? i : -1)).filter((i) => i >= 0);
  if (!starts.length) return { ...out, reason: "NO_BLOCKS" };
  const opening = N.slice(0, starts[0]);
  const yearLine = opening.find((l) => s.yearPatterns.some((p) => withYear(p).test(l))) ?? null;
  const otherYear = opening.some((l) => s.yearPatterns.some((p) => { const m = l.match(anyYear(p)); return !!m && m[1] !== year; }));
  if (!yearLine || otherYear) return { ...out, reason: "DOCUMENT_YEAR_UNPROVED" };
  const audienceLine = opening.find((l) => R.docAudience.some((p) => p.test(l))) ?? null;
  if (!audienceLine || yearsIn(audienceLine).some((y) => y !== year)) return { ...out, reason: "DOCUMENT_AUDIENCE_UNPROVED" };
  out.context = `${audienceLine}\n${yearLine}`;
  const opened = new Map<string, number>();
  for (const st of starts) for (const c of new Set(codesIn(R, N[st]))) opened.set(c, (opened.get(c) ?? 0) + 1);
  for (let k = 0; k < starts.length; k++) {
    const st = starts[k];
    const codes = [...new Set(codesIn(R, N[st]))];
    if (codes.length !== 1) { out.held.push({ codes, reason: "BLOCK_OPENS_WITH_SEVERAL_CODES" }); continue; }
    const code = codes[0];
    if ((opened.get(code) ?? 0) !== 1) { out.held.push({ codes: [code], reason: "CODE_OPENS_SEVERAL_BLOCKS" }); continue; }
    let end = k + 1 < starts.length ? starts[k + 1] : N.length;
    for (let i = st + 1; i < end; i++) if (s.endPatterns.some((p) => p.test(N[i]))) { end = i; break; }
    const hits: { line: number; year: string; amount: number }[] = [];
    for (let i = st; i < end; i++) for (const p of s.feePatterns) for (const a of s.amount) {
      const m = N[i].match(new RegExp(anyYear(p).source + a.source, "i"));
      if (m) hits.push({ line: i, year: m[1], amount: Number(m[2].replace(/,/g, "")) });
    }
    if (hits.some((h) => h.year !== year)) { out.held.push({ codes: [code], reason: "BLOCK_FEE_LINE_OTHER_YEAR" }); continue; }
    const at = [...new Set(hits.map((h) => h.line))], amounts = [...new Set(hits.map((h) => h.amount))];
    if (at.length !== 1 || amounts.length !== 1) { out.held.push({ codes: [code], reason: hits.length ? "BLOCK_FEE_LINE_NOT_ONE" : "BLOCK_FEE_LINE_MISSING" }); continue; }
    if (N.slice(st + 1, at[0]).some((l) => s.headingPatterns.some((p) => p.test(l)))) { out.held.push({ codes: [code], reason: "BLOCK_COURSE_HEADING_BEFORE_FEE" }); continue; }
    const amount = amounts[0];
    if (!(amount >= R.range[0] && amount <= R.range[1])) { out.rejected.push({ line: at[0], raw: lines[at[0]] }); continue; }
    out.rows.push({ code, title: "", amount, raw: `${lines[st]} / ${lines[at[0]]}`, line: at[0], block: lines[st], blockLine: st });
  }
  return out;
}

// row_code and amount_by_header (s2225, release 287 §1 and §2) and table_heading (s2234) are each stated by the registration; absent, the reading is today's
export type Schedule = { fee_year: number; fee_period?: string; codes?: string[]; amount_header?: string; row_code?: "own_code" | "registry_below"; amount_by_header?: true; table_heading?: string };

/**
 * The whole read of one schedule (the fee-schedule-etl dry run's reading, without any database call):
 * rows are the table rows; heading rows are the document's text lines (the same as rows for a PDF). retained: the read is of a stored copy.
 */
export function readSchedule(R: FeeRules, rows: string[], headingRows: string[], sc: Schedule, retained: boolean, resolve = true, named?: NamedTable, below?: BelowRead) {
  const period = sc.fee_period || "year";
  // s2285: a registration that says its codes stand on the line below their rows reads those pairs only, each amount already taken under the named heading
  if (sc.row_code === "registry_below") {
    if (!retained || !sc.amount_by_header || !sc.amount_header || !below) return { ok: false as const, reason: "FEE_SCHEDULE_CODE_BELOW_UNPROVED", detail: !retained ? "not_retained" : !below ? "not_placed" : "amount_column_not_named" };
    const ctx = yearContext(R, headingRows, sc, sc.amount_header);
    if (!ctx.context) return { ok: false as const, reason: "FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED" };
    const all = scheduleRules(R, { rows: below.rows, rejected: [], held: below.held }, period, resolve);
    const only = sc.codes ? new Set(sc.codes) : null, parked = only ? all.rows.filter((r) => !only.has(r.code)).map((r) => r.code) : [];
    return { ok: true as const, period, year_context: ctx.context, table: null, amount_header: sc.amount_header, rows: only ? all.rows.filter((r) => only.has(r.code)) : all.rows,
      rejected: all.rejected, skipped: all.skipped, parked: resolve ? parked : [...new Set(parked)] };
  }
  // s2234: a registration that names its table reads that table only, with its amount column named too; unproved, the list is refused by name
  if (sc.table_heading !== undefined) {
    if (!retained) return { ok: false as const, reason: "FEE_SCHEDULE_NAMED_TABLE_UNPROVED", detail: "not_retained" };
    if (!sc.amount_by_header || !sc.amount_header) return { ok: false as const, reason: "FEE_SCHEDULE_NAMED_TABLE_UNPROVED", detail: "amount_column_not_named" };
    if (!named || named.hold !== null) return { ok: false as const, reason: "FEE_SCHEDULE_NAMED_TABLE_UNPROVED", detail: named?.hold ?? "not_located" };
    const all = parseRows(R, rows);
    const tableCodes = new Set([...named.lines].flatMap((l) => codesIn(R, rows[l] ?? "")));
    const inTable = scheduleRules(R, { rows: all.rows.filter((r) => named.lines.has(r.line)), rejected: all.rejected.filter((x) => named.lines.has(x.line)),
      held: all.held.filter((h) => h.codes.some((c) => tableCodes.has(c))) }, period, resolve);
    const yearOk = yearsIn(named.header.join("\n")).includes(String(sc.fee_year));
    const ctx0 = yearContext(R, headingRows, sc, sc.amount_header);
    const context = ctx0.context ?? (yearOk ? named.header.join("\n") : null);
    if (!context) return { ok: false as const, reason: "FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED", detail: "named_table" };
    const only = sc.codes ? new Set(sc.codes) : null;
    const usable = inTable.rows.filter((r) => !named.excluded.includes(r.code));
    const kept = only ? usable.filter((r) => only.has(r.code)) : usable;
    const parkedAll = only ? usable.filter((r) => !only.has(r.code)).map((r) => r.code) : [];
    return { ok: true as const, period, year_context: context, table: named.table, amount_header: sc.amount_header,
      rows: kept, rejected: inTable.rejected,
      skipped: { ...inTable.skipped, held_identity: [...inTable.skipped.held_identity, ...(named.excluded.length ? [{ codes: named.excluded, reason: "CODE_NOT_UNIQUE_IN_TABLE" }] : [])] },
      parked: resolve ? parkedAll : [...new Set(parkedAll)] };
  }
  const split = retained && R.split ? splitBlockRead(R, rows, sc.fee_year) : null;
  if (split && !split.context) return { ok: false as const, reason: "FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED", detail: split.reason };
  let parsed = split ? scheduleRules(R, { rows: split.rows, rejected: split.rejected, held: split.held }, period, resolve) : scheduleRules(R, parseRows(R, rows), period, resolve);
  const ctx = split ? { context: split.context, start: -1 } : retained ? yearContext(R, headingRows, sc, sc.amount_header) : { context: null, start: -1 };
  let header: string[] | null = null, table: string | null = null;
  if (!split && retained && sc.codes?.length && ctx.context) {
    const scope = headingRows === rows ? tableScope(R, rows, ctx.context, sc) : { ...tableScope(R, [], null, sc), hold: "format" };
    // s2308 (releases 467 §3, 471 §2): a list that prints one heading over several tables has no single table to scope to. When its registration names the amount column by its heading
    // (amount_by_header), every listed row is read and bindRows ties each to its own heading and its own column; without that the list is refused by name, as before
    if (scope.hold === "heading_not_unique" && sc.amount_by_header && sc.amount_header) table = null;
    else {
      if (scope.hold) return { ok: false as const, reason: "FEE_SCHEDULE_TABLE_SCOPE_UNPROVED", detail: scope.hold };
      const inner = parseRows(R, scope.rows);
      const shifted = { ...inner, rows: inner.rows.map((r) => ({ ...r, line: r.line + scope.from })), rejected: inner.rejected.map((x) => ({ ...x, line: x.line + scope.from })) };
      const inScope = scheduleRules(R, shifted, period, resolve);
      const plain = scope.excluded.filter((x) => !scope.contradicted.includes(x));
      parsed = { ...inScope, rows: inScope.rows.filter((r) => !scope.excluded.includes(r.code)),
        skipped: { ...inScope.skipped, held_identity: [...inScope.skipped.held_identity,
          ...(plain.length ? [{ codes: plain, reason: "CODE_NOT_UNIQUE_IN_TABLE" }] : []),
          ...(scope.contradicted.length ? [{ codes: scope.contradicted, reason: "ROW_AUDIENCE_OR_YEAR_CONTRADICTS_TABLE" }] : [])] } };
      header = scope.header; table = scope.table;
    }
  }
  const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
  const want = flat(sc.amount_header || "");
  let amountHeader: string | null = null;
  if (want.length >= 4) {  // fixed: the registration's own lower bound on a header
    const lines = header ?? [...headingRows, ...rows];
    outer: for (let i = 0; i < lines.length; i++) for (let w = 1; w <= 3 && i + w <= lines.length; w++) if (flat(lines.slice(i, i + w).join(" ")).includes(want)) { amountHeader = String(sc.amount_header); break outer; }
  }
  if (retained && !ctx.context) return { ok: false as const, reason: "FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED" };
  const only = sc.codes ? new Set(sc.codes) : null;
  const kept = only ? parsed.rows.filter((r) => only.has(r.code)) : parsed.rows;
  const parkedAll = only ? parsed.rows.filter((r) => !only.has(r.code)).map((r) => r.code) : [];
  const parked = resolve ? parkedAll : [...new Set(parkedAll)];  // candidates may print a code twice; today's reading is unchanged
  return { ok: true as const, period, year_context: ctx.context, table, amount_header: sc.amount_header ? amountHeader : undefined,
    rows: kept, rejected: parsed.rejected, skipped: parsed.skipped, parked };
}

// ---- Release 60 / PC 06:16 / QA-1 06:07 and 07:06: every kept row is bound to its own proof -----------------------------------------------------------
// readSchedule above is today's reading, kept byte for byte so the rolled-back comparison stays exact. bindRows then keeps a row only when:
//   - it sits under its own proven heading (year, fee word, period and audience printed there, or the audience by the document's opening), with no
//     heading of another audience, year or period, or a table end, between them; the row itself names no other audience or year;
//   - its amount cell prints no unit of another period (fees.schedule_amount_unit_patterns);
//   - its segment prints one amount, or the registration's amount header names the column the amount was read from;
//   - for a split-block list (no printed period), a separately pinned period proof is handed in and names the registration's period;
//   - its code and its amount each have their own span (a split block's opener and its fee line, with no other opener between).
// A row that fails is excluded with a typed reason; nothing is converted, annualised or invented.
export type Window = { start: number; end: number; text: string };
export type Bound = Row & { period_source: "printed" | "pinned"; heading?: Window };
export type Excluded = { code: string; line: number; reason: string };
export type PeriodProof = { source: string; digest: string; period: string } | null;
/** The kinds of separately pinned period proof the contract defines (QA-1 11:14): the registration's own pinned period. */
export const PERIOD_PROOF_SOURCES = ["registration"];  // fixed: the contract's closed set of proof kinds, not a catalogue value
/**
 * The digest a pinned period proof must carry: SHA-256 of the canonical JSON of its source, the registration identity, the registration's fee year and
 * the period. The dispatcher computes it from the stored registration; the operation recomputes it, so a digest made for another registration, year,
 * period or source, or a digest with no source, proves nothing (QA-1 11:14 "a digest alone cannot prove a period").
 */
export async function periodProofDigest(source: string, identity: string, feeYear: number, period: string): Promise<string> {
  return sha256Hex(canonicalJson({ fee_year: feeYear, identity, period, source }));
}
/** The registration's own period for a pinned proof: its nonblank fee_period, never a default (S3-Build QA 21 Dec 03:27: no annual basis is inferred). */
export function registeredPeriod(sc: { fee_period?: unknown }): string {
  return typeof sc.fee_period === "string" ? sc.fee_period.trim() : "";
}
/** The proof handed in, kept only when its source is a defined kind, it names the registration's period and its digest is the one recomputed here. */
export async function verifiedPeriodProof(p: unknown, identity: string, sc: Schedule): Promise<PeriodProof> {
  const x = (p ?? {}) as { source?: unknown; digest?: unknown; period?: unknown };
  const source = typeof x.source === "string" ? x.source.trim() : "", digest = typeof x.digest === "string" ? x.digest.trim() : "";
  const period = typeof x.period === "string" ? x.period.trim() : "", want = registeredPeriod(sc);
  if (!want || !PERIOD_PROOF_SOURCES.includes(source) || !/^[0-9a-f]{64}$/.test(digest) || period !== want) return null;
  return digest === await periodProofDigest(source, identity, sc.fee_year, period) ? { source, digest, period } : null;
}
/**
 * Conflicts decided after binding (QA-1 11:14): among the rows kept under their own proven headings, a code with two amounts is held as differing and
 * a code printed twice with one amount is kept once (its first row). A row bound away (another audience, year or period) never makes a conflict.
 */
export function resolveBound(rows: Bound[]): { rows: Bound[]; differing: string[] } {
  const amounts = new Map<string, Set<number>>();
  for (const r of rows) amounts.set(r.code, (amounts.get(r.code) || new Set()).add(r.amount));
  const differing = [...amounts].filter(([, a]) => a.size > 1).map(([k]) => k);
  const seen = new Set<string>();
  return { rows: rows.filter((r) => { if (differing.includes(r.code) || seen.has(r.code)) return false; seen.add(r.code); return true }), differing };
}

/**
 * Untether-Core (release 215 §4 (iii)): the header block under a table title. A title is a non-data line the university's own
 * fees.schedule_table_end_patterns name (a line that opens a table); its block is the title and the consecutive non-data lines below it, down to the
 * table's first data row, so a column header printed one cell per line is read as one block. A block that meets another title, or the end of the
 * document, before a data row is no header block.
 */
export function headerBlockEnd(R: FeeRules, headings: string[], start: number): number {
  if (!titleLine(R, headings[start] ?? "")) return -1;
  let k = start + 1;
  while (k < headings.length && !isRow(R, headings[k]) && !titleLine(R, headings[k])) k++;
  return k > start + 1 && k < headings.length && isRow(R, headings[k]) ? k : -1;
}
const HEADER_BLOCK_MAX = 1200;  // fixed: a header block is at most a table title and its column header, never a page of text
/** Every heading window that proves the registration's year, fee word and period, and its audience (its own, or the document's opening). */
export function provenWindows(R: FeeRules, headings: string[], sc: { fee_year: number; fee_period?: string }, tableHeads: { start: number; end: number; skipped?: true }[] = []): Window[] {
  const year = String(sc.fee_year), period = periodRx(R, sc.fee_period || "year");
  if (!/^\d{4}$/.test(year) || !period) return [];
  const docLine = documentAudienceLine(R, headings);
  const docOk = !!docLine && !feeYearsIn(R, docLine).some((y) => y !== year);
  const proves = (text: string) => {
    if (R.otherAudience.some((p) => p.test(text))) return false;
    const shown = feeYearsIn(R, text);
    return shown.includes(year) && shown.every((y) => y === year) && R.headFee.some((p) => p.test(text)) && period.test(text)
      && (R.headAudience.some((p) => p.test(text)) || docOk);
  };
  const out: Window[] = [];
  for (let start = 0; start < headings.length; start++) {
    for (let width = 1; width <= 3 && start + width <= headings.length; width++) {
      const lines = headings.slice(start, start + width), text = lines.join("\n").trim();
      if (text.length > 400 || lines.some((l) => isRow(R, l))) break;  // fixed: a heading is short
      if (R.otherAudience.some((p) => p.test(text))) continue;
      if (proves(text)) { out.push({ start, end: start + width, text }); break; }
    }
    // release 215 §4 (iii): a title and its column header, read as one block, prove the table as one heading would; only where no heading of three
    // lines or fewer already proves the title, so every heading proven today stays the heading its rows bind to
    const end = headerBlockEnd(R, headings, start);
    if (end > 0 && !out.some((w) => w.start <= start && start < w.end)) {
      const text = headings.slice(start, end).join("\n").trim();
      if (text.length <= HEADER_BLOCK_MAX && proves(text) && !out.some((w) => w.start === start && w.end === end)) out.push({ start, end, text });
    }
  }
  // Untether-Core s2191 (release 226 §3): a web table's own lines down to its header row (htmlRows' blocks: its caption and header cells, one per
  // line) prove the table as a PDF header block does, and only where no heading already proven inside them does; a block that prints a data line is none
  // a skipped table's header cells (release 230 §2) prove nothing: they are read by nearestHeading only, as another table's
  for (const b of tableHeads) {
    if (b.skipped || !(b.end > b.start) || out.some((w) => w.start >= b.start && w.end <= b.end)) continue;
    const lines = headings.slice(b.start, b.end), text = lines.join("\n").trim();
    if (text.length <= HEADER_BLOCK_MAX && !lines.some((l) => isRow(R, l)) && proves(text)) out.push({ start: b.start, end: b.end, text });
  }
  return out;
}
/** What a non-data line between a row and its heading says: nothing that matters (neutral), or a boundary of another scope. */
function boundary(R: FeeRules, line: string, sc: { fee_year: number; fee_period?: string }): string | null {
  const want = sc.fee_period || "year";
  if (R.otherAudience.some((p) => p.test(line))) return "OTHER_AUDIENCE";
  if (feeYearsIn(R, line).some((y) => y !== String(sc.fee_year))) return "OTHER_YEAR";
  if (Object.entries(R.periodHeading).some(([u, ps]) => u !== want && ps.some((p) => p.test(line)))) return "OTHER_PERIOD";
  if (R.tableEnd.some((p) => p.test(line))) return "TABLE_END";
  return null;
}
// tableHeads: a web capture's table header blocks (htmlRows' blocks, release 226 §3); a PDF or Markdown capture has none
export type Placement = { rows: string[]; headings: string[]; place: (rowLine: number) => number; header?: (rowLine: number) => string | null;
  tableHeads?: { start: number; end: number; head?: number; skipped?: true }[]; placed?: Placed };
/**
 * The nearest proven heading above a row (release 212 §3: shared by bindRows and the equivalence proof, so both walk the same lines): passing only data
 * lines and neutral lines, the first heading window met; otherwise the reason of the first boundary line met and its place in the heading stream
 * (`at`, counted from 0), or NO_PROVEN_HEADING with no place when the walk reaches the top.
 */
export function nearestHeading(R: FeeRules, P: Placement, windows: Window[], sc: { fee_year: number; fee_period?: string }, rowLine: number):
  { heading: Window | null; reason: string; at: number | null } {
  // Untether-Core s2191, release 228 §2 (S1-Acceptance 06:45 (2), (3)): another web table's header cells are that table's, never this row's. The walk
  // passes them as neither a heading nor a boundary, and accepts no window that takes in any of them; a title printed above several tables (lines above
  // a table, outside its header cells) still counts. The row's own table is the one whose header block ends where the row is placed. s2193 (release 230
  // §2): a table that is not read is another table too; its header cells come in as skipped blocks and are passed the same way.
  const at0 = P.place(rowLine), heads = P.tableHeads || [];
  const foreign = heads.filter((b) => b.end !== at0 && b.head !== undefined && b.end > b.head) as { start: number; end: number; head: number }[];
  const inForeign = (i: number) => foreign.some((b) => i >= b.head && i < b.end);
  const touchesForeign = (w: Window) => foreign.some((b) => w.start < b.end && w.end > b.head);
  for (let i = at0 - 1; i >= 0; i--) {
    if (inForeign(i)) continue;
    const w = windows.find((x) => i >= x.start && i < x.end && !touchesForeign(x));
    if (w) return { heading: w, reason: "", at: null };
    const line = P.headings[i];
    if (isRow(R, line) || rowCells(R, P).has(flatCell(line))) continue;  // release 215 §4 (v): a data row's own year never bounds another row
    const b = boundary(R, line, sc);
    // release 215 §4 (ii): the row's own table title, directly above its header block, is no end of that table; with no proven block the walk
    // still stops there (it never reaches the heading of an earlier table), under NO_PROVEN_HEADING. A later table's title still ends the table.
    if (b === "TABLE_END" && headerBlockEnd(R, P.headings, i) > 0) return { heading: null, reason: "NO_PROVEN_HEADING", at: i };
    if (b) return { heading: null, reason: b, at: i };
  }
  return { heading: null, reason: "NO_PROVEN_HEADING", at: null };
}
export function bindRows(R: FeeRules, kept: Row[], P: Placement, sc: Schedule, periodProof: PeriodProof): { rows: Bound[]; excluded: Excluded[] } {
  const want = sc.fee_period || "year", year = String(sc.fee_year);
  const windows = provenWindows(R, P.headings, sc, P.tableHeads);
  const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
  const rows: Bound[] = [], excluded: Excluded[] = [];
  const drop = (r: Row, reason: string) => excluded.push({ code: r.code, line: r.line, reason });
  for (const r of kept) {
    if (r.blockLine !== undefined) {
      // a split block: no printed period, so only a separately pinned proof of the registration's period may carry one
      // the proof is verified by verifiedPeriodProof before it reaches here; a blank or unknown source is never a proof
      // the registration must name its own nonblank period: a missing or blank one is never read as a year (S3-Build QA 21 Dec 03:27)
      const registered = registeredPeriod(sc);
      if (!registered || !periodProof || !PERIOD_PROOF_SOURCES.includes(periodProof.source) || !/^[0-9a-f]{64}$/.test(periodProof.digest) || periodProof.period !== registered) { drop(r, "PERIOD_NOT_PRINTED_OR_PINNED"); continue; }
      const opener = P.rows[r.blockLine] ?? "", feeLine = P.rows[r.line] ?? "";
      const between = P.rows.slice(r.blockLine + 1, r.line);
      if (!(r.line > r.blockLine) || codesIn(R, opener).filter((c) => c === r.code).length !== 1 || between.some((l) => codesIn(R, l).length)
        || codesIn(R, feeLine).some((c) => c !== r.code)) { drop(r, "CROSS_BLOCK_BINDING"); continue; }
      rows.push({ ...r, period_source: "pinned" });
      continue;
    }
    const raw = (P.rows[r.line] ?? "") + (r.codeLine !== undefined ? "\n" + (P.rows[r.codeLine] ?? "") : "");  // s2285: the row and the line below it that prints its code
    if (R.otherAudience.some((p) => p.test(raw)) || feeYearsIn(R, raw).some((y) => y !== year)) { drop(r, "ROW_CONTRADICTS_HEADING"); continue; }
    // the nearest heading above the row, passing only data lines and neutral lines
    const near = nearestHeading(R, P, windows, sc, r.line), heading = near.heading;
    if (!heading) { drop(r, near.reason); continue; }
    // s2225 (release 287 §2): a registration that names its amount column by the printed heading takes the amount under that heading, on every row
    if (sc.amount_by_header && r.codeLine === undefined) {
      let under = amountUnderHeading(R, r, P.rows[r.line] ?? "", P.header?.(r.line) ?? null, sc.amount_header ?? "");
      if ("reason" in under && under.reason === "AMOUNT_HEADING_NOT_FOUND" && P.placed) under = placedAmount(R, r, P.rows, P.placed, sc.amount_header ?? "");  // s2308: a PDF's heading by its place on the page
      if ("reason" in under) { drop(r, under.reason); continue; }
      if (Object.entries(R.amountUnit).some(([u, ps]) => u !== want && ps.some((p) => p.test(under.row.cell ?? "")))) { drop(r, "PERIOD_CONTRADICTION"); continue; }
      rows.push({ ...under.row, period_source: "printed", heading });
      continue;
    }
    // the amount as printed: a unit of another period contradicts the heading
    if (Object.entries(R.amountUnit).some(([u, ps]) => u !== want && ps.some((p) => p.test(r.cell ?? "")))) { drop(r, "PERIOD_CONTRADICTION"); continue; }
    // several amounts in the segment: only the registration's amount header may say which column was read
    if ((r.amountCells ?? 1) > 1) {
      const header = P.header?.(r.line) ?? null, wanted = flat(sc.amount_header ?? "");
      const cells = header ? header.split(" | ").map(flat) : [];
      const col = wanted.length >= 4 && cells.length === r.cellCount ? cells.findIndex((c) => c.includes(wanted)) : -1;  // fixed: the registration's own lower bound on a header
      if (col < 0 || col !== r.feeAt) { drop(r, "AMBIGUOUS_AMOUNT"); continue; }
    }
    rows.push({ ...r, period_source: "printed", heading });
  }
  return { rows, excluded };
}
/**
 * s2225 FeeSchedule-OwnCodeRows (COORD-S1 release 287 §2): the amount under the registration's named heading. The heading is the registration's
 * amount_header, printed in exactly one cell of the row's own header row (the header row prints as many cells as the row). The amount is the cell in
 * that column, after the row's code cell and with no other code cell between them; it must read as an amount in range. Otherwise the row is refused by
 * name: AMOUNT_HEADING_NOT_FOUND (no header row of the row's width, or no cell naming the heading), AMOUNT_HEADING_NOT_UNIQUE (two cells name it),
 * AMOUNT_COLUMN_OUTSIDE_ROW (the column is not in the code's own segment) or AMOUNT_UNDER_HEADING_NOT_READ (a dash, a tilde, text or an amount out of
 * range there). One amount is never worked out from another, and the first amount after the code is never taken instead.
 */
export function amountUnderHeading(R: FeeRules, r: Row, raw: string, header: string | null, amountHeader: string): { row: Row } | { reason: string } {
  const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
  const wanted = flat(amountHeader);
  const head = header ? header.split(" | ").map(flat) : [];
  if (wanted.length < 4 || !head.length || head.length !== r.cellCount) return { reason: "AMOUNT_HEADING_NOT_FOUND" };  // fixed: the registration's own lower bound on a header
  const named = head.map((c, i) => (c.includes(wanted) ? i : -1)).filter((i) => i >= 0);
  if (!named.length) return { reason: "AMOUNT_HEADING_NOT_FOUND" };
  if (named.length > 1) return { reason: "AMOUNT_HEADING_NOT_UNIQUE" };
  const at: number[] = [], col = named[0], cells = joinCurrencySign(raw.split(" | ").map((x) => x.trim()).filter(Boolean), at), codeAt = r.codeAt ?? -1;  // the cells parseRows reads (s2275): at holds each one's printed position
  if (cells.length !== r.cellCount || col <= codeAt || cells.slice(codeAt + 1, col + 1).some((c) => cellCodes(R, c).codes.length)) return { reason: "AMOUNT_COLUMN_OUTSIDE_ROW" };
  const cell = cells[col];
  if (!R.cells.some((p) => p.test(cell))) return { reason: "AMOUNT_UNDER_HEADING_NOT_READ" };
  const amount = Number(cell.replace(/\/.*$/, "").replace(/[^0-9.]/g, ""));  // read exactly as parseRows reads an amount cell
  if (!(amount >= R.range[0] && amount <= R.range[1])) return { reason: "AMOUNT_UNDER_HEADING_NOT_READ" };
  return { row: { ...r, amount, feeAt: col, feeCol: at[col], cell } };
}
/**
 * The header row a PDF or Markdown data row sits under: the nearest non-data row above it in the row stream. Untether-Core (release 215 §4 (iii)): a
 * column header printed over several rows (each cell's words wrapped onto the next row) is read as one block: the consecutive non-data rows directly
 * above it that print the same number of cells, up to a table title or a data row, are joined cell by cell, top to bottom. One header row reads as before.
 */
export function headerAbove(R: FeeRules, rows: string[], line: number): string | null {
  let i = line - 1;
  while (i >= 0 && dataLine(R, rows[i])) i--;
  if (i < 0 || !rows[i].includes(" | ")) return null;
  const width = rows[i].split(" | ").length, stack = [rows[i].split(" | ")];
  for (let k = i - 1; k >= 0 && !isRow(R, rows[k]) && !titleLine(R, rows[k]) && rows[k].includes(" | ") && rows[k].split(" | ").length === width; k--) stack.unshift(rows[k].split(" | "));
  if (stack.length === 1) return rows[i];
  return stack[0].map((_, c) => stack.map((cells) => cells[c].trim()).filter(Boolean).join(" ")).join(" | ");
}

/**
 * CF-247 s2234 FeeSchedule-NamedTableAndColumn (approved by name by COORD-S1 under item 2 of the Platform Admin's delegation list, release 370 §4;
 * release 400 §2). A list that prints several tables under one repeated heading (or one table per faculty under the same column heading) is read only
 * when its registration names the one table it reads, by the words printed above it (table_heading), and the amount column, by its header words
 * (amount_header with amount_by_header). Without both proved on the copy the list is refused, as before. The words are found once in the copy's text
 * lines (a heading line, or up to three consecutive heading lines read together; never a data line). Every width from one to three lines is searched
 * and each distinct smallest place is counted once (release 406 §1); found nowhere or in more than one place, the list is
 * refused by name. The table is the first one after those words: for a web page, the one table whose first data row follows them, with no other table
 * between (TABLE_HEADING_NOT_ADJACENT); for a PDF or Markdown row stream, the rows from the first data row after them to the next table end, a heading
 * of another audience or year, or the same heading form again (as tableScope ends a table). A listed code printed other than once there is held
 * (CODE_NOT_UNIQUE_IN_TABLE). Every row is then bound to its own proven heading by bindRows as before, with its amount under the named column
 * (amountUnderHeading): a code with two different amounts is skipped and never read as one fee. No heading, word, code or amount is written here.
 */
export type NamedTable = { hold: string; lines?: undefined; header?: undefined; table?: undefined; excluded?: undefined }
  | { hold: null; lines: Set<number>; header: string[]; table: string; excluded: string[] };
export type NamedPlacement = { rows: string[]; headings: string[]; place: (rowLine: number) => number; tableOf?: (rowLine: number) => number | undefined;
  tableHeads?: { start: number; end: number; head?: number; skipped?: true }[] };
export function namedTable(R: FeeRules, P: NamedPlacement, sc: Schedule): NamedTable {
  const low = (x: string) => String(x || "").replace(/\s+/g, " ").trim().toLowerCase();
  const want = low(sc.table_heading ?? "");
  if (want.length < 4) return { hold: "table_heading_too_short" };  // fixed: the registration's own lower bound on a heading, as on an amount header
  const H = P.headings;
  const hits: { at: number; w: number }[] = [];
  // every width is searched (release 406 §1): a heading printed once on one line and again wrapped over two is two places, never the first one alone
  for (let w = 1; w <= 3; w++) {
    for (let i = 0; i + w <= H.length; i++) {
      const block = H.slice(i, i + w);
      if (block.some((l) => isRow(R, l)) || !low(block.join(" ")).includes(want)) continue;
      // the smallest window: the words are not already printed inside a shorter one (each place is counted once)
      if (w > 1 && (low(H.slice(i, i + w - 1).join(" ")).includes(want) || low(H.slice(i + 1, i + w).join(" ")).includes(want))) continue;
      hits.push({ at: i, w });
    }
  }
  if (!hits.length) return { hold: "table_heading_not_found" };
  if (hits.length > 1) return { hold: "table_heading_not_unique" };
  const after = hits[0].at + hits[0].w - 1;
  const dataRows = P.rows.map((_, l) => l).filter((l) => dataLine(R, P.rows[l]) && P.place(l) > after);
  if (!dataRows.length) return { hold: "no_rows" };
  const first = dataRows[0];
  let lines: number[];
  if (P.tableOf) {
    // a web page: the one table whose first data row follows the words, and no other table (read or not) begins between them and it
    const t = P.tableOf(first);
    if (t === undefined) return { hold: "table_not_placed" };
    lines = dataRows.filter((l) => P.tableOf!(l) === t);
    const heads = P.tableHeads ?? [];
    const own = heads.filter((b) => !b.skipped && b.start <= P.place(first)).reduce((m, b) => (m === null || b.start > m.start ? b : m), null as null | { start: number });
    if (!own) return { hold: "table_not_placed" };
    if (heads.some((b) => b !== own && b.start > after && b.start < own.start)) return { hold: "table_heading_not_adjacent" };
  } else {
    // a row stream (PDF, Markdown): from the first data row to the next table end, a heading of another audience or year, or the same heading form again
    const year = String(sc.fee_year), want2 = sc.fee_period || "year", period = periodRx(R, want2);
    const bad = (t: string) => R.otherAudience.some((p) => p.test(t)) || yearsIn(t).some((y) => y !== year);
    const sameForm = (t: string) => !!period && period.test(t) && R.headFee.some((p) => p.test(t)) && yearsIn(t).includes(year);
    let end = first;
    while (end < P.rows.length && (dataLine(R, P.rows[end]) || !(R.tableEnd.some((p) => p.test(P.rows[end])) || bad(P.rows[end]) || sameForm(P.rows[end])))) end++;
    lines = dataRows.filter((l) => l >= first && l < end);
  }
  const header = H.slice(hits[0].at, Math.max(after + 1, P.place(first)));
  const counts = new Map<string, number>();
  for (const l of lines) for (const c of codesIn(R, P.rows[l])) counts.set(c, (counts.get(c) ?? 0) + 1);
  const excluded = (sc.codes ?? []).filter((c) => (counts.get(c) ?? 0) !== 1);
  return { hold: null, lines: new Set(lines), header, table: H.slice(hits[0].at, after + 1).join("\n"), excluded };
}

/**
 * CF-247 s2285 FeeSchedule-NamedTableAndColumn, the code below its row (COORD-S1 release 466 §2): a PDF list that prints a course's amounts on one line and
 * its registry code on the line below. Read only for a registration that says so (row_code registry_below) and names its amount column; every other list
 * reads as before. A code line prints exactly one code. Its row is the line directly above it on the same page (lines that print marks only, no letter and no
 * digit, may stand between) and prints no code. The heading is the nearest line above the row, on the same page, whose cells, each joined with the words printed
 * directly above it (up to three lines; a word over two cells, or mostly beside its one cell, belongs to none), name the registration's amount heading in exactly one cell. The row prints as
 * many amounts as the heading prints fee cells, each under its own one; the amount is the one under the named heading. Otherwise the code is refused by name:
 *   CODE_LINE_NOT_ONE_CODE, NO_FEE_ROW_ABOVE_CODE, AMOUNT_HEADING_NOT_FOUND, AMOUNT_HEADING_NOT_UNIQUE, AMOUNTS_DIFFER_FROM_HEADINGS (an amount is missing,
 *   not applicable or one too many), AMOUNT_MARKED (a mark printed at the named amount: its meaning is not this heading's) or AMOUNT_UNDER_HEADING_NOT_READ.
 * No heading, word, code, amount or position is written here.
 */
export type PlacedCell = { x: number; w: number; turn?: 1 | -1 };  // turn (s2308): printed on its side
export type BelowRead = { rows: Row[]; held: Held[]; excluded: Excluded[] };
const HEADING_LINES_ABOVE = 3;  // fixed: a column heading is printed on at most four lines
/** The heading a row stands under, by place (s2285; shared by s2308): the nearest line above it on its page with fee cells, each cell joined with the words printed over it. cols: the heading's columns; fees: those that name a fee; named: those that print the wanted heading. Lines printed on their side beside each other (less than one line's height apart, turned the same way) are one column's heading. */
export function placedHeading(R: FeeRules, rows: string[], cells: PlacedCell[][], page: (l: number) => number | undefined, wanted: string, row: number): { cols: PlacedCell[]; fees: number[]; named: number[] } | null {
  const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim(), text = (l: number) => (rows[l] ?? "").split(" | ");
  const shared = (a: PlacedCell, b: PlacedCell) => Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x), over = (a: PlacedCell, b: PlacedCell) => shared(a, b) > 0;
  // a heading word stands over a column when it touches that column only and at least half of the word is over it: a title above the table is no column's word
  const ownColumn = (w: PlacedCell | undefined, base: PlacedCell[]) => { const on = w ? base.map((b, j) => (over(w, b) ? j : -1)).filter((j) => j >= 0) : []; return on.length === 1 && shared(w!, base[on[0]]) * 2 >= w!.w ? on[0] : -1; };
  for (let i = row - 1; i >= 0 && page(i) === page(row); i--) {
    if (isRow(R, rows[i]) || text(i).length < 2 || text(i).length !== cells[i].length) continue;
    const cols: PlacedCell[] = [], base: string[][] = [];
    text(i).forEach((t, c) => {
      const cell = cells[i][c], last = cols[cols.length - 1];
      if (last && cell.turn && cell.turn === last.turn && cell.x - (last.x + last.w) < cell.w) { base[base.length - 1][cell.turn > 0 ? "push" : "unshift"](t); cols[cols.length - 1] = { x: last.x, w: cell.x + cell.w - last.x, turn: cell.turn }; }
      else { cols.push(cell); base.push([t]); }
    });
    if (cols.length < 3 && !base.every((w) => R.headFee.some((p) => p.test(flat(w.join(" ")))))) continue;  // fixed: a table's heading; or its bottom line alone, printing nothing but fee cells (two or more) under the other words
    for (let k = i - 1; k >= 0 && k >= i - HEADING_LINES_ABOVE && page(k) === page(row) && !isRow(R, rows[k]); k--) {
      const add = base.map(() => [] as string[]);
      text(k).forEach((t, c) => { const j = ownColumn(cells[k][c], cols); if (j >= 0) add[j].push(t); });
      add.forEach((w, j) => base[j].unshift(...w));
    }
    const full = base.map((w) => flat(w.join(" "))), fees = full.map((t, j) => (R.headFee.some((p) => p.test(t)) ? j : -1)).filter((j) => j >= 0);
    if (!fees.length) continue;
    return { cols, fees, named: full.map((t, j) => (t.includes(wanted) ? j : -1)).filter((j) => j >= 0) };
  }
  return null;
}
/**
 * s2308 (releases 467 §3, 471 §2): the amount under the registration's named heading, by its place on the page, for a row that prints its own code and stands under a heading whose cells cannot be
 * counted against the row's (words over several lines, a line between). The row prints as many amounts as the heading prints fee cells, each under its own one. Otherwise the reason, by name.
 */
export type Placed = { cells: PlacedCell[][]; page: (l: number) => number | undefined };
export function placedAmount(R: FeeRules, r: Row, rows: string[], P: Placed, amountHeader: string): { row: Row } | { reason: string } {
  const wanted = String(amountHeader || "").replace(/\s+/g, " ").trim(), text = (rows[r.line] ?? "").split(" | "), at = P.cells[r.line] ?? [];
  const h = wanted.length >= 4 && text.length === at.length ? placedHeading(R, rows, P.cells, P.page, wanted, r.line) : null;  // fixed: the registration's own lower bound on a header
  if (!h || !h.named.length) return { reason: "AMOUNT_HEADING_NOT_FOUND" };
  if (h.named.length > 1) return { reason: "AMOUNT_HEADING_NOT_UNIQUE" };
  const { cols, fees } = h, over = (a: PlacedCell, b: PlacedCell) => Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x) > 0;
  const amounts = text.map((c, j) => (R.cells.some((p) => p.test(c.trim())) ? j : -1)).filter((j) => j >= 0);
  const under = amounts.map((j) => fees.filter((f) => over(at[j], cols[f])));
  if (amounts.length !== fees.length || under.some((u) => u.length !== 1) || new Set(under.flat()).size !== fees.length) return { reason: "AMOUNTS_DIFFER_FROM_HEADINGS" };
  const col = amounts[under.findIndex((u) => u[0] === h.named[0])], cell = col === undefined ? "" : text[col].trim(), codeAt = r.codeCol ?? -1;
  // the named column holds this amount and nothing else: no loose digit or mark beside it, and no further amount below it before the next course (one fee for each of several groups is no single fee)
  const column = cols[h.named[0]], isAmount = (c: string) => R.cells.some((p) => p.test(c.trim()));
  if (col !== undefined && text.some((_, j) => j !== col && over(at[j], column))) return { reason: "AMOUNT_MARKED" };
  for (let l = r.line + 1; col !== undefined && l < rows.length && P.page(l) === P.page(r.line) && !codesIn(R, rows[l]).length; l++) {
    const more = rows[l].split(" | "), place = P.cells[l] ?? [];
    if (more.some((c, j) => isAmount(c) && place[j] && over(place[j], column))) return { reason: "SEVERAL_AMOUNTS_FOR_CODE" };
  }
  if (col === undefined || col <= codeAt || text.slice(codeAt + 1, col).some((c) => cellCodes(R, c.trim()).codes.length)) return { reason: "AMOUNT_COLUMN_OUTSIDE_ROW" };
  const amount = Number(cell.replace(/\/.*$/, "").replace(/[^0-9.]/g, ""));  // read exactly as parseRows reads an amount cell
  if (!cell || !(amount >= R.range[0] && amount <= R.range[1])) return { reason: "AMOUNT_UNDER_HEADING_NOT_READ" };
  return { row: { ...r, amount, feeAt: col, feeCol: col, cell, placed: true } };
}
export function codeBelowRows(R: FeeRules, rows: string[], cells: PlacedCell[][], page: (l: number) => number | undefined, amountHeader: string): BelowRead {
  const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim(), wanted = flat(amountHeader);
  const out: BelowRead = { rows: [], held: [], excluded: [] };
  const text = (l: number) => (rows[l] ?? "").split(" | ");
  const shared = (a: PlacedCell, b: PlacedCell) => Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x);
  const over = (a: PlacedCell, b: PlacedCell) => shared(a, b) > 0;
  const marks = (l: number) => text(l).every((c) => !/[\p{L}\p{N}]/u.test(c));
  const isAmount = (c: string) => R.cells.some((p) => p.test(c.trim()));
  const heading = (row: number) => placedHeading(R, rows, cells, page, wanted, row);
  for (let l = 0; l < rows.length; l++) {
    const codes = [...new Set(codesIn(R, rows[l]))];
    if (!codes.length) continue;
    if (codesIn(R, rows[l]).length !== 1) { out.held.push({ codes, reason: "CODE_LINE_NOT_ONE_CODE" }); continue; }
    const code = codes[0], drop = (line: number, reason: string) => out.excluded.push({ code, line, reason });
    let d = l - 1;
    while (d >= 0 && page(d) === page(l) && marks(d)) d--;
    if (d < 0 || page(d) !== page(l) || codesIn(R, rows[d]).length || text(d).length !== cells[d].length || !text(d).some(isAmount)) { drop(l, "NO_FEE_ROW_ABOVE_CODE"); continue; }
    const h = wanted.length >= 4 ? heading(d) : null;  // fixed: the registration's own lower bound on a header
    if (!h || !h.named.length) { drop(d, "AMOUNT_HEADING_NOT_FOUND"); continue; }
    if (h.named.length > 1) { drop(d, "AMOUNT_HEADING_NOT_UNIQUE"); continue; }
    const { cols, fees } = h, column = cols[h.named[0]];
    const amounts = text(d).map((c, j) => (isAmount(c) ? j : -1)).filter((j) => j >= 0);
    const under = amounts.map((j) => fees.filter((f) => over(cells[d][j], cols[f])));
    if (amounts.length !== fees.length || under.some((u) => u.length !== 1) || new Set(under.flat()).size !== fees.length) { drop(d, "AMOUNTS_DIFFER_FROM_HEADINGS"); continue; }
    // a mark printed at the named amount, in the row, on a marks line below it or on the line directly above it
    const near = [d, ...Array.from({ length: l - d - 1 }, (_, k) => d + 1 + k), ...(d > 0 && page(d - 1) === page(d) && marks(d - 1) ? [d - 1] : [])];
    if (near.some((k) => text(k).some((c, j) => cells[k][j] && !/[\p{L}\p{N}]/u.test(c) && over(cells[k][j], column)))) { drop(d, "AMOUNT_MARKED"); continue; }
    const at = amounts[under.findIndex((u) => u[0] === h.named[0])], cell = at === undefined ? "" : text(d)[at].trim();
    const amount = Number(cell.replace(/\/.*$/, "").replace(/[^0-9.]/g, ""));  // read exactly as parseRows reads an amount cell
    if (!cell || !(amount >= R.range[0] && amount <= R.range[1])) { drop(d, "AMOUNT_UNDER_HEADING_NOT_READ"); continue; }
    out.rows.push({ code, title: "", amount, raw: `${rows[l]} / ${rows[d]}`, line: d, codeLine: l, feeAt: at, feeCol: at, cell, cellCount: text(d).length, amountCells: 1 });
  }
  return out;
}
