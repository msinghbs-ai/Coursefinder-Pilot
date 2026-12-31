import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { getDocumentProxy } from "npm:unpdf@0.12.1";
import { parseUqTable1, parseUqTable3Minimum } from "./elp.ts";
import { htmlRowsWithHeads } from "./html-rows.ts";
import { groupRulesFrom, readGroupRows, type GroupRules } from "./group-rows.ts";  // CF-247 s2238 FeeSchedule-GroupRow
import { scheduleHeaderPrinted } from "./header.ts";  // v7.2 close item 3
import { markdownRows } from "./md-rows.ts";
import { applyChunks, stopsTheList, sumNative, sumVerified } from "./apply-chunks.ts";  // CF-247 s1880 (PR C)
import { splitBlockConfigured, splitBlockRead, type SplitBlockRules } from "./split-block.ts";  // CF-247 s2061
import { type Cell, tablesStatementConfigured, tablesStatementRead } from "./tables-statement.ts";  // CF-247 s2363
import { feeDispatch, FEE_OP, FEE_OP_VERSION, operationOnly, type Dispatch } from "./ops-dispatch.ts";  // CF-247 s2197 Untether-Cutover step 2 (fee)
import { corePointerHeld } from "./ops-dispatch.ts";  // CF-247 s2335 FeeRun-StoredCopyOnly
import { changedCopyHeld, COPY_CHANGED } from "./ops-dispatch.ts";  // CF-247 s2344 FeeList-ChangedCopyHeld
import { type Trial } from "./ops-dispatch.ts";  // CF-247 s2346 FeeList-ChangedCopyQualify
import { fcClient } from "../coverage-sweep/firecrawl.ts";  // s1334: the one Firecrawl client (logged in pipeline.firecrawl_calls)

// CF-247 Decision 162 step 2: provider international fee schedules (one document per provider per fee year).
// v0.1.0: inspect mode only — fetch a schedule from an allow-listed university host and return its text laid out
// as rows (grouped by line, ordered left to right), so each provider's parser rule is written against the real
// document. Nothing is written. Invoked only with a one-time Pilot nonce.
const VERSION = "fee-schedule-etl-v0.9.47";  // CF-247 s2202 FeeSchedule-RegistrationState (COORD-S1 release 257 §2): a dry run that read the address (direct or Firecrawl) stores the exact bytes it read as evidence (the capture path, svc_fee_schedule_capture_v1, once per sha-256; own site and robots.txt checked) and records that evidence id. CF-247 s2201 FeeSchedule-RegistrationState: mode dry_run records its result (svc_fee_schedule_dry_run_record_v1). CF-247 s2173 (COORD-S1 release 163 §2 and §4): a currency sign printed as its own cell is read with the amount beside it (currency-cells.ts); an apply whose bytes equal a readable stored copy of the registered address cites that copy and stores none (svc_fee_schedule_same_copy_v1). CF-247 s2061 Engine-FeeScheduleSplitBlock: a list whose year and international audience are printed once for the document (its title and audience lines) and whose courses are code-opened blocks with one configured fee line each is read through fees.schedule_block_* (split-block.ts). CF-247 s2042 Engine-FieldScopedFingerprint: the digest of the fee-schedule Acceptance Rules (fees.schedule_*, fees.period_patterns) is taken when the rules are read, carried on every verified row and compared by the verified apply, which holds the list if the rules changed since the read and writes the digest on each receipt. CF-247 s2031 Engine-FeeSchedulePreviewOverlay: mode preview_overlay reads the stored copy with request-scoped candidate rules and an optional candidate registration, writes nothing, and returns the rolled-back simulation of the existing proof path. CF-247 s2021 Engine-FeeScheduleFirstYearPeriod: a printed period outside the built-in units (first_year) is read through fees.period_patterns. CF-247 s2020: row provenance checks structural lines only, not other data rows. CF-247 s2017: a data row naming another audience or year holds its codes; the amount header is proved in the proven table only. CF-247 s2013: listed-code schedules read only the proven table block; literal code occurrences; heading windows never span data. CF-247 s2012: contiguous heading block; typed row provenance for scoped registrations. CF-247 s2010: a code-only multi-code cell is one row per code; a code printed elsewhere or a mixed cell is held. CF-247 s2007: a table heading naming another audience holds; a document audience line printing another year is refused. CF-247 s2005: a heading stating the audience first; the document-title audience only as fallback, with its line in the receipt. s2000: document-title audience (fees.schedule_document_audience_patterns); CF-247 s1880 (PR C): a list is applied in chunks of reading.fee_schedule_apply_rows, cut between course codes CF-247 s2207 FeeSchedule-RepeatedHeading (COORD-S1 release 261 §1): a table heading printed again word for word, with only clean data rows between the prints, carries the same table on (scheduleTableScope, tableBlockProvenance); any other text between them refuses as before; each listed code is counted across the joined blocks. CF-247 s2208 FeeSchedule-AudienceCompanion (COORD-S1 release 261 §2): a list that proves no audience itself may be proved by its registration's one companion copy of the university's own page (svc_fee_schedule_audience_companion_v1), its verbatim line checked against that stored copy (audienceCompanionCheck); the audience only. Release 271 §4: a year or the fee word joined by an underscore ("Fees_2027") is read as printed (the heading, block, scope and companion checks); a file name or an address in a companion line is never audience proof. CF-247 s2207 release 288 section 3 (i): page furniture (a non-data line recurring on every page of the PDF, digits read as one shape) between two prints of one heading is skipped by the join (pageFurniture). CF-247 s2208 release 288 section 3 (ii): every verified row carries the companion copy id and hash this read checked, and the apply cites that copy. CF-247 s2207 release 292 section 1 and release 293 section 5: a line that opens another table (the SCOPE_NEXT shape or a period heading, opensTable) is never page furniture; a number that changes from page to page is furniture only where it equals the page's own number on every page (printed once a page), and such a page-number line is never joined inside a table's header zone. CF-247 s2197 Untether-Cutover step 2 (fee) (COORD-S1 releases 320 §2 (a) to (c), 321 §2, 324 §2 (b)): a stored-copy dry run or apply of a registered list asks the read pointer which reader reads it (ops-dispatch.ts feeDispatch); old (no core pointer, or the copy, registration, rule set or reader build changed) is today's parser unchanged; core is the reader container's fee_schedule_block on the signed /ops-v1 route, its signed answer checked and its rows mapped one to one; a refused core read writes nothing (FEE_OPERATION_REFUSED). CF-247 s2197 release 332 §2: every verified apply row names the read that produced it (route, operation, build, rule digest, stored copy) and the verified apply keeps it on each receipt (detail.read). CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1; release 280 §2): a registered list whose basis is a whole-course total (registrations_v2 groupRows) is read only by its group rows from its stored web copy: each configured row label printed once as a row's first cell, each amount column found by its configured header words and carrying its registered length (fees.schedule_group_row_codes, fees.schedule_group_columns, group-rows.ts); the column a course takes is its registered length (svc_fee_schedule_group_pick_v1); the verified apply proves the course's own page prints the group. A core read of such a list is refused by name. CF-247 s2285 (COORD-S1 release 466 §2): the dispatcher hands a registration's own reading statements (row code, amount under its heading, named table; s2225, s2234, s2285) to the container operation, and a list that states one is never read by this parser (FEE_SCHEDULE_OPERATION_ONLY). CF-247 OpsAnswer-BuildIdentity (COORD-S1 release 502): a signed list reading that names the image code recorded on the confirmed build's own confirmation is that build's. CF-247 s2335 FeeRun-StoredCopyOnly (COORD-S1 release 558 §3): a dry run or apply that reads the address itself (not retained_only) of a list the read pointer has switched to the reader container, or of a list whose layout setting is read only from a stored copy (fees.schedule_block_*), is refused by name (FEE_SCHEDULE_STORED_COPY_REQUIRED) instead of falling to today's parser; store the address first (mode capture), then read that copy with retained_only.. v0.9.47, CF-247 s2361 FeeSchedule-VocationalRowsBySetting (COORD-S1 release 648): a named vocational course of a list that says so counts from the platform's own lowest fee for its level (codeFloors) CF-247 s2363 FeeSchedule-YearFromTablesStatement (COORD-S1 releases 648 and 651): a stored PDF list that names its codes may take its year and audience from the university's own one sentence for the tables that follow it (fees.schedule_tables_statement_patterns), judged by printed places (tables-statement.ts).
// v0.9.43: CF-247 s2317 FeeSchedule-RegisterOnCoreRead (release 514 §4): register_source of an exact stored copy asks the read pointer too, as a dry run and an apply do
// was v0.9.17 (v7.2 close item 3): a declared amount column header printed on the stored document goes with each row
// was v0.9.16 (PR-B B1): hosts, English tables, amount cells, range and excluded titles are data, not code
// v0.9.15 (header): s1801: route order from the reader rule fees.schedule_routes; s1819: Firecrawl runs wherever the order puts it; PR-A A5: fees kept as printed
// v0.9.15 (CF-247 v7.2 PR-A A5 and A9, 9 Dec 2026): a fee printed per semester, session, trimester or term is kept as printed with its period
// (never multiplied by periods_per_year; decisions D78 and C44 superseded 8 Dec); every mode reads the registrations through
// svc_fee_schedule_registrations_v2 (held registrations for a dry run only).
// v0.9.9 (s1608): dry run and apply from a stored capture (storage_path) when the site refuses the direct read
// v0.9.8 (s1602): held registrations dry-run only; per-session amounts annualised; ranges and codes with differing fees skipped
// v0.9.9 (s1608, Platform Admin 4 Dec 2026 16:46 (3), FI-20261204-019 (4)): when the site refuses the direct read (401, 403, 406, 429) and the request
// names a stored capture (storage_path), the schedule is read from that capture before any paid route: the capture must be an evidence row taken
// from the registration's own address (svc_fee_schedule_stored_capture_v1) and its bytes must still match its stored sha-256. A PDF capture is read
// as a PDF, an HTML capture as HTML, and a Markdown capture (.md, or .md.gz unzipped) as its table rows (md-rows.ts). Apply records the capture
// itself as the evidence (no copy is made) and stays per row when the request names codes.
// v0.9.6 (s1510, Platform Admin 1 Dec 2026 17:00 AEDT): mode capture stores a registered schedule as evidence only (one plain read, robots.txt respected,
// $0, no Firecrawl), with its SHA-256 and page count; no fee is read or written. A schedule registered captureOnly (TAFE NSW 2027 higher education, 30
// March 2026, 19 pages, per-subject tables) is refused by dry_run and apply until its extraction is registered.
// v0.9.5 (s1396, PC-20261130-GDAM-UNBLOCK, Platform Admin 30 Nov 2026 10:37): the Deakin 2027 International Course Guide (official PDF, its course
// tables print "FEE 2027 annual cost") is registered for the course codes the registration names only (codes); a run naming another code is
// refused, and a run naming none reads only the registered codes. Every other schedule is unchanged.
// v0.9.0 (s1327, Platform Admin 28 Nov 2026 06:54, scoped exception for UNE and TAFE Queensland only): a registered schedule may be an
// official HTML page (format "html"), read as its tables by html-rows.ts htmlRows with the same row rule; it is stored as evidence as text/html.
// UNE 2027 course fees (annual: two full-time trimesters) and the TAFE Queensland 2027 higher education table (annual indicative) are
// registered; TAFE Queensland's vocational tables (whole-of-course totals) are never read.
// v0.8.0: check_documents - fetch every registered fee schedule and English table and record its SHA-256
// (svc_provider_document_check_record); a changed document is marked for review, nothing is applied.
// v0.7.1: English table section headers matched in upper case only ("Higher Degree by Research ..." is a program).
// v0.7.0: English requirement tables (Decision 162 step 4). elp_dry_run parses the provider's higher-than-minimum
// table and minimum-entry table and returns the full reconciliation (svc_english_table_preview); elp_apply stores
// both files as evidence and writes only courses with no English requirement (svc_english_table_apply). Apply is
// refused when the parser reports any issue or unassigned program.
// v0.6.0: inspect can return PDF text items with their positions (positions: true), for column-based tables
// such as the UQ English Language Proficiency Table 1. Read only.
// v0.5.0: inspect of university English-requirement pages (UQ, Western Sydney, Macquarie, UWA) returns the page
// text as lines (tags removed), so each provider's English rule is written against the real page. Read only.
// v0.4.1: annual fee floor $12,000 and English-language programs excluded (Charles Darwin lists English for
// Academic Purposes modules at $5,500 per module, which are not annual course fees).
// v0.4.0: fees written "A$37,800/year" accepted; rows holding several courses side by side (two-column pages)
// are split at each CRICOS code, each course taking the first fee after its own code.
// v0.3.0: apply — the schedule file is stored as evidence and svc_fee_schedule_apply writes each bound row through
// the governed course-facts path (Decision 162 step 2).
// v0.2.0: dry_run — parse a registered schedule and compare it with the catalogue (svc_fee_schedule_preview).
// Parser rule (all registered schedules): a row holding exactly one CRICOS course code; the fee is the first
// whole-dollar amount after that code (the annual fee for one full-time year); the title is the first cell.
// v0.9.7 (3 Dec 2026, CF-247 s1570, S1-Build; Platform Admin direction 13:15, Stage 4c): the registered schedules are data
// (pipeline.fee_schedule_registrations, read per request through public.svc_fee_schedule_registrations_v1); the list once written here is retired.
// A registration's header pattern is stored as text and compiled here; a held registration is not handed over, so it cannot run.
type Schedule = { provider_cricos: string; url: string; fee_year: number; basis: string; label: string; format?: "html"; header?: RegExp; bareAmounts?: boolean; amountHeader?: string; codes?: string[]; captureOnly?: boolean; held?: boolean; fee_period?: string; periods_per_year?: number;
  codeFloors?: Record<string, number>;  // CF-247 s2361: the lowest fee each named vocational course counts from (svc_fee_schedule_registrations_v2 codeFloors)
  groupRows?: boolean };  // CF-247 s2238: a whole-course total list read by group rows (svc_fee_schedule_registrations_v2 groupRows)

function schedulesFrom(rows: Record<string, any> | null): Record<string, Schedule> {
  const out: Record<string, Schedule> = {};
  for (const [k, v] of Object.entries(rows || {})) {
    out[k] = { provider_cricos: String(v.provider_cricos), url: String(v.url), fee_year: Number(v.fee_year), basis: String(v.basis), label: String(v.label),
               ...(v.format === "html" ? { format: "html" as const } : {}), ...(v.header ? { header: new RegExp(String(v.header), "i") } : {}),
               ...(v.bareAmounts ? { bareAmounts: true } : {}), ...(typeof v.amountHeader === "string" && v.amountHeader.trim() ? { amountHeader: String(v.amountHeader) } : {}), ...(Array.isArray(v.codes) ? { codes: v.codes.map(String) } : {}), ...(v.captureOnly ? { captureOnly: true } : {}),
               ...(v.held ? { held: true } : {}), ...(v.fee_period ? { fee_period: String(v.fee_period) } : {}), ...(Number(v.periods_per_year) > 0 ? { periods_per_year: Number(v.periods_per_year) } : {}),
               ...(v.groupRows === true ? { groupRows: true } : {}), ...codeFloorsOf(v) };
  }
  return out;
}
// CF-247 s2361: the lowest fees the database gives for a list's named courses; a code the list does not name, or a value that is no amount, counts for nothing
export function codeFloorsOf(v: Record<string, any>): { codeFloors?: Record<string, number> } {
  if (!v.codeFloors || typeof v.codeFloors !== "object" || !Array.isArray(v.codes)) return {};
  const named = new Set(v.codes.map(String));
  const kept = Object.entries(v.codeFloors as Record<string, unknown>).filter(([c, n]) => named.has(c) && typeof n === "number" && Number.isFinite(n) && n > 0) as [string, number][];
  return kept.length ? { codeFloors: Object.fromEntries(kept) } : {};
}
function htmlTextLines(html: string): string[] {
  return html.replace(/<(script|style|noscript)[\s\S]*?<\/\1>/gi, " ").replace(/<\/(p|li|tr|h[1-6]|div|td|th)>/gi, "\n")
    .replace(/<br\s*\/?>/gi, "\n").replace(/<[^>]+>/g, " ").replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&#39;|&rsquo;/g, "'")
    .split("\n").map((line) => line.replace(/\s+/g, " ").trim()).filter((line) => line.length > 2);
}

// CF-247 s2000 Engine-FeeScheduleHeadingRules (Platform Admin approval by name, 17 Dec 2026 23:13): the audience may also be proved by the document's own
// opening section (the rows before its first table row) matching the university's fees.schedule_document_audience_patterns; the year (only the target
// year), the fee word and the period are still proved by the table's own heading
export function documentAudienceLine(rows: string[], patterns: RegExp[]): string | null {
  if (!patterns.length) return null;
  // CF-247 s2013: a multi-code cell starts the table too, so an audience line printed below data is never the document's opening
  const first = rows.findIndex((r) => r.split(" | ").some((c) => CODE_CELL.test(c.trim()) || /^\d{6}[0-9A-Z](?:\s*,\s*\d{6}[0-9A-Z])+$/.test(c.trim())));
  return rows.slice(0, first < 0 ? rows.length : first).find((r) => patterns.some((p) => p.test(r)))?.trim() || null;
}
export function documentAudienceProved(rows: string[], patterns: RegExp[]): boolean {
  return documentAudienceLine(rows, patterns) !== null;
}
// CF-247 s2021: the printed period's heading wording: the built-in units, else the university's own fees.period_patterns entries for that period
export function schedulePeriodRx(unit: string, periodPatterns: Record<string, RegExp[]> = {}): RegExp | null {
  return unit === "year" ? /\b(annual(?:ly)?|per (?:year|annum|eftsl)|full[- ]time year)\b/i
    : unit === "semester" ? /\bper semester\b/i
    : unit === "trimester" ? /\bper trimester\b/i
    : unit === "session" ? /\bper session\b/i
    : unit === "term" ? /\bper term\b/i
    // Engine-FeeScheduleFirstYearPeriod: any other printed period (first_year) is read only through configuration; none configured: nothing is read
    : periodPatterns[unit]?.length ? new RegExp(periodPatterns[unit].map((p) => p.source).join("|"), "i")
    : null;
}
// CF-247 s2363: an amount heading states the period in a built-in wording or in the university's own (fees.period_patterns for that period)
export function statementPeriodRx(unit: string, periodPatterns: Record<string, RegExp[]> = {}): RegExp | null {
  const all = [schedulePeriodRx(unit), ...(periodPatterns[unit] ?? [])].filter((p): p is RegExp => !!p);
  return all.length ? new RegExp(all.map((p) => `(?:${p.source})`).join("|"), "i") : null;
}
export function retainedScheduleYearContext(rows: string[], schedule: Pick<Schedule, "fee_year" | "fee_period">, documentAudience: RegExp[] = [],
                                            otherAudience: RegExp[] = [], periodPatterns: Record<string, RegExp[]> = {}, preferHeader?: string,
                                            companionLine: string | null = null): string | null {
  const year = String(schedule.fee_year);
  if (!/^\d{4}$/.test(year)) return null;
  const unit = schedule.fee_period || "year";
  const period = schedulePeriodRx(unit, periodPatterns);
  if (!period) return null;
  // CF-247 release 271 §4: a year or the fee word joined to the text beside it by an underscore ("Fees_2027") is read as printed; a letter or a digit
  // still joins (no year is read inside a longer word or number). The same form is used by the block, scope and companion checks.
  const years = /(?<![0-9A-Za-z])20[0-9]{2}(?![0-9A-Za-z])/g;  // release 271 §4
  let headingStart = -1;  // CF-247 s2012: where the chosen heading starts, for the contiguous block check
  // CF-247 s2021: when the registration declares its amount header, the table whose own header lines print it is chosen among qualifying headings
  // (per-table proof); with none printing it the first qualifying heading is kept, as before, and the amount header proof then fails for it
  const norm = (t: string) => t.replace(/\s+/g, " ").trim().toLowerCase();
  const prefer = preferHeader ? norm(preferHeader) : "";
  const region = (start: number) => { const out: string[] = []; for (let i = start; i < rows.length && out.length < 6; i++) { if (/\b\d{6}[0-9A-Z]\b|\$\s?\d/.test(rows[i])) break; out.push(rows[i]); } return norm(out.join(" ")); };
  // strict: only a heading whose table prints the declared amount header (with none declared, every qualifying heading)
  const heading = (needAudience: boolean, strict = true): string | null => {
    let first: { start: number; candidate: string } | null = null;
    const pick = (start: number, candidate: string): boolean => {
      if (!prefer || region(start).includes(prefer)) { headingStart = start; first = null; return true; }
      if (!strict) first ??= { start, candidate };
      return false;
    };
    for (let start = 0; start < rows.length; start++) {
      // A short, contiguous heading may wrap in a PDF. Keep the exact displayed lines for the receipt.
      for (let width = 1; width <= 3 && start + width <= rows.length; width++) {
        const displayed = rows.slice(start, start + width).join("\n").trim();  // the exact displayed lines, kept for the receipt
        const candidate = displayed.split("_").join(" ");  // release 271 §4: an underscore joins nothing ("Fees_2027" reads as "Fees 2027")
        if (candidate.length > 400) break;
        const yearsShown: readonly string[] = candidate.match(years) ?? [];
        // CF-247 s2013: a heading window never spans a data row (a course code or an amount)
        if (rows.slice(start, start + width).some((line) => /\b\d{6}[0-9A-Z]\b|\$\s?\d/.test(line))) break;
        if (otherAudience.some((p) => p.test(candidate))) continue;  // CF-247 s2007: a heading naming another audience is never this table's proof
        if (yearsShown.includes(year) && yearsShown.every((shown) => shown === year) &&
          (!needAudience || /\binternational\b/i.test(candidate)) && /\b(tuition|fees?)\b/i.test(candidate) && period.test(candidate)) {
          if (pick(start, displayed)) return displayed;
          break;
        }
      }
    }
    if (first) { headingStart = (first as { start: number }).start; return (first as { candidate: string }).candidate; }
    return null;
  };
  // CF-247 s2005: a heading that states the audience itself is always preferred (exactly as before s2000). Only when none qualifies does the
  // document's own audience line (fees.schedule_document_audience_patterns) prove it, and then the receipt carries that line with the heading.
  // CF-247 s2021: with a declared amount header, the headings of its own table are tried first in the same order; then, as before, any heading
  const own = heading(true);
  if (own) return own;
  // CF-247 s2208 FeeSchedule-AudienceCompanion: only when the list proves no audience itself, the registration's companion line, already checked
  // against its own stored copy (audienceCompanionCheck), stands where the document's audience line would
  const audienceLine = documentAudienceLine(rows, documentAudience) ?? companionLine;
  const audienceOk = !!audienceLine && !(audienceLine.match(years) ?? []).some((shown) => shown !== year);  // CF-247 s2007
  let table = audienceOk ? heading(false) : null;
  if (!table && prefer) {  // no table prints the declared header: the first qualifying heading, as before s2021 (its amount header proof then fails)
    const anyOwn = heading(true, false);
    if (anyOwn) return anyOwn;
    table = audienceOk ? heading(false, false) : null;
  }
  if (!audienceOk) return null;
  // CF-247 s2007: the table's own heading decides first: one naming another audience (fees.schedule_other_audience_patterns) is held
  if (!table || otherAudience.some((p) => p.test(table))) return null;
  // CF-247 s2012 (PC-V743-AU53-15): the heading block is contiguous; a narrower window never hides a conflict printed just above it. The two lines
  // before the chosen heading must not name another audience or print another year.
  const above = rows.slice(Math.max(0, headingStart - 2), Math.max(0, headingStart)).join("\n");
  if (otherAudience.some((p) => p.test(above)) || (above.match(years) ?? []).some((shown) => shown !== year)) return null;
  return `${audienceLine}\n${table}`;
}

// CF-247 s2208 FeeSchedule-AudienceCompanion (COORD-S1 release 261 §2): a registration may name one stored copy of the university's own page that
// proves who pays for the list, with its verbatim line. It proves the audience only. It counts only when the line is on that stored copy (its text, not
// the registration's word), names the international audience under the university's own audience rules (fees.schedule_document_audience_patterns, none
// of fees.schedule_other_audience_patterns) with no other year, the page links this list or prints its exact title and year, and the list itself names
// no other audience. The own-site check and the copy's bytes are checked by the caller. Each failure has its own reason.
export function audienceCompanionCheck(p: { quote: string; companionLines: string[]; companionHtml: string; listUrl: string; listTitle: string; feeYear: number;
    listLines: string[]; documentAudience: RegExp[]; otherAudience: RegExp[] }): { ok: boolean; line: string | null; reason?: string } {
  const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
  const quote = flat(p.quote), year = String(p.feeYear);
  if (!quote) return { ok: false, line: null, reason: "AUDIENCE_COMPANION_NO_LINE" };
  // release 271 §4: a file name or an address is never audience proof: the audience words must stand in the line with every address and file name removed
  const fileOrAddress = /\b(?:https?:\/\/|www\.)\S+|\S+\.(?:pdf|docx?|xlsx?|html?|aspx?|php)\b/gi;
  const prose = flat(quote.replace(fileOrAddress, " "));
  if (!p.companionLines.some((l) => flat(l).includes(quote))) return { ok: false, line: null, reason: "AUDIENCE_COMPANION_LINE_NOT_ON_COPY" };
  if (!p.documentAudience.length || !p.documentAudience.some((r) => r.test(prose)) || p.otherAudience.some((r) => r.test(quote))) {
    return { ok: false, line: null, reason: "AUDIENCE_COMPANION_LINE_NOT_THE_AUDIENCE" };
  }
  if ((quote.match(/(?<![0-9A-Za-z])20[0-9]{2}(?![0-9A-Za-z])/g) ?? []).some((y) => y !== year)) return { ok: false, line: null, reason: "AUDIENCE_COMPANION_LINE_OTHER_YEAR" };
  const norm = (u: string) => { try { const x = new URL(u.replace(/&amp;/g, "&")); return (x.host + x.pathname).replace(/\/+$/, "").toLowerCase() + x.search } catch { return "" } };
  let base: URL | null = null;
  try { base = new URL(p.listUrl) } catch { base = null }
  const want = norm(p.listUrl);
  const links = [...String(p.companionHtml || "").matchAll(/href\s*=\s*["']([^"']+)["']/gi)].map((m) => { try { return norm(new URL(m[1].replace(/&amp;/g, "&"), base ?? undefined).toString()) } catch { return "" } });
  const linked = !!want && links.includes(want);
  const title = flat(p.listTitle);
  const named = title.length >= 8 && p.companionLines.some((l) => flat(l).includes(title) && (flat(l).match(/(?<![0-9A-Za-z])20[0-9]{2}(?![0-9A-Za-z])/g) ?? []).includes(year));  // fixed: a title shorter than a heading proves nothing
  if (!linked && !named) return { ok: false, line: null, reason: "AUDIENCE_COMPANION_DOES_NOT_NAME_THE_LIST" };
  if (p.listLines.some((l) => p.otherAudience.some((r) => r.test(l)))) return { ok: false, line: null, reason: "AUDIENCE_COMPANION_LIST_NAMES_OTHER_AUDIENCE" };
  return { ok: true, line: quote };
}

// PR-B B1 (CF-247, COORD-20261209-020): the English language tables a university publishes are rows of pipeline.english_table_registrations,
// read per request (svc_english_table_registrations_v1); none is written here
type EnglishTable = { provider_cricos: string; table1: string; table3: string; label: string };
async function englishTables(c: any): Promise<Record<string, EnglishTable>> {
  const { data, error } = await c.rpc("svc_english_table_registrations_v1", {});
  if (error) throw Error("English table register: " + error.message);
  return (data && typeof data === "object") ? data as Record<string, EnglishTable> : {};
}
const CODE_CELL = /^\d{6}[0-9A-Z]$/;
// CF-247 s2010 Engine-FeeScheduleMultiCodeCell (Platform Admin approval by name, 18 Dec 2026 08:09): a cell made only of course codes separated by commas
// is one row per code, each with that row's own amount and the schedule's printed period (never annualised). A code from such a cell that is printed
// anywhere else in the schedule, or a cell that holds two or more codes beside any other text, is held (identity), never guessed.
const MULTI_CODE_CELL = /^\d{6}[0-9A-Z](?:\s*,\s*\d{6}[0-9A-Z])+$/;
const ANY_CODE = /\b\d{6}[0-9A-Z]\b/g;
export function cellCodes(c: string): { codes: string[]; multi: boolean; mixed: boolean } {
  const v = c.trim();
  if (CODE_CELL.test(v)) return { codes: [v], multi: false, mixed: false };
  if (MULTI_CODE_CELL.test(v)) return { codes: v.split(",").map((x) => x.trim()), multi: true, mixed: false };
  return { codes: [], multi: false, mixed: (v.match(ANY_CODE) ?? []).length >= 2 };
}
// PR-B B1: how an amount cell is printed, the plausible amount range and the rows that are not courses are reader rules (fees.schedule_amount_cell_patterns,
// fees.schedule_amount_range, fees.schedule_exclude_title_patterns), read for the schedule's provider; with no rule row nothing is read
export type ReadRules = { cells: RegExp[]; range: [number, number]; codeFloors?: Record<string, number>; exclude: RegExp[]; docAudience?: RegExp[]; otherAudience?: RegExp[]; periodPatterns?: Record<string, RegExp[]>;
  splitBlock?: SplitBlockRules;  // CF-247 s2061
  tablesStatement?: string[];  // CF-247 s2363: fees.schedule_tables_statement_patterns
  group?: { ok: true; rules: GroupRules } | { ok: false; reason: string } | null };  // CF-247 s2238: fees.schedule_group_row_codes and fees.schedule_group_columns
// CF-247 s2021: fees.period_patterns entries ("period=pattern", PostgreSQL regular expression fragments, case ignored) as JavaScript patterns by period;
// the verified apply re-reads the same entries in the database and matches them against the same proved heading
export function periodPatternMap(v: unknown): Record<string, RegExp[]> {
  const out: Record<string, RegExp[]> = {};
  if (!Array.isArray(v)) return out;
  for (const e of v.map(String)) {
    const at = e.indexOf("="), period = e.slice(0, at).trim(), body = e.slice(at + 1).trim();
    if (at < 1 || !body) continue;
    try { (out[period] ||= []).push(new RegExp(body.replace(/\[\[:space:\]\]/g, "\\s").replace(/\\[mMy]/g, "\\b"), "i")); } catch { /* an invalid entry reads nothing */ }
  }
  return out;
}
// CF-247 s2031 Engine-FeeSchedulePreviewOverlay: the fee reader rules a preview may override for one request (never stored)
const OVERLAY_RULE_KEYS = ["schedule_amount_cell_patterns", "schedule_amount_range", "schedule_exclude_title_patterns",
  "schedule_document_audience_patterns", "schedule_other_audience_patterns", "period_patterns", "schedule_tables_statement_patterns"];
// CF-247 s2031: a candidate registration has the register's own shape (svc_fee_schedule_registrations_v2), under a new key; it is never stored
const OVERLAY_REGISTRATION_KEYS = ["schedule_key", "provider_cricos", "url", "fee_year", "basis", "fee_period", "periods_per_year", "label", "format",
  "header", "bareAmounts", "amountHeader", "codes"];
export function overlayProblem(body: any, schedules: Record<string, Schedule>): string | null {
  if (body.retained_only !== true || !t(body.storage_path) || !/^[a-f0-9]{64}$/.test(t(body.expected_sha256))) return "OVERLAY_NEEDS_RETAINED_COPY";
  if (body.codes !== undefined || body.apply !== undefined || body.commit !== undefined || body.token !== undefined) return "OVERLAY_MIXED_MODE";
  const base = schedules[t(body.schedule)];
  if (!base) return "OVERLAY_UNKNOWN_SCHEDULE";
  const rules = body.rules ?? {};
  if (typeof rules !== "object" || Array.isArray(rules)) return "OVERLAY_RULES_NOT_AN_OBJECT";
  for (const [k, v] of Object.entries(rules)) {
    if (!OVERLAY_RULE_KEYS.includes(k)) return "OVERLAY_RULE_NOT_ALLOWED";
    if (!Array.isArray(v) || !(v as unknown[]).every((x) => typeof x === "string" || typeof x === "number")) return "OVERLAY_RULE_VALUE_INVALID";
  }
  const r = body.registration;
  if (r !== undefined) {
    if (typeof r !== "object" || Array.isArray(r) || r === null) return "OVERLAY_REGISTRATION_INVALID";
    if (Object.keys(r).some((k) => !OVERLAY_REGISTRATION_KEYS.includes(k))) return "OVERLAY_REGISTRATION_FIELD_NOT_ALLOWED";
    if (!t(r.schedule_key) || schedules[t(r.schedule_key)]) return "OVERLAY_REGISTRATION_IDENTITY_TAKEN";
    if (t(r.url) !== base.url || t(r.provider_cricos) !== base.provider_cricos || Number(r.fee_year) !== base.fee_year) return "OVERLAY_REGISTRATION_NOT_THE_SAME_DOCUMENT";
    // a candidate registration previews named keys only, each inside the parent's own scope when the parent lists codes
    if (!Array.isArray(r.codes) || !r.codes.length || !r.codes.every((x: unknown) => CODE_CELL.test(t(x)))) return "OVERLAY_SCOPE_NOT_LISTED";
    if (base.codes && r.codes.some((x: unknown) => !base.codes!.includes(t(x)))) return "OVERLAY_SCOPE_OUTSIDE_PARENT";
  }
  if (!Object.keys(rules).length && r === undefined) return "OVERLAY_EMPTY";
  return null;
}
export function canonicalJson(v: unknown): string {
  if (Array.isArray(v)) return "[" + v.map(canonicalJson).join(",") + "]";
  if (v && typeof v === "object") return "{" + Object.keys(v as object).sort().map((k) => JSON.stringify(k) + ":" + canonicalJson((v as any)[k])).join(",") + "}";
  return JSON.stringify(v ?? null);
}
async function sha256Hex(s: string): Promise<string> {
  return [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))].map((x) => x.toString(16).padStart(2, "0")).join("");
}
export function overlaySchedule(r: any): Schedule {
  const { schedule_key, ...cfg } = r;
  return schedulesFrom({ [t(schedule_key)]: cfg })[t(schedule_key)];
}
async function scheduleReadRules(c: any, providerCricos: string, overlay?: Record<string, unknown>): Promise<ReadRules> {
  const get = async (key: string) => {
    if (overlay && Object.prototype.hasOwnProperty.call(overlay, key)) return overlay[key];  // CF-247 s2031: request-scoped candidate rule
    const { data, error } = await c.rpc("svc_reader_rule_v1", { p_provider: null, p_provider_cricos: providerCricos, p_field: "fees", p_key: key });
    if (error) throw Error(`reader rule fees.${key}: ${error.message}`);
    return data?.value;
  };
  const [cells, range, exclude, docAud] = [await get("schedule_amount_cell_patterns"), await get("schedule_amount_range"), await get("schedule_exclude_title_patterns"),
    await get("schedule_document_audience_patterns")];  // s2000
  const otherAud = await get("schedule_other_audience_patterns");  // s2007
  const periodPats = await get("period_patterns");  // CF-247 s2021
  // CF-247 s2061: the split-block layout (none configured: not used)
  const [bYear, bFee, bHead, bEnd] = [await get("schedule_block_year_patterns"), await get("schedule_block_fee_patterns"), await get("schedule_block_heading_patterns"),
    await get("schedule_block_end_patterns")];
  const texts = (v: unknown) => Array.isArray(v) ? v.map((x) => String(x)).filter((x) => x.trim()) : [];
  const rx = (v: unknown) => Array.isArray(v) ? v.map((x) => new RegExp(String(x), "i")) : [];
  const r: ReadRules = { cells: rx(cells), range: Array.isArray(range) && range.length === 2 ? [Number(range[0]), Number(range[1])] : [NaN, NaN], exclude: rx(exclude),
    docAudience: rx(docAud), otherAudience: rx(otherAud), periodPatterns: periodPatternMap(periodPats) };
  const stated = texts(await get("schedule_tables_statement_patterns"));  // CF-247 s2363: none set, not used
  if (stated.length) r.tablesStatement = stated;
  // CF-247 s2238 FeeSchedule-GroupRow: a group-row list's configuration (none set: null; read only by a list whose registration says groupRows)
  r.group = groupRulesFrom(await get("schedule_group_row_codes"), await get("schedule_group_columns"), periodPatternMap);
  if (texts(bFee).length) r.splitBlock = { yearPatterns: texts(bYear), audience: r.docAudience || [], feePatterns: texts(bFee), headingPatterns: rx(bHead),
    endPatterns: rx(bEnd), range: r.range };
  if (!r.cells.length) throw Error("no amount cell patterns configured (reader rule fees.schedule_amount_cell_patterns); nothing read");
  if (!Number.isFinite(r.range[0]) || !Number.isFinite(r.range[1])) throw Error("no amount range configured (reader rule fees.schedule_amount_range); nothing read");
  return r;
}
// CF-247 s2173 (COORD-S1 release 163 §4, Engine-EvidenceRefresh): a fee list row whose currency sign is printed as its own cell, separated from the
// amount by white space (a PDF text item "$" beside "23,104", read as "$ | 23,104"), is read as one amount cell ("$ 23,104"), so the configured
// amount cell patterns (fees.schedule_amount_cell_patterns) decide it as they decide "$23,104". A sign is any Unicode currency symbol, with an
// optional prefix of up to three capital letters ("A$", "AU $"); nothing else is joined, and no university, code or amount is written here. A
// title marker the exclude patterns name (a teach-out course) still rejects the row: the title cells are not touched.
const SIGN_CELL = /^[A-Z]{0,3}\s?\p{Sc}$/u;
export function joinCurrencySign(cells: string[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < cells.length; i++) {
    if (SIGN_CELL.test(cells[i]) && i + 1 < cells.length && /^[0-9]/.test(cells[i + 1])) { out.push(`${cells[i]} ${cells[i + 1]}`); i++; continue; }
    out.push(cells[i]);
  }
  return out;
}
function parseRows(rows: string[], rules: ReadRules) {
  const FEE_CELL = { test: (c: string) => rules.cells.some((r) => r.test(c)) };
  const out: { course_cricos: string; title: string; amount: number; raw: string; multi?: boolean }[] = [];
  const rejected: string[] = [];
  const held: { codes: string[]; reason: string }[] = [];  // s2010
  const isTitle = (c: string) => /[A-Za-z]{3,}.*\s/.test(c) && !CODE_CELL.test(c) && !MULTI_CODE_CELL.test(c) && !FEE_CELL.test(c);
  for (const raw of rows) {
    const cells = joinCurrencySign(raw.split(" | ").map((x) => x.trim()).filter(Boolean));  // CF-247 s2173: "$ | 23,104" is one amount cell
    // s2010: a cell holding two or more codes beside other text is held, never read
    const mixed = cells.filter((c) => cellCodes(c).mixed);
    if (mixed.length) { held.push({ codes: mixed.flatMap((c) => c.match(ANY_CODE) ?? []), reason: "MULTI_CODE_CELL_WITH_TEXT" }); rejected.push(raw); continue; }
    const idx = cells.map((c, i) => (cellCodes(c).codes.length ? i : -1)).filter((i) => i >= 0);
    if (idx.length === 0) continue;
    let segStart = 0;
    for (let k = 0; k < idx.length; k++) {
      const end = k + 1 < idx.length ? idx[k + 1] : cells.length;
      const feeAt = cells.findIndex((c, i) => i > idx[k] && i < end && FEE_CELL.test(c));
      if (feeAt < 0) { rejected.push(raw); segStart = end; continue; }
      const amount = Number(cells[feeAt].replace(/\/.*$/, "").replace(/[^0-9.]/g, ""));
      // CF-247 s2361: a named vocational course counts from its own lowest fee (every code of the cell must have one it reaches); every other code from the common lower end
      const ownLowest = !!rules.codeFloors && amount <= rules.range[1] && cellCodes(cells[idx[k]]).codes.every((code) => amount >= (rules.codeFloors![code] ?? rules.range[0]));
      if (!ownLowest) if (!(amount >= rules.range[0] && amount <= rules.range[1])) { rejected.push(raw); segStart = feeAt + 1; continue; }
      const title = cells.slice(segStart, feeAt).find(isTitle) || "";
      if (rules.exclude.some((r) => r.test(cells.slice(segStart, feeAt).join(" ")))) { rejected.push(raw); segStart = feeAt + 1; continue; }
      const cc = cellCodes(cells[idx[k]]);  // s2010: one row per code of a code-only cell, each with this row's amount
      for (const code of cc.codes) out.push({ course_cricos: code, title, amount, raw, ...(cc.multi ? { multi: true } : {}) });
      segStart = feeAt + 1;
    }
  }
  // s2010: a code read from a multi-code cell must be printed on that one row only
  // CF-247 s2013: literal occurrences, not rows: a code repeated in one cell or in another cell of the same row is held too
  const printed = (code: string) => rows.reduce((n, r) => n + (r.match(ANY_CODE) ?? []).filter((x) => x === code).length, 0);
  const conflict = new Set(out.filter((r) => r.multi && printed(r.course_cricos) !== 1).map((r) => r.course_cricos));
  if (conflict.size) held.push({ codes: [...conflict], reason: "MULTI_CODE_PRINTED_ELSEWHERE" });
  return { rows: out.filter((r) => !conflict.has(r.course_cricos)), rejected, held };
}
// CF-247 s2207 FeeSchedule-RepeatedHeading (COORD-S1 release 261 §1): a heading printed again word for word is the same table carried on (a page
// break) only when every line between two prints is a data line that names no other audience or year. Any other text between them (another audience,
// year, period or table, or anything else) refuses the read as before. Answers the later prints (each `width` lines), or null when they cannot join.
// Release 288 section 3 (i): a page-furniture line of the same document (pageFurniture: it recurs on every page) between two prints is skipped, as long
// as it names no other audience or year; without furniture (one page, HTML, a stored text copy) the join is exactly as before.
// Release 293 section 5: a page-number line (furniture.pageNumber) is never taken in a table's header zone, between a print and its first data line.
export function repeatedHeadingJoin(rows: string[], hits: number[], width: number, isData: (line: string) => boolean, bad: (line: string) => boolean,
                                    furniture: Furniture = () => false): number[] | null {
  const pageNumber = furniture.pageNumber ?? (() => false);
  for (let k = 0; k + 1 < hits.length; k++) {
    if (hits[k + 1] < hits[k] + width) return null;  // overlapping prints are no repetition
    if (!rows.slice(hits[k] + width, hits[k + 1]).every((line) => (isData(line) || furniture(line)) && !bad(line))) return null;
    const gap = rows.slice(hits[k] + width, hits[k + 1]), firstData = gap.findIndex(isData);
    if (gap.slice(0, firstData < 0 ? gap.length : firstData).some(pageNumber)) return null;  // release 293 section 5: the header zone
  }
  return hits.slice(1);
}
// CF-247 s2207 release 288 section 3 (i): page furniture. A line that is not a data line (no course code, no amount) and recurs on every page of the
// same document, with its digits read as one shape (page numbers), is furniture: a provider name, a provider code line, "page n of m". Found only by
// recurrence across the document's own pages, never by a word in code. A data row is never furniture, however often it repeats. Fewer than two pages
// with text: nothing is furniture.
// Release 292 section 1: a line that opens another table (`opens`: the SCOPE_NEXT shape, a period heading) is never furniture, however often it recurs.
// Release 293 section 5: a number that changes from page to page makes the line furniture only where it is proved to be the page number: the line is
// printed once on every page and on each page that number equals the page's own number. Such a line is answered by `pageNumber` too, and the join
// never takes it inside a table's header zone (after a print of the heading, before its first data line): a caption numbered like its page
// ("Section 1" on page 1) is not furniture there. Digits that are the same on every print (a provider code) need no proof.
export type Furniture = ((line: string) => boolean) & { pageNumber?: (line: string) => boolean };
export function pageFurniture(pages: { page?: number; rows: string[] }[], isData: (line: string) => boolean,
                              opens: (line: string) => boolean = () => false): Furniture {
  const shape = (line: string) => line.trim().replace(/\s+/g, " ").replace(/\d+/g, "#");
  const nums = (line: string) => line.match(/\d+/g) ?? [];
  const candidate = (line: string) => !!line.trim() && !isData(line) && !opens(line);
  const printed = pages.map((p, i) => ({ no: Number.isInteger(p.page) ? Number(p.page) : i + 1, rows: p.rows })).filter((p) => p.rows.some((r) => r.trim()));
  if (printed.length < 2) return () => false;  // fixed: recurrence needs two pages
  const per = printed.map((p) => new Set(p.rows.filter(candidate).map(shape)));
  const every = new Set([...per[0]].filter((x) => per.every((q) => q.has(x))));
  const proved = new Set<string>(), numbered = new Set<string>();
  for (const sh of every) {
    // the lines of this shape on each page; one per page, so a varying number can be compared page with page
    const each = printed.map((p) => ({ no: p.no, hits: p.rows.filter((r) => candidate(r) && shape(r) === sh) }));
    const all = each.flatMap((e) => e.hits.map((h) => nums(h).join(" ")));
    if (all.every((x) => x === all[0])) { proved.add(sh); continue; }  // no digits, or the same digits on every print: as before
    if (each.some((e) => e.hits.length !== 1)) continue;  // a changing number printed other than once a page: no page-by-page proof
    const ns = each.map((e) => nums(e.hits[0]));
    const fixed = ns[0].map((n, k) => ns.every((m) => m[k] === n));
    if (ns.every((m) => m.length === ns[0].length) && each.every((e, p) => ns[p].every((n, k) => fixed[k] || Number(n) === e.no))) { proved.add(sh); numbered.add(sh); }
  }
  const f: Furniture = (line: string) => candidate(line) && proved.has(shape(line));
  f.pageNumber = (line: string) => f(line) && numbered.has(shape(line));
  return f;
}
// the furniture lines a join skipped (between two prints, not data), so the block walk skips them as it skips the printed-again heading
function joinGaps(rows: string[], hits: number[], width: number, isData: (line: string) => boolean): Set<number> {
  const gaps = new Set<number>();
  for (let k = 0; k + 1 < hits.length; k++) for (let i = hits[k] + width; i < hits[k + 1]; i++) if (!isData(rows[i])) gaps.add(i);
  return gaps;
}
// CF-247 s2012 Engine-FeeScheduleScopedQualification (Platform Admin approval by name, 18 Dec 2026 09:00): typed row provenance. Every row read must sit
// in the contiguous block of the one heading that proved the year: the heading is printed exactly once, each row follows it, and no line in between
// names another audience (fees.schedule_other_audience_patterns) or prints another year. Anything else fails closed.
export function tableBlockProvenance(rows: string[], yearContext: string | null, rowRaws: string[], feeYear: number, otherAudience: RegExp[] = [],
                                     furniture: Furniture = () => false): { ok: boolean; table: string | null; reason?: string } {
  if (!yearContext) return { ok: false, table: null, reason: "YEAR_CONTEXT_MISSING" };
  const lines = yearContext.split("\n");
  const year = String(feeYear), years = /(?<![0-9A-Za-z])20[0-9]{2}(?![0-9A-Za-z])/g;  // release 271 §4
  const dataRow = (line: string) => /\b\d{6}[0-9A-Z]\b|\$\s?\d/.test(line);
  const badLine = (line: string) => otherAudience.some((p) => p.test(line)) || (line.match(years) ?? []).some((shown) => shown !== year);
  // the table heading is the last one to three lines of the proof (an audience line may come first)
  let at = -1, width = 0, repeats: number[] = [];
  for (let w = Math.min(3, lines.length); w >= 1 && at < 0; w--) {
    const want = lines.slice(lines.length - w).join("\n").trim();
    const hits: number[] = [];
    for (let i = 0; i + w <= rows.length; i++) if (rows.slice(i, i + w).join("\n").trim() === want) hits.push(i);
    if (hits.length > 1) {  // CF-247 s2207: printed again with only clean data rows between is the same table; anything else as before
      const furn: Furniture = (t: string) => furniture(t) && !opensTable(null)(t);  // release 292 section 1: a table opener is never furniture
      furn.pageNumber = (t: string) => furn(t) && !!furniture.pageNumber?.(t);
      const joined = repeatedHeadingJoin(rows, hits, w, dataRow, badLine, furn);  // release 288 section 3 (i); 293 section 5
      if (!joined) return { ok: false, table: want, reason: "TABLE_HEADING_NOT_UNIQUE" };
      at = hits[0]; width = w; repeats = joined;
    }
    if (hits.length === 1) { at = hits[0]; width = w; }
  }
  const reprint = (i: number) => repeats.some((h) => i >= h && i < h + width);
  if (at < 0) return { ok: false, table: null, reason: "TABLE_HEADING_NOT_FOUND" };
  const table = rows.slice(at, at + width).join("\n").trim();
  for (const raw of rowRaws) {
    const idx: number[] = [];
    rows.forEach((r, i) => { if (r === raw) idx.push(i) });
    if (idx.length !== 1) return { ok: false, table, reason: "ROW_LINE_NOT_UNIQUE" };
    if (idx[0] < at + width) return { ok: false, table, reason: "ROW_BEFORE_HEADING" };
    // CF-247 s2020 (PC-ACCEPT-1116): the boundary is checked on the structural lines between the heading and the row; other data rows (a code or an
    // amount, held or not by the selection) are never read as headings
    const between = rows.slice(at + width, idx[0]).filter((line, k) => !reprint(at + width + k) && !dataRow(line)).join("\n");
    if (otherAudience.some((p) => p.test(between))) return { ok: false, table, reason: "OTHER_AUDIENCE_IN_BLOCK" };
    if ((between.match(years) ?? []).some((shown) => shown !== year)) return { ok: false, table, reason: "OTHER_YEAR_IN_BLOCK" };
  }
  return { ok: true, table };
}

// CF-247 s2013 Engine-FeeScheduleMultiCodeCell / Engine-FeeScheduleScopedQualification (PC-V743-AU53-18, fee-table-scope.mjs): a listed-code schedule
// reads only the table block of the heading that proved its year. The block starts at that heading (printed exactly once) and ends before the first
// later non-data line that opens another table (a numbered table caption, or a fee heading stating a period) or names another audience or year. A
// header line naming another audience, year or period holds the read. Inside the block each listed code must be printed exactly once; others are held.
const SCOPE_DATA = /\b\d{6}[0-9A-Z]\b|\$\s?\d/;
const SCOPE_NEXT = /\btable\s+\d+\b|\b(?:tuition|fees?)\b.*\bper\s+(?:year|annum|eftsl|semester|trimester|term|session)\b/i;
const SCOPE_UNIT = /\bper\s+(?:semester|trimester|term|session|year|annum|eftsl)\b|\bannual(?:ly)?\b/gi;
// Release 292 section 1: a line that opens another table (the SCOPE_NEXT shape, or a period heading: a printed unit or the registration's period
// wording) is never page furniture, however often it recurs; recurrence never overrides a table, audience, year or period boundary.
export function opensTable(period: RegExp | null): (line: string) => boolean {
  return (line: string) => SCOPE_NEXT.test(line) || !!line.match(SCOPE_UNIT) || (!!period && period.test(line));  // match() resets the global expression
}
export function scheduleTableScope(rows: string[], yearContext: string | null, sc: { codes?: string[]; fee_year: number; fee_period?: string },
                                   otherAudience: RegExp[] = [], period: RegExp | null = null, furniture: Furniture = () => false): { hold: string | null; rows: string[]; excluded: string[]; contradicted?: string[]; header?: string[]; table?: string } {
  const fail = (hold: string) => ({ hold, rows: [] as string[], excluded: [] as string[] });
  if (!yearContext || !sc.codes?.length) return fail("scope");
  const lines = yearContext.split("\n"), year = String(sc.fee_year);
  const otherYear = (t: string) => (t.match(/(?<![0-9A-Za-z])20[0-9]{2}(?![0-9A-Za-z])/g) ?? []).some((y) => y !== year);  // release 271 §4
  const bad = (t: string) => otherAudience.some((p) => p.test(t)) || otherYear(t);
  let at = -1, width = 0, repeats: number[] = [], gaps = new Set<number>();
  const opens = opensTable(period), furn: Furniture = (t: string) => furniture(t) && !opens(t) && !bad(t);  // release 292 section 1
  furn.pageNumber = (t: string) => furn(t) && !!furniture.pageNumber?.(t);
  for (let w = Math.min(3, lines.length); w >= 1 && at < 0; w--) {
    const want = lines.slice(lines.length - w).join("\n").trim();
    const hits: number[] = [];
    for (let i = 0; i + w <= rows.length; i++) if (rows.slice(i, i + w).join("\n").trim() === want) hits.push(i);
    if (hits.length > 1) {  // CF-247 s2207: the same table carried on under its heading printed again; anything else between is refused as before
      const joined = repeatedHeadingJoin(rows, hits, w, (t) => SCOPE_DATA.test(t), bad, furn);  // release 292 section 1: furn never opens a table
      if (!joined) return fail("heading_not_unique");
      at = hits[0]; width = w; repeats = joined; gaps = joinGaps(rows, hits, w, (t) => SCOPE_DATA.test(t) || !furn(t));  // release 288 section 3 (i); 292 section 1
    }
    if (hits.length === 1) { at = hits[0]; width = w; }
  }
  if (at < 0) return fail("heading_not_found");
  const first = rows.findIndex((r, i) => i >= at + width && SCOPE_DATA.test(r));
  if (first < 0) return fail("no_rows");
  const header = rows.slice(at, first);
  if (header.some(bad)) return fail("conflicting_heading");
  const unit = (u: string) => u.toLowerCase().replace(/^per\s+/, "").replace(/^(annum|eftsl|annually|annual)$/, "year");
  if ((header.join("\n").match(SCOPE_UNIT) ?? []).some((u) => unit(u) !== (sc.fee_period || "year"))) return fail("period");
  let end = first;
  // CF-247 s2021: another heading of the same form (fee year, tuition or fee, and the registration's period wording) opens the next table
  const sameForm = (t: string) => !!period && period.test(t) && /\b(?:tuition|fees?)\b/i.test(t.split("_").join(" ")) && (t.match(/(?<![0-9A-Za-z])20[0-9]{2}(?![0-9A-Za-z])/g) ?? []).includes(year);  // release 271 §4
  while (end < rows.length) {
    if (repeats.includes(end)) { end += width; continue; }  // CF-247 s2207: the heading printed again inside the joined table
    if (gaps.has(end)) { end++; continue; }  // release 288 section 3 (i): page furniture the join skipped
    if (SCOPE_DATA.test(rows[end]) || !(SCOPE_NEXT.test(rows[end]) || bad(rows[end]) || sameForm(rows[end]))) { end++; continue; }
    break;
  }
  const block = rows.slice(at, end);  // each listed code is still counted across the joined blocks: printed more than once, it is held
  const counts = new Map<string, number>();
  for (const line of block) for (const c of line.match(ANY_CODE) ?? []) counts.set(c, (counts.get(c) ?? 0) + 1);
  // CF-247 s2017 (PC-ACCEPT-1016): a data row that itself names another audience or another year contradicts the table; its codes are held
  const contradicted = sc.codes.filter((c) => block.slice(first - at).some((line) => SCOPE_DATA.test(line) && (line.match(ANY_CODE) ?? []).includes(c) && bad(line)));
  return { hold: null, rows: block, excluded: sc.codes.filter((c) => counts.get(c) !== 1 || contradicted.includes(c)), contradicted,
           header: rows.slice(at, first), table: rows.slice(at, at + width).join("\n") };
}

// s1602 (Platform Admin 4 Dec 10:51, item 3): rules applied to every parsed schedule before preview or apply.
//   - PR-A A5 (9 Dec 2026): a fee per session, semester or trimester is kept as printed, with the registration's own fee_period (no conversion);
//   - a row printing a range of fees ("$40,000 - $48,000") is skipped (VU 064447F): it is not one fee;
//   - a code listed more than once with different fees is skipped entirely: research areas under one code (Wollongong 092064M) or a code
//     printed twice with two fees (the WSU 041109C pattern) are held for a person, never guessed.
export function scheduleRules(p: { rows: { course_cricos: string; title: string; amount: number; raw: string }[]; rejected: string[]; held?: { codes: string[]; reason: string }[] },
                              sc: { fee_period?: string; periods_per_year?: number }) {
  const RANGE = /\$?\s?\d{1,3}(,\d{3})+(\.\d+)?\s*(-|–|—|to)\s*\$?\s?\d{1,3}(,\d{3})+/i;
  const period = sc.fee_period || "year";  // PR-A A5: the printed period; the amount is never converted
  const ranges: string[] = [];
  let rows = p.rows.filter((r) => { if (RANGE.test(r.raw)) { ranges.push(r.course_cricos); return false } return true });
  const amounts = new Map<string, Set<number>>();
  for (const r of rows) amounts.set(r.course_cricos, (amounts.get(r.course_cricos) || new Set()).add(r.amount));
  const differing = [...amounts].filter(([, a]) => a.size > 1).map(([k]) => k);
  rows = rows.filter((r) => !differing.includes(r.course_cricos));
  const seen = new Set<string>();
  rows = rows.filter((r) => { if (seen.has(r.course_cricos)) return false; seen.add(r.course_cricos); return true });  // one row per code
  return { rows, rejected: p.rejected, skipped: { ranges: [...new Set(ranges)], differing_fees: differing, held_identity: p.held ?? [] }, period };  // s2010: held_identity
}
const j = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "content-type": "application/json" } });
const t = (v: unknown) => String(v ?? "").trim();
const CRICOS = /\b\d{6}[0-9A-Z]\b/g;
const MONEY = /\$\s?\d{1,3}(,\d{3})+(\.\d{2})?/g;

// s1510: robots.txt for user-agent * (and this reader's own name): the longest matching Allow or Disallow rule decides
function robotsDisallows(txt: string, path: string) {
  let on = false, best = -1, deny = false;
  for (const raw of String(txt || "").split(/\r?\n/)) {
    const line = raw.replace(/#.*$/, "").trim(); const m = line.match(/^([a-z-]+)\s*:\s*(.*)$/i); if (!m) continue;
    const k = m[1].toLowerCase(), v = m[2].trim();
    if (k === "user-agent") { on = v === "*" || /coursefinder/i.test(v); continue }
    if (!on || (k !== "allow" && k !== "disallow") || !v) continue;
    const rx = new RegExp("^" + v.replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\\\$$/, "$"));
    if (rx.test(path) && v.length > best) { best = v.length; deny = k === "disallow" }
  }
  return deny;
}
// PR-B B1: an address is read only on the provider's own site (its website, approved aliases and extra domains; svc_provider_url_own_v1); no host is written here
async function ownSite(c: any, providerCricos: string, u: URL) {
  if (u.protocol !== "https:") return false;
  const { data, error } = await c.rpc("svc_provider_url_own_v1", { p_provider_cricos: providerCricos, p_url: u.toString() });
  if (error) throw Error("own-site check: " + error.message);
  return data === true;
}

async function pdfItems(bytes: Uint8Array, maxPages: number) {
  const pdf = await getDocumentProxy(bytes);
  const items: { p: number; x: number; y: number; w: number; s: string }[] = [];
  for (let p = 1; p <= Math.min(pdf.numPages, maxPages); p++) {
    const tc = await (await pdf.getPage(p)).getTextContent();
    for (const it of tc.items as any[]) {
      const s = String(it.str ?? "");
      if (!s.trim()) continue;
      items.push({ p, x: Math.round(it.transform[4] * 10) / 10, y: Math.round(it.transform[5] * 10) / 10, w: Math.round((it.width || 0) * 10) / 10, s });
    }
  }
  return { numPages: pdf.numPages, items };
}

async function pdfRows(bytes: Uint8Array, maxPages: number) {
  const pdf = await getDocumentProxy(bytes);
  const pages: { page: number; rows: string[] }[] = [];
  const places: { page: number; cells: Cell[] }[] = [];  // CF-247 s2363: where each word is printed, beside the rows (never in an answer)
  for (let p = 1; p <= Math.min(pdf.numPages, maxPages); p++) {
    const page = await pdf.getPage(p);
    const tc = await page.getTextContent();
    const lines = new Map<number, { x: number; s: string }[]>(), cells: Cell[] = [];
    for (const it of tc.items as any[]) {
      const s = t(it.str);
      if (!s) continue;
      const y = Math.round(it.transform[5] / 2) * 2; // rows within 2 units share a line
      if (!lines.has(y)) lines.set(y, []);
      lines.get(y)!.push({ x: it.transform[4], s });
      cells.push({ x: it.transform[4], y: it.transform[5], w: Number(it.width) || 0, h: Number(it.height) || Math.abs(it.transform[3]) || 0, s });
    }
    const rows = [...lines.entries()].sort((a, b) => b[0] - a[0]).map(([, xs]) => xs.sort((a, b) => a.x - b.x).map((x) => x.s).join(" | "));
    pages.push({ page: p, rows }); places.push({ page: p, cells });
  }
  return { numPages: pdf.numPages, pages, places };
}

Deno.serve(async (req) => { console.log(JSON.stringify({ run_id: req.headers.get("x-run-id"), fn: "fee-schedule-etl" }));  // s1579 (DR-1): x-run-id first, so a runtime kill (546) joins to its run
  if (req.method !== "POST") return j({ error: "POST required", workerVersion: VERSION }, 405);
  const c = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  try {
    const nonce = t(req.headers.get("x-cf-run-nonce"));
    const { data: ok } = nonce ? await c.rpc("svc_pilot_consume_nonce", { p_function: "fee-schedule-etl", p_nonce: nonce }) : { data: false };
    if (!ok) return j({ error: "valid one-time Pilot nonce required", workerVersion: VERSION }, 401);
    const body = await req.json().catch(() => ({}));
    const mode = t(body.mode || "inspect");
    // CF-247 s2031: candidate rules, a candidate registration or a parent digest belong to preview_overlay only; any other mode carrying them is refused
    if (mode !== "preview_overlay" && (body.rules !== undefined || body.registration !== undefined || body.expected_parent_digest !== undefined)) {
      return j({ ok: false, mode, reason: "OVERLAY_MIXED_MODE", workerVersion: VERSION }, 422);
    }
    // s1570; s1602: a dry run also sees held registrations (flagged held), so a registration can be qualified before it is made active; apply never does.
    // PR-A A9: every mode reads svc_fee_schedule_registrations_v2 (active only unless a dry run), the register the source registration compares with
    const { data: reg, error: re } = await c.rpc("svc_fee_schedule_registrations_v2", { p_include_held: mode === "dry_run" });
    if (re) throw Error("schedule register: " + re.message);
    const SCHEDULES = schedulesFrom(reg);
    // s1510: store a registered schedule as evidence only: one plain read (robots.txt respected, $0, no Firecrawl), no fee read or written
    if (mode === "capture") {
      const sc = SCHEDULES[t(body.schedule)];
      if (!sc) throw Error("unknown schedule; registered: " + Object.keys(SCHEDULES).join(", "));
      const su = new URL(sc.url);
      if (!(await ownSite(c, sc.provider_cricos, su))) throw Error("address must be https on the provider's own site");
      const rb = await fetch(su.origin + "/robots.txt", { headers: { "user-agent": "CourseFinder-Pilot/fee-schedule-0.2" }, signal: AbortSignal.timeout(8000) }).then((r) => r.ok ? r.text() : "").catch(() => "");  // fixed: robots.txt read time-out
      if (robotsDisallows(rb, su.pathname + su.search)) throw Error("robots.txt disallows the schedule; nothing captured");
      const rr = await fetch(su, { redirect: "follow", headers: { "user-agent": "CourseFinder-Pilot/fee-schedule-0.2" } });
      if (!rr.ok) throw Error(`HTTP ${rr.status}; nothing captured (no other route is tried)`);
      const b = new Uint8Array(await rr.arrayBuffer());
      const isPdf = b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;  // fixed: "%PDF", the file's own signature
      if (sc.format !== "html" && !isPdf) throw Error("the address did not answer with a PDF; nothing captured");
      const sha = [...new Uint8Array(await crypto.subtle.digest("SHA-256", b))].map((x) => x.toString(16).padStart(2, "0")).join("");
      const pages = isPdf ? (await pdfRows(b, 1)).numPages : 1;
      const path = `layer2/AU/fee-schedules/${sc.provider_cricos}/${sc.fee_year}/${sha}.${isPdf ? "pdf" : "html"}`;
      const up = await c.storage.from("evidence").upload(path, b, { contentType: isPdf ? "application/pdf" : "text/html", upsert: true });
      if (up.error) throw Error("evidence upload failed: " + up.error.message);
      const { data: cap, error: ce } = await c.rpc("svc_fee_schedule_capture_v1", { p_provider_cricos: sc.provider_cricos, p_fee_year: sc.fee_year, p_storage_path: path,
        p_url: rr.url || sc.url, p_sha256: sha, p_schedule: t(body.schedule), p_pages: pages, p_mime: isPdf ? "application/pdf" : "text/html" });
      if (ce) throw Error(ce.message);
      return j({ ok: true, mode, schedule: t(body.schedule), label: sc.label, url: rr.url || sc.url, sha256: sha, bytes: b.length, pages, storage_path: path, capture: cap, workerVersion: VERSION });
    }
    if (mode === "dry_run" || mode === "apply" || mode === "register_source" || mode === "preview_overlay" || mode === "qualify_copy") {
      // CF-247 s2031: a preview overlay is checked first and never reaches a write (no registration, apply, upload or enqueue)
      const overlayMode = mode === "preview_overlay";
      let overlayDigest = "", parentDigest = "";
      if (overlayMode) {
        const problem = overlayProblem(body, SCHEDULES);
        parentDigest = SCHEDULES[t(body.schedule)] ? await sha256Hex(canonicalJson(reg[t(body.schedule)])) : "";
        if (!problem && t(body.expected_parent_digest) !== parentDigest) {
          return j({ ok: false, mode, reason: "OVERLAY_PARENT_CHANGED", parent_digest: parentDigest, workerVersion: VERSION }, 409);
        }
        if (problem) return j({ ok: false, mode, reason: problem, parent_digest: parentDigest || undefined, workerVersion: VERSION }, 422);
        overlayDigest = await sha256Hex(canonicalJson({ parent: parentDigest, rules: body.rules ?? {}, registration: body.registration ?? null, sha256: t(body.expected_sha256) }));
      }
      const sc = overlayMode && body.registration ? overlaySchedule(body.registration) : SCHEDULES[t(body.schedule)];
      if (!sc) throw Error("unknown schedule; registered: " + Object.keys(SCHEDULES).join(", "));
      if (sc.captureOnly) throw Error("capture only: no extraction is registered for this schedule; use mode capture");
      if (mode === "apply" && sc.held) throw Error("held registration: dry run only until it is qualified and made active");
      const registerSource = mode === "register_source";
      const retainedOnly = body.retained_only === true;
      const expectedSha = t(body.expected_sha256);
      // CF-247 s2346 FeeList-ChangedCopyQualify (release 582 §3): mode qualify_copy reads one changed stored copy of a switched list as a trial and says what the switch would take. With
      // take true, the switch names that copy when every check of the database passes. It never registers, applies or stores
      const qualifyCopy = mode === "qualify_copy";
      if (qualifyCopy && (!retainedOnly || body.codes !== undefined)) throw Error("A trial of a changed copy reads one stored copy, whole");
      if (registerSource && (!t(body.storage_path) || body.codes !== undefined)) {
        throw Error("Registration requires a retained schedule and its complete configured scope");
      }
      if (retainedOnly && (!t(body.storage_path) || !/^[a-f0-9]{64}$/.test(expectedSha))) {
        throw Error("Retained-only schedule work requires the exact captured path and SHA-256");
      }
      // CF-247 s2335 FeeRun-StoredCopyOnly (release 558 §3): a list the read pointer has switched to the reader container is read only from a stored copy.
      // A read of the address itself is refused by name before anything is fetched; the address is stored by mode capture, and that copy is read with retained_only.
      if (!retainedOnly && !registerSource && !overlayMode && (mode === "dry_run" || mode === "apply") && reg[t(body.schedule)]
        && await corePointerHeld((fn, args) => Promise.resolve(c.rpc(fn, args)), t(body.schedule))) {
        return j({ ok: false, mode, reason: "FEE_SCHEDULE_STORED_COPY_REQUIRED", detail: "core_pointer", schedule: t(body.schedule), workerVersion: VERSION }, 409);
      }
      const su = new URL(sc.url);
      // v0.9.13 (s1801, Platform Admin 8 Dec 2026 06:36; COORD-20261208-423 (4)): the route order is a reader rule (fees.schedule_routes, the provider's own
      // or the global one), so adding or reordering a university's routes is a row, not code. Routes: direct, stored_capture, firecrawl; each keeps its own
      // conditions below (a stored copy only when the request names one; Firecrawl only for an HTML schedule whose site refused the direct read).
      const { data: rule, error: ruleErr } = await c.rpc("svc_reader_rule_v1", { p_provider: /^[0-9a-f-]{36}$/i.test(t(body.provider_id)) ? t(body.provider_id) : null,
        p_provider_cricos: sc.provider_cricos, p_field: "fees", p_key: "schedule_routes" });
      if (ruleErr) throw Error("reader rule fees.schedule_routes: " + ruleErr.message);
      const routes: string[] = registerSource || retainedOnly ? ["stored_capture"] : (Array.isArray(rule?.value) ? rule.value.map((x: unknown) => t(x)) : []);
      if (!routes.length) throw Error("no schedule routes configured (reader rule fees.schedule_routes); nothing read");
      const refusedStatus = (s?: number) => !!s && [401, 403, 406, 429].includes(s);  // fixed: HTTP refusals after which another route may be tried
      let rr: Response | null = null;
      // v0.9.1 (s1334, SS-Programme-Control 28 Nov 2026 07:44 and 09:03: direct read first, then the authorised Firecrawl route): an HTML schedule whose
      // site refuses the direct read (401, 403, 406, 429) is read once through the existing Firecrawl client, only when svc_fc_spend allows it (an open
      // on-demand request for the provider, the monthly plan limit, never a directory site); a challenge page is never accepted (no bypass)
      let b: ReturnType<TextEncoder["encode"]> = new Uint8Array(0), via = "direct", got = false, fcErr = "";
      let capture: { evidence_id: string; storage_path: string; content_hash: string; captured_at: string; kind: "pdf" | "html" | "md" } | null = null;
      for (const route of routes) {
        if (route === "direct") {
          rr = await fetch(su, { redirect: "follow", headers: { "user-agent": "CourseFinder-Pilot/fee-schedule-0.2" } });
          if (rr.ok) { b = new Uint8Array(await rr.arrayBuffer()); via = "direct"; got = true; break; }
          if (!refusedStatus(rr.status)) throw Error(`HTTP ${rr.status}`);
        } else if (route === "stored_capture") {
          if (!(registerSource || retainedOnly || t(body.storage_path))) continue;
          // s1608: the stored capture first ($0); a capture of another address, or one whose bytes changed, is refused
          const { data: cap, error: ce } = await c.rpc("svc_fee_schedule_stored_capture_v1", { p_storage_path: t(body.storage_path), p_url: sc.url });
          if (ce || !cap?.storage_path) throw Error(`stored capture refused: ${ce?.message || "not found"}`);
          const dl = await c.storage.from("evidence").download(String(cap.storage_path));
          if (dl.error || !dl.data) throw Error("stored capture could not be read: " + (dl.error?.message || "empty"));
          const stored = new Uint8Array(await dl.data.arrayBuffer());
          const gz = /\.gz$/i.test(String(cap.storage_path));
          b = gz ? new Uint8Array(await new Response(new Blob([stored]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer()) : stored;
          const hex = async (x: typeof b) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", x))].map((y) => y.toString(16).padStart(2, "0")).join("");
          const want = String(cap.content_hash || "");
          if (retainedOnly && want !== expectedSha) throw Error("Retained schedule changed after the exact evidence was selected");
          if (want !== await hex(stored) && want !== await hex(b)) throw Error("stored capture differs from its recorded sha-256; nothing read");
          const isPdfBytes = b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;  // fixed: "%PDF", the file's own signature
          const kind = isPdfBytes ? "pdf" : /\.md(\.gz)?$/i.test(String(cap.storage_path)) ? "md" : "html";
          if (kind === "html" && sc.format !== "html") throw Error("stored capture is HTML but the schedule is registered as a PDF; nothing read");
          capture = { evidence_id: String(cap.evidence_id), storage_path: String(cap.storage_path), content_hash: want, captured_at: String(cap.captured_at), kind };
          via = "stored_capture"; got = true;
          break;
        } else if (route === "firecrawl") {
          // v0.9.14 (s1819, COORD-20261208-440; Platform Admin 8 Dec 2026 10:52): Firecrawl runs wherever the order puts it (first by default). After a direct
          // read it is reached only when that read was refused. An HTML schedule is read as rawHtml, a PDF schedule as rawBase64 with parsers []; a failure,
          // or a challenge (never accepted), goes on to the next route
          const st = rr ? `HTTP ${rr.status}; ` : "";
          const pid = t(body.provider_id);
          if (!/^[0-9a-f-]{36}$/i.test(pid)) { fcErr = `${st}FIRECRAWL_NEEDS_PROVIDER ${sc.provider_cricos}`; continue; }
          const { data: fc } = await c.rpc("svc_coverage_firecrawl", {});
          if (!fc?.secret) { fcErr = `${st}no Firecrawl key`; continue; }
          const { data: allowed } = await c.rpc("svc_fc_spend", { p_units: 1, p_purpose: "fee_schedule_read", p_provider_id: pid, p_url: sc.url });
          if (allowed !== true) { fcErr = `${st}Firecrawl refused by the spend gate`; continue; }
          const fcx = fcClient({ headers: { authorization: `Bearer ${fc.secret}`, "content-type": "application/json" }, log: async (p) => { await c.rpc("svc_fc_call_log", { p }) } });
          if (sc.format === "html") {
            const r2: any = await fcx.scrape({ proxy: "basic", url: sc.url, formats: ["rawHtml"], onlyMainContent: false, waitFor: 1500, timeout: 30000 },
              { use_case: "fee_schedule_read", provider_id: pid }, { timeoutMs: 45000 });  // fixed: API time-out of one Firecrawl read
            const html = String(r2?.html || "");
            if (!html || /Pardon Our Interruption|Just a moment\.\.\.|cf-challenge|captcha/i.test(html)) { fcErr = `${st}Firecrawl returned no readable page (${r2?.http ?? "no answer"})`; continue; }
            b = new TextEncoder().encode(html); via = "firecrawl"; got = true;
            break;
          }
          const r3: any = await fcx.scrape({ url: sc.url, formats: ["rawBase64"], parsers: [], onlyMainContent: false, timeout: 30000 },
            { use_case: "fee_schedule_read", provider_id: pid }, { timeoutMs: 45000 });  // fixed: API time-out of one Firecrawl read
          let pdf: Uint8Array = new Uint8Array(0);
          try { const bin = atob(String(r3?.raw_base64 || "")); pdf = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) pdf[i] = bin.charCodeAt(i); } catch { pdf = new Uint8Array(0); }
          if (!(r3?.accepted && pdf.length > 4 && pdf[0] === 0x25 && pdf[1] === 0x50 && pdf[2] === 0x44 && pdf[3] === 0x46)) {  // fixed: "%PDF", the file's own signature
            fcErr = `${st}Firecrawl returned no PDF (${r3?.code ?? r3?.http ?? "no answer"})`; continue;
          }
          b = pdf; via = "firecrawl"; got = true;
          break;
        }
      }
      if (!got) throw Error([rr ? `HTTP ${rr.status}` : "", fcErr].filter(Boolean).join("; ") || "no schedule route read anything");  // s1819
      const hb = await crypto.subtle.digest("SHA-256", b);
      const sha = [...new Uint8Array(hb)].map((x) => x.toString(16).padStart(2, "0")).join("");
      // D66 binds an automatic apply to the exact bytes accepted by its completed preview.
      if (!retainedOnly && mode === "apply" && body.expected_sha256 !== undefined && body.expected_sha256 !== sha) {
        throw Error("The schedule changed after preview; a fresh preview is required");
      }
      // CF-247 s2344 FeeList-ChangedCopyHeld (release 582 §3): a list the read pointer has switched to the reader container is switched for one stored copy. Other bytes of that list are
      // held by name here, before any row is read, in every mode: today's parser never reads a changed copy of a switched list, and nothing is registered or written.
      let trial: Trial | null = null;  // CF-247 s2346
      if (reg[t(body.schedule)]) {
        const moved = await changedCopyHeld((fn, args) => Promise.resolve(c.rpc(fn, args)), t(body.schedule), capture?.content_hash ?? sha);
        if (qualifyCopy && !moved) return j({ ok: false, mode, reason: "FEE_SCHEDULE_COPY_NOT_CHANGED", schedule: t(body.schedule), sha256: capture?.content_hash ?? sha, workerVersion: VERSION }, 409);
        // CF-247 s2346: a changed copy is read by the container as a trial, asked for by name (qualify_copy) or, with the update cycle on, by the dry run that meets it
        let whyHeld: string | null = null;
        if (moved && capture && retainedOnly && !overlayMode && (qualifyCopy || (mode === "dry_run" && body.codes === undefined))) {
          const { data: tr, error: trErr } = await c.rpc("svc_fee_list_copy_trial_v1", { p_schedule: t(body.schedule), p_evidence: capture.evidence_id, p_sha256: capture.content_hash });
          if (trErr) throw Error("fee list copy trial: " + trErr.message);
          if (tr?.ok === true && (qualifyCopy || tr.cycle_on === true)) trial = { build: String(tr.build), image_code: tr.image_code ? String(tr.image_code) : null, registration: String(tr.registration), rule_set_version: String(tr.rule_set_version) };
          else whyHeld = tr?.ok === true ? "UPDATE_CYCLE_OFF" : String(tr?.reason ?? "TRIAL_NOT_ALLOWED");
        }
        if (moved && !trial) return j({ ok: false, mode, reason: COPY_CHANGED, held: true, schedule: t(body.schedule), sha256: capture?.content_hash ?? sha, evidence_id: capture?.evidence_id ?? null,
          switched_copy: moved.switched_copy, ...(whyHeld ? { trial: { reason: whyHeld } } : {}), workerVersion: VERSION }, 409);
      }
      const isMd = capture?.kind === "md";
      const isHtml = !isMd && sc.format === "html" && capture?.kind !== "pdf";
      const d: any = isMd ? (() => { const rows = markdownRows(new TextDecoder().decode(b)); return { numPages: rows.length ? 1 : 0, pages: [{ page: 1, rows }] } })()
        : isHtml ? (() => { const h = htmlRowsWithHeads(new TextDecoder().decode(b), sc.header!, !!sc.bareAmounts); return { numPages: h.tablesRead, tablesFound: h.tables, pages: [{ page: 1, rows: h.rows }], heads: h.heads } /* CF-247 s2238 */ })() : await pdfRows(b, 400);
      if (isMd && d.numPages === 0) throw Error("the stored capture holds no table rows; nothing read");
      if (isHtml && d.numPages === 0) throw Error("no table with the schedule's header was found; nothing read");
      const pageRows: string[] = d.pages.flatMap((p: { rows: string[] }) => p.rows);
      // CF-247 s2042: the rules digest is taken before the rules are read (a change during the read is caught by the apply's comparison)
      const { data: rulesDigest, error: rdErr } = overlayMode ? { data: null, error: null } : await c.rpc("svc_fee_schedule_rules_digest_v1", { p_provider_cricos: sc.provider_cricos });
      if (rdErr) throw Error("fee rules digest: " + rdErr.message);
      const readRules = await scheduleReadRules(c, sc.provider_cricos, overlayMode ? (body.rules ?? {}) : undefined);
      if (sc.codeFloors) readRules.codeFloors = sc.codeFloors;  // CF-247 s2361
      // CF-247 s2335: a list whose layout setting is read only on a stored-copy read (fees.schedule_block_*) is never read from the address: refused by name, not 0 rows
      if (!retainedOnly && !overlayMode && splitBlockConfigured(readRules.splitBlock)) {
        return j({ ok: false, mode, reason: "FEE_SCHEDULE_STORED_COPY_REQUIRED", detail: "split_block_configured", schedule: t(body.schedule), sha256: sha, workerVersion: VERSION }, 409);
      }
      // CF-247 s2197 Untether-Cutover step 2 (fee), s2317: a stored-copy dry run, registration or apply of a registered list asks the read pointer which reader reads it.
      // old: today's parser below, unchanged. core: the container operation's checked rows replace the parse; register, verify and apply are unchanged.
      const dispatchRpc = (fn: string, args: Record<string, unknown>) => Promise.resolve(c.rpc(fn, args));
      const dispatchEnv = (k: string) => Deno.env.get(k);
      let dispatch: Dispatch = { route: "old", why: "NOT_A_STORED_COPY_READ" };
      if (retainedOnly && capture && !overlayMode && (mode === "dry_run" || mode === "apply" || registerSource) && reg[t(body.schedule)]) {
        // the rule keys resolve by the list's provider code (no provider id), as run 8 read them
        dispatch = await feeDispatch({ rpc: dispatchRpc, schedule: t(body.schedule), reg: reg[t(body.schedule)], providerCricos: sc.provider_cricos,
          providerId: null, capture, bytes: b, env: dispatchEnv, by: VERSION.slice(0, 26) });
      }
      if (trial && capture) {  // CF-247 s2346: the route above refuses a changed copy; the trial reads it in the container under the switch's own registration, rules and build; nothing else may read it
        dispatch = await feeDispatch({ rpc: dispatchRpc, schedule: t(body.schedule), reg: reg[t(body.schedule)], providerCricos: sc.provider_cricos,
          providerId: null, capture, bytes: b, env: dispatchEnv, by: VERSION.slice(0, 26), trial });
        if (dispatch.route !== "core" || "refused" in dispatch) return j({ ok: false, mode, reason: COPY_CHANGED, held: true, schedule: t(body.schedule), sha256: capture.content_hash, evidence_id: capture.evidence_id,
          trial: { reason: "refused" in dispatch ? dispatch.refused : "TRIAL_NOT_READ" }, workerVersion: VERSION }, 409);
      }
      if (dispatch.route === "core" && "refused" in dispatch) {
        return j({ ok: false, mode, reason: "FEE_OPERATION_REFUSED", operation: { route: "core", refusal: dispatch.refused, build: dispatch.build ?? null },
          schedule: t(body.schedule), sha256: capture?.content_hash, workerVersion: VERSION }, 422);
      }
      const core = dispatch.route === "core" && "mapped" in dispatch ? dispatch : null;
      // CF-247 s2285 (release 466 §2): a registration that states a reading of the container operation (s2225, s2234, s2285) is never read by today's parser
      if (!core && operationOnly(reg[t(body.schedule)])) {
        return j({ ok: false, mode, reason: "FEE_SCHEDULE_OPERATION_ONLY", why: (dispatch as { why?: string }).why ?? null, schedule: t(body.schedule), sha256: capture?.content_hash, workerVersion: VERSION }, 422);
      }
      const readRoute = core ? { route: "core", build: core.build, request_id: core.request_id } : { route: "old", why: (dispatch as { why?: string }).why ?? null };
      // CF-247 s2197 release 332 §2: the read every verified row names, kept on each apply receipt (detail.read): route, operation, build, rule digest and stored copy
      const receiptRead = (rulesDigestOld: string | null) => capture ? (core
        ? { route: "core", operation: FEE_OP, op_version: FEE_OP_VERSION, build: core.build, rule_digest: core.rule_digest, request_id: core.request_id, evidence_id: capture.evidence_id, sha256: capture.content_hash }
        : { route: "old", operation: "fee-schedule-etl", build: VERSION, rule_digest: rulesDigestOld, why: (readRoute as { why?: string | null }).why ?? null, evidence_id: capture.evidence_id, sha256: capture.content_hash }) : null;
      // CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1): a whole-course total list is read only by its group rows, only from its stored web
      // copy, and only by this parser (a core read of such a list is not built: refused by name, nothing written). Its configuration must be set and valid.
      const groupMode = sc.groupRows === true;
      if (groupMode) {
        const why = core ? "core_route_not_built" : !retainedOnly || !capture ? "not_a_stored_copy_read" : !isHtml ? "not_a_web_table"
          : splitBlockConfigured(readRules.splitBlock) ? "split_block_configured" : !readRules.group ? "RULE_KEY_MISSING:fees.schedule_group_row_codes" : !readRules.group.ok ? readRules.group.reason : null;
        if (why) return j({ ok: false, mode, reason: "FEE_SCHEDULE_GROUP_ROWS_UNREAD", detail: why, schedule: t(body.schedule), sha256: capture?.content_hash, workerVersion: VERSION }, 422);
      }
      // CF-247 s2061: a split-block list (configured) is read from its stored copy only, block by block; the year and audience come from the document
      // CF-247 s2363 FeeSchedule-YearFromTablesStatement: where the university's own sentence gives the year and audience of the tables that follow it (configured), a stored
      // PDF list that names its codes and whose tables prove no year themselves is read by that sentence; a list its own headings prove is read exactly as before
      const byStatement = !core && !groupMode && retainedOnly && !!sc.codes?.length && !splitBlockConfigured(readRules.splitBlock) && tablesStatementConfigured(readRules.tablesStatement)
        && !retainedScheduleYearContext(isHtml ? htmlTextLines(new TextDecoder().decode(b)) : isMd ? new TextDecoder().decode(b).split(/\r?\n/) : pageRows, sc, readRules.docAudience || [],
          readRules.otherAudience || [], readRules.periodPatterns || {}, sc.amountHeader);
      const stated = byStatement ? tablesStatementRead(d.places ?? [], sc.codes!, sc.fee_year, { patterns: readRules.tablesStatement!, other: readRules.otherAudience || [],
          period: statementPeriodRx(sc.fee_period || "year", readRules.periodPatterns || {}), header: sc.amountHeader, cells: readRules.cells, range: readRules.range, floors: sc.codeFloors, exclude: readRules.exclude }) : null;
      // a sentence that proves nothing leaves the list to the reading below, as before
      const split = !core && retainedOnly && splitBlockConfigured(readRules.splitBlock) ? splitBlockRead(pageRows, sc.fee_year, readRules.splitBlock!) : stated?.context ? stated : null;
      if (split && !split.context) {
        return j({ ok: false, mode, reason: "FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED", split_block: split.reason, schedule: t(body.schedule),
          sha256: capture?.content_hash, workerVersion: VERSION }, 422);
      }
      let parsedAll = core ? { rows: core.mapped.rows, rejected: core.mapped.rejected, period: sc.fee_period || "year",
          skipped: { ranges: [] as string[], differing_fees: [] as string[], held_identity: [] as { codes: string[]; reason: string }[], ...core.mapped.skipped } }
        : split ? scheduleRules({ rows: split.rows, rejected: split.rejected, held: split.held }, sc) : scheduleRules(parseRows(pageRows, readRules), sc);
      // CF-247 s2238: a group-row list's candidates, one per (course, column); the column each course takes is chosen by its registered length in the
      // database (svc_fee_schedule_group_pick_v1: exactly one column of the course's registered weeks, else the course is held), before any preview
      if (groupMode && readRules.group?.ok) {
        const gr = readGroupRows({ rows: pageRows, heads: d.heads ?? [], codes: sc.codes, cells: readRules.cells, range: readRules.range, rules: readRules.group.rules });
        const { data: pick, error: pickErr } = await c.rpc("svc_fee_schedule_group_pick_v1", { p_provider_cricos: sc.provider_cricos,
          p_rows: gr.rows.map(({ raw, ...x }) => ({ ...x, quote: raw })) });
        if (pickErr) throw Error("group pick: " + pickErr.message);
        const picked = (Array.isArray(pick?.rows) ? pick.rows : []) as { course_cricos: string; title: string; amount: number; quote: string; group_row: string;
          group_column: string; group_cell: number; group_weeks: number }[];
        const pickHeld = (Array.isArray(pick?.held) ? pick.held : []) as { code: string; reason: string }[];
        const byReason = new Map<string, string[]>();
        for (const h of pickHeld) byReason.set(String(h.reason), [...(byReason.get(String(h.reason)) || []), String(h.code)]);
        parsedAll = { rows: picked.map(({ quote, ...x }) => ({ ...x, raw: quote })), rejected: [], period: sc.fee_period || "course",
          skipped: { ranges: [], differing_fees: [], held_identity: [...gr.held, ...[...byReason].map(([reason, codes]) => ({ codes: codes.sort(), reason }))] } } as unknown as typeof parsedAll;
      }
      // CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (release 476 §1): a list keyed by the university's own course code: each row takes the registry code of the one course whose own bound
      // page prints both codes together (read in the container; the database checks the signed readings, and again before the write); any other row is held with its reason, never matched by name
      if (reg[t(body.schedule)]?.rowCode === "own_code") {
        if (!core || sc.codes?.length) return j({ ok: false, mode, reason: "FEE_SCHEDULE_OWN_CODE_LIST_FORM", detail: core ? "listed_codes_not_built" : "not_a_core_read", schedule: t(body.schedule), sha256: capture?.content_hash, workerVersion: VERSION }, 422);
        const { data: tied, error: tieErr } = await c.rpc("svc_fee_schedule_own_code_rows_v1", { p_provider_cricos: sc.provider_cricos, p_rows: parsedAll.rows.map(({ raw, ...x }) => ({ ...x, quote: raw })) });
        if (tieErr) throw Error("own code rows: " + tieErr.message);
        const why = new Map<string, string[]>();
        for (const h of (Array.isArray(tied?.held) ? tied.held : []) as { code: string; reason: string }[]) why.set(String(h.reason), [...(why.get(String(h.reason)) || []), String(h.code)]);
        parsedAll = { ...parsedAll, rows: ((Array.isArray(tied?.rows) ? tied.rows : []) as (Record<string, unknown> & { quote: string })[]).map(({ quote, ...x }) => ({ ...x, raw: quote })),
          skipped: { ...parsedAll.skipped, held_identity: [...(parsedAll.skipped.held_identity || []), ...[...why].map(([reason, codes]) => ({ codes: codes.sort(), reason }))] } } as unknown as typeof parsedAll;
      }
      const headingRows = isHtml ? htmlTextLines(new TextDecoder().decode(b))
        : isMd ? new TextDecoder().decode(b).split(/\r?\n/) : pageRows;
      // CF-247 s2208 FeeSchedule-AudienceCompanion: a list that proves no audience itself may be proved by its registration's companion copy
      let companion: { evidence_id: string; outcome: string; sha256?: string } | null = null, companionLine: string | null = null;
      if (!core && !split && retainedOnly && !retainedScheduleYearContext(headingRows, sc, readRules.docAudience || [], readRules.otherAudience || [], readRules.periodPatterns || {}, sc.amountHeader)) {
        const { data: comp, error: compErr } = await c.rpc("svc_fee_schedule_audience_companion_v1", { p_schedule: t(body.schedule), p_fee_year: sc.fee_year });
        if (compErr) throw Error("audience companion: " + compErr.message);
        if (comp?.evidence_id) {
          let outcome = "";
          let su2: URL | null = null;
          try { su2 = new URL(String(comp.source_url)) } catch { su2 = null }
          if (comp.held !== true) outcome = "AUDIENCE_COMPANION_COPY_NOT_HELD";
          else if (comp.own_site !== true || !su2 || !(await ownSite(c, sc.provider_cricos, su2))) outcome = "AUDIENCE_COMPANION_NOT_OWN_SITE";
          let html = "";
          if (!outcome) {
            const dl = await c.storage.from("evidence").download(String(comp.storage_path));
            if (dl.error || !dl.data) outcome = "AUDIENCE_COMPANION_COPY_UNREADABLE";
            else {
              const stored = new Uint8Array(await dl.data.arrayBuffer());
              const bytes = String(comp.storage_path).toLowerCase().endsWith(".gz") ? new Uint8Array(await new Response(new Blob([stored]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer()) : stored;
              const hex = async (x: Uint8Array) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", x))].map((y) => y.toString(16).padStart(2, "0")).join("");
              const want = String(comp.content_hash || "");
              if (want !== await hex(stored) && want !== await hex(bytes)) outcome = "AUDIENCE_COMPANION_COPY_CHANGED";
              else html = new TextDecoder().decode(bytes);
            }
          }
          if (!outcome) {
            const check = audienceCompanionCheck({ quote: String(comp.quote || ""), companionLines: htmlTextLines(html), companionHtml: html, listUrl: sc.url,
              listTitle: sc.label, feeYear: sc.fee_year, listLines: [...headingRows, ...pageRows], documentAudience: readRules.docAudience || [],
              otherAudience: readRules.otherAudience || [] });
            if (!check.ok) outcome = check.reason || "AUDIENCE_COMPANION_REFUSED";
            else {
              companionLine = check.line;
              outcome = retainedScheduleYearContext(headingRows, sc, readRules.docAudience || [], readRules.otherAudience || [], readRules.periodPatterns || {}, sc.amountHeader, companionLine)
                ? "proved_audience" : "AUDIENCE_COMPANION_NO_TABLE_HEADING";
            }
          }
          companion = { evidence_id: String(comp.evidence_id), outcome, ...(outcome === "proved_audience" ? { sha256: String(comp.content_hash || "") } : {}) };
        }
      }
      // CF-247 s2207 release 288 section 3 (i): page furniture of a PDF read as pages (recurrence across its own pages); none for HTML or a text copy
      const furniture = headingRows === pageRows && d.pages.length > 1 ? pageFurniture(d.pages, (l) => SCOPE_DATA.test(l), opensTable(schedulePeriodRx(sc.fee_period || "year", readRules.periodPatterns || {}))) : undefined;  // release 292 section 1
      const yearContext = core ? core.mapped.year_context : split ? split.context : retainedOnly ? retainedScheduleYearContext(headingRows, sc, readRules.docAudience || [], readRules.otherAudience || [], readRules.periodPatterns || {}, sc.amountHeader, companionLine) : null;  // s2000; s2021; s2208
      // CF-247 s2013: a listed-code schedule read from its stored copy reads only the proven table block (one PDF row stream; other forms are held)
      let scopeHeader: string[] | null = null;  // CF-247 s2017: the proven table's own header lines (the amount header is proved there only)
      if (!core && !split && !groupMode && retainedOnly && sc.codes?.length && yearContext) {  // CF-247 s2238: a group-row list is scoped by its group rows  // CF-247 s2061: a split-block list is scoped by its own blocks
        const scope = headingRows === pageRows ? scheduleTableScope(pageRows, yearContext, sc, readRules.otherAudience || [], schedulePeriodRx(sc.fee_period || "year", readRules.periodPatterns || {}), furniture) : { hold: "format", rows: [], excluded: [] };
        if (scope.hold) {
          return j({ ok: false, mode, reason: "FEE_SCHEDULE_TABLE_SCOPE_UNPROVED", scope: scope.hold, schedule: t(body.schedule),
            sha256: capture?.content_hash, workerVersion: VERSION }, 422);
        }
        const inScope = scheduleRules(parseRows(scope.rows, readRules), sc);
        parsedAll = { ...inScope, rows: inScope.rows.filter((r) => !scope.excluded.includes(r.course_cricos)),
          skipped: { ...inScope.skipped, held_identity: [...(inScope.skipped.held_identity || []),
            ...(scope.excluded.filter((x) => !(scope.contradicted || []).includes(x)).length ? [{ codes: scope.excluded.filter((x) => !(scope.contradicted || []).includes(x)), reason: "CODE_NOT_UNIQUE_IN_TABLE" }] : []),
            ...((scope.contradicted || []).length ? [{ codes: scope.contradicted!, reason: "ROW_AUDIENCE_OR_YEAR_CONTRADICTS_TABLE" }] : [])] } };
        scopeHeader = scope.header || [];
      }
      const amountHeader = core ? (sc.amountHeader ? core.mapped.amount_header : null) : sc.amountHeader ? scheduleHeaderPrinted(scopeHeader ?? [...headingRows, ...pageRows], sc.amountHeader) : null;  // v7.2 close item 3; s2017: the proven table only
      if (retainedOnly && !yearContext) {
        return j({ ok: false, mode, reason: "FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED", ...(companion ? { audience_companion: companion } : {}), ...(stated ? { tables_statement: stated.reason } : {}),
          schedule: t(body.schedule), sha256: capture?.content_hash, workerVersion: VERSION }, 422);
      }
      // v0.9.0: an optional list of course codes limits the rows to those checked one by one (the rest are parked, not applied)
      const asked = Array.isArray(body.codes) ? (body.codes as unknown[]).map((x) => t(x).toUpperCase()).filter((x) => CODE_CELL.test(x)) : null;
      // s1396: a schedule registered for named codes reads those codes only; a run naming another code is refused
      if (sc.codes && asked && asked.some((x) => !sc.codes!.includes(x))) throw Error("codes outside the schedule's registered codes: " + asked.filter((x) => !sc.codes!.includes(x)).join(", "));
      const only = sc.codes ? new Set(asked && asked.length ? asked : sc.codes) : asked ? new Set(asked) : null;
      const parsed = only ? { rows: parsedAll.rows.filter((r) => only.has(r.course_cricos)), rejected: parsedAll.rejected } : parsedAll;
      const parked = only ? parsedAll.rows.filter((r) => !only.has(r.course_cricos)).map((r) => r.course_cricos) : [];
      // CF-247 s2346 FeeList-ChangedCopyQualify: the trial's rows go to the one check of the database. Taken: the switch names this copy (its own receipt and way back) and a dry run goes on
      // with these same rows. Not taken: the copy stays held, with every reason; the live fees and the switch are as they were
      if (trial && capture && core) {
        const { data: taken, error: takeErr } = await c.rpc("svc_fee_list_copy_take_v1", { p_schedule: t(body.schedule), p_evidence: capture.evidence_id, p_sha256: capture.content_hash,
          p_read: { build: core.build, rule_digest: core.rule_digest, request_id: core.request_id, rows: core.mapped.rows.length, registration: trial.registration }, p_year_context: yearContext,
          p_rows: parsed.rows.map(({ raw, ...x }) => ({ ...x, quote: raw })), p_not_read: parsedAll.skipped, p_take: qualifyCopy ? body.take === true : true });
        if (takeErr) throw Error("fee list copy take: " + takeErr.message);
        if (qualifyCopy || taken?.taken !== true) {
          return j({ ok: qualifyCopy && taken?.passed === true, mode, ...(taken?.taken === true ? {} : { reason: COPY_CHANGED, held: true }), schedule: t(body.schedule), sha256: capture.content_hash,
            evidence_id: capture.evidence_id, parsedRows: parsed.rows.length, trial: taken ?? null, read_route: readRoute, workerVersion: VERSION }, taken?.passed === true && qualifyCopy ? 200 : 409);
        }
      }
      if (registerSource) {
        if (!capture) throw Error("Registration requires verified stored bytes");
        // CF-247 s2012: a scoped registration (listed codes) carries typed row provenance; the database inherits a qualification only with it
        // CF-247 s2061: a split-block row's provenance is its own block (opened by its code line, one fee line); recorded per row
        // CF-247 s2317: a core read's rows carry the signed answer's own spans; the table block is never computed from today's parse for them
        const prov = core || split || groupMode ? null : sc.codes ? tableBlockProvenance(headingRows, yearContext, parsed.rows.map((r) => r.raw), sc.fee_year, readRules.otherAudience || [], furniture) : null;  // CF-247 s2238: a group row is its own proof
        if (prov && !prov.ok) {
          return j({ ok: false, mode, reason: "FEE_SCHEDULE_ROW_PROVENANCE_UNPROVED", provenance: prov, schedule: t(body.schedule),
            sha256: capture.content_hash, workerVersion: VERSION }, 422);
        }
        const { data: registration, error } = await c.rpc("svc_fee_schedule_source_register_v1", {
          p_schedule: t(body.schedule), p_config: reg[t(body.schedule)], p_evidence: capture.evidence_id,
          p_sha256: capture.content_hash, p_rows: parsed.rows.map(({ raw, ...row }) => (split ? { ...row, table_block: (row as any).block ?? null, table_block_proved: true }
            : prov ? { ...row, table_block: prov.table, table_block_proved: true } : row)),
        });
        if (error) throw Error(error.message);
        return j({ ok: registration?.registered === true, mode, registration, ...(companion ? { audience_companion: companion } : {}),
          schedule: t(body.schedule), sha256: capture.content_hash, year_context: yearContext, read_route: readRoute, workerVersion: VERSION }, registration?.registered ? 200 : 409);
      }
      const { data: preview, error } = await c.rpc("svc_fee_schedule_preview", { p_provider_cricos: sc.provider_cricos, p_fee_year: sc.fee_year,
        p_rows: parsed.rows.map(({ raw, ...x }) => x) });
      if (error) throw Error(error.message);
      if (overlayMode) {
        // CF-247 s2031: the existing read and the existing read-only (STABLE) catalogue comparison; nothing registered, applied, stored or enqueued
        const prov = split || groupMode ? null : sc.codes ? tableBlockProvenance(headingRows, yearContext, parsed.rows.map((r) => r.raw), sc.fee_year, readRules.otherAudience || [], furniture) : null;  // CF-247 s2238: a group row is its own proof  // CF-247 s2061
        return j({ ok: true, mode, writes: 0, overlay_digest: overlayDigest, parent: { schedule: t(body.schedule), digest: parentDigest },
          candidate: body.registration ? t(body.registration.schedule_key) : null, provider_cricos: sc.provider_cricos, fee_year: sc.fee_year,
          sha256: capture?.content_hash, evidence_id: capture?.evidence_id, year_context: yearContext, amount_header: sc.amountHeader ? amountHeader : undefined,
          parsedRows: parsed.rows.length, rows: parsed.rows.map(({ raw, ...x }) => x), skipped: parsedAll.skipped, parked, provenance: prov, preview, workerVersion: VERSION });
      }
      if (mode === "apply") {
        if (parsed.rows.length < (only ? 1 : 10)) throw Error("too few rows parsed; apply refused");
        // s1608: a stored capture is itself the evidence (its own path and recorded sha-256); a direct read is stored as before
        const path = capture ? capture.storage_path : `layer2/AU/fee-schedules/${sc.provider_cricos}/${sc.fee_year}/${sha}.${isHtml ? "html" : "pdf"}`;
        let reuse = "";  // CF-247 s2173 (release 163 §2): the path of a readable, open stored copy of the registered address with these bytes
        if (!capture) {
          const { data: same, error: sameErr } = await c.rpc("svc_fee_schedule_same_copy_v1", { p_provider_cricos: sc.provider_cricos, p_fee_year: sc.fee_year,
            p_schedule: t(body.schedule), p_url: sc.url, p_sha256: sha });
          if (sameErr) throw Error("same-copy check: " + sameErr.message);
          reuse = typeof same?.storage_path === "string" ? same.storage_path : "";
          if (!reuse) {  // nothing stored holds these bytes readable: store them, as before
            const up = await c.storage.from("evidence").upload(path, b, { contentType: isHtml ? "text/html" : "application/pdf", upsert: true });
            if (up.error) throw Error("evidence upload failed: " + up.error.message);
          }
        }
        // CF-247 s1880 (PR C): the list is applied in chunks of reading.fee_schedule_apply_rows rows (a pipeline setting, never a number here), each
        // its own call to the same function under the 8 s statement limit, cut only between course codes; the chunks' answers are added up
        const { data: ws, error: wsErr } = await c.rpc("svc_worker_settings_v1", {});
        if (wsErr) throw Error(wsErr.message);
        const chunkRows = Math.floor(Number((ws || {})["reading.fee_schedule_apply_rows"]));
        if (!Number.isFinite(chunkRows) || chunkRows < 1) throw Error("pipeline setting reading.fee_schedule_apply_rows is missing");
        const verified = !!(retainedOnly && capture);
        const rowsOut = verified
          // v7.2 close item 3: each row carries the amount column header printed on this same stored document, when the registration declares one
          ? parsed.rows.map(({ raw, ...x }) => ({ ...x, quote: raw, ...(amountHeader ? { amount_header: amountHeader } : {}) })).map((x) => ({ ...x, rules_digest: rulesDigest?.digest ?? null }))  // CF-247 s2042
            .map((x) => ({ ...x, read_route: receiptRead(rulesDigest?.digest ?? null) }))  // CF-247 s2197 release 332 §2: the read that produced the row, kept on its receipt
            // CF-247 s2208 release 288 section 3 (ii): the companion copy this read checked (id and hash) rides on every row; the apply cites it, never a fresh lookup
            .map((x) => companionLine && companion?.outcome === "proved_audience" ? { ...x, companion_evidence_id: companion.evidence_id, companion_sha256: companion.sha256 ?? null } : x)
          : parsed.rows.map(({ raw, ...x }) => x);
        const chunks = applyChunks(rowsOut, chunkRows);
        const parts: any[] = [];
        for (let i = 0; i < chunks.length; i++) {
          const { data: part, error: ae } = verified
            ? await c.rpc("svc_fee_schedule_apply_verified_v1", {
              p_provider_cricos: sc.provider_cricos, p_fee_year: sc.fee_year, p_schedule: t(body.schedule),
              p_evidence_id: capture!.evidence_id, p_sha256: capture!.content_hash, p_year_context: yearContext, p_rows: chunks[i] })
            : await c.rpc("svc_fee_schedule_apply", { p_provider_cricos: sc.provider_cricos, p_fee_year: sc.fee_year,
              p_storage_path: reuse || path, p_url: sc.url, p_sha256: capture ? capture.content_hash : sha,  // s2173: the found copy's own path
              p_schedule: t(body.schedule), p_rows: chunks[i] });
          // the chunks before this one are written; the request can be sent again and skips them
          if (ae) throw Error(`chunk ${i + 1} of ${chunks.length}: ${ae.message} (${i} chunk(s) written; send the request again to resume)`);
          parts.push(part);
          if (verified && stopsTheList(part)) break;  // a refusal that holds for the whole list stops the request, as a single call did
        }
        const applied = verified ? sumVerified(parts, chunkRows) : sumNative(parts, chunkRows);
        return j({ ok: true, mode, schedule: t(body.schedule), url: sc.url, sha256: capture ? capture.content_hash : sha, via, capture, parsedRows: parsed.rows.length, rejectedRows: parsed.rejected.length,
          parked, preview: { actions: preview?.actions, bound: preview?.bound }, applied, read_route: readRoute, workerVersion: VERSION });
      }
      // CF-247 s2202 (release 257 §2): a dry run that read the address itself (direct or Firecrawl) stores the exact bytes it read, through the capture
      // path (svc_fee_schedule_capture_v1: one evidence row per sha-256 and path), under the registered address, so the state route has the same file to
      // compare with. Stored only from the provider's own site with robots.txt allowing it; a bytes signature that is not the registered format is not
      // stored. A held list still writes no fee. A stored copy that was read (stored_capture) is already the evidence.
      let stored: { stored: boolean; reason?: string; evidence_id?: string; storage_path?: string; new?: boolean } = capture
        ? { stored: false, reason: "READ_FROM_STORED_COPY", evidence_id: capture.evidence_id, storage_path: capture.storage_path }
        : { stored: false };
      if (!capture) {
        const isPdfRead = b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;  // fixed: "%PDF", the file's own signature
        const finalUrl = via === "direct" && rr?.url ? rr.url : sc.url;
        if (sc.format !== "html" && !isPdfRead) stored = { stored: false, reason: "NOT_THE_REGISTERED_FORMAT" };
        else if (!(await ownSite(c, sc.provider_cricos, su)) || !(await ownSite(c, sc.provider_cricos, new URL(finalUrl)))) stored = { stored: false, reason: "NOT_THE_PROVIDER_OWN_SITE" };
        else {
          const rb = await fetch(su.origin + "/robots.txt", { headers: { "user-agent": "CourseFinder-Pilot/fee-schedule-0.2" }, signal: AbortSignal.timeout(8000) }).then((r) => r.ok ? r.text() : "").catch(() => "");  // fixed: robots.txt read time-out
          if (robotsDisallows(rb, su.pathname + su.search)) stored = { stored: false, reason: "ROBOTS_DISALLOWS" };
          else {
            const cricos = sc.provider_cricos.toUpperCase();
            const path = `layer2/AU/fee-schedules/${cricos}/${sc.fee_year}/${sha}.${isPdfRead ? "pdf" : "html"}`;
            const up = await c.storage.from("evidence").upload(path, b, { contentType: isPdfRead ? "application/pdf" : "text/html", upsert: true });
            if (up.error) throw Error("evidence upload failed: " + up.error.message);
            const { data: cap, error: ce } = await c.rpc("svc_fee_schedule_capture_v1", { p_provider_cricos: cricos, p_fee_year: sc.fee_year, p_storage_path: path,
              p_url: sc.url, p_sha256: sha, p_schedule: t(body.schedule), p_pages: isPdfRead ? d.numPages : 1, p_mime: isPdfRead ? "application/pdf" : "text/html" });
            if (ce) throw Error("dry-run evidence: " + ce.message);
            stored = { stored: true, evidence_id: String(cap.evidence_id), storage_path: path, new: cap?.new === true };
          }
        }
      }
      // CF-247 s2201 FeeSchedule-RegistrationState: a dry run is recorded (the codes it read, the bytes, rows parsed and its preview), so a held list
      // is switched on (security.fee_schedule_registration_state_set_v1) only after a dry run of its present codes
      const { data: dryRunRecord, error: dryRunErr } = await c.rpc("svc_fee_schedule_dry_run_record_v1", { p_schedule: t(body.schedule),
        p_codes: only ? [...only].sort() : null, p_evidence: capture?.evidence_id ?? stored.evidence_id ?? null, p_sha256: retainedOnly ? capture?.content_hash ?? null : sha,
        p_result: { parsed_rows: parsed.rows.length, rejected_rows: parsed.rejected.length, parked: parked.length, preview, conflicts: preview?.conflicts ?? null, worker: VERSION,
          via, read_url: via === "direct" && rr?.url ? rr.url : sc.url, store: stored, read_route: readRoute } });
      return j({ ok: true, mode, schedule: t(body.schedule), label: sc.label, held: !!sc.held, url: sc.url,
        dry_run_record: dryRunErr ? { recorded: false, error: dryRunErr.message } : dryRunRecord, dry_run_evidence: stored,
        sha256: retainedOnly ? capture?.content_hash : sha, year_context: yearContext, amount_header: sc.amountHeader ? amountHeader : undefined, bytes: b.length, numPages: d.numPages,
        parsedRows: parsed.rows.length, rejectedRows: parsed.rejected.length, skipped: parsedAll.skipped, rejectedSample: parsed.rejected.slice(0, 8), parked, preview, via, capture, read_route: readRoute,
        // v0.9.3: what the HTML reader saw (tables on the page, tables with the schedule's header, its first rows), so a page shape it cannot read is shown, not guessed
        html: isHtml ? { tablesFound: d.tablesFound, tablesRead: d.numPages, rows: d.pages[0].rows.length, firstRows: d.pages[0].rows.slice(0, 6).map((r: string) => String(r).slice(0, 200)) } : undefined, workerVersion: VERSION });
    }
    if (mode === "check_documents") {
      const docs: [string, string][] = [...Object.entries(SCHEDULES).map(([k, v]) => [k, v.url] as [string, string]),
        ...Object.entries(await englishTables(c)).flatMap(([k, v]) => [[`${k}:table1`, v.table1], [`${k}:table3`, v.table3]] as [string, string][])];
      const results: unknown[] = [];
      for (const [key, url] of docs) {
        let sha: string | null = null, http: number | null = null, note: string | null = null;
        try {
          const r = await fetch(url, { redirect: "follow", headers: { "user-agent": "CourseFinder-Pilot/document-check-0.8" }, signal: AbortSignal.timeout(30000) });
          http = r.status;
          if (r.ok) { const b = new Uint8Array(await r.arrayBuffer()); sha = [...new Uint8Array(await crypto.subtle.digest("SHA-256", b))].map((x) => x.toString(16).padStart(2, "0")).join("") }
          else note = `HTTP ${r.status}`;
        } catch (e) { note = e instanceof Error ? e.message : String(e) }
        const { data, error } = await c.rpc("svc_provider_document_check_record", { p_doc_key: key, p_url: url, p_sha256: sha, p_http_status: http, p_note: note });
        results.push({ key, http, changed: error ? null : data?.changed, error: error?.message || note });
      }
      return j({ ok: true, mode, documents: results.length, changed: results.filter((r: any) => r.changed).length, results, workerVersion: VERSION });
    }
    if (mode === "elp_dry_run" || mode === "elp_apply") {
      const ets = await englishTables(c);
      const et = ets[t(body.table)];
      if (!et) throw Error("unknown English table; registered: " + Object.keys(ets).join(", "));
      for (const doc of [et.table1, et.table3]) if (!(await ownSite(c, et.provider_cricos, new URL(doc)))) throw Error("an English table document is not on the provider's own site");
      const get = async (url: string) => {
        const rr = await fetch(url, { redirect: "follow", headers: { "user-agent": "CourseFinder-Pilot/english-table-0.7" } });
        if (!rr.ok) throw Error(`HTTP ${rr.status} for ${url}`);
        const b = new Uint8Array(await rr.arrayBuffer());
        const hb = await crypto.subtle.digest("SHA-256", b);
        return { b, sha: [...new Uint8Array(hb)].map((x) => x.toString(16).padStart(2, "0")).join("") };
      };
      const [d1, d3] = [await get(et.table1), await get(et.table3)];
      const t1 = parseUqTable1((await pdfItems(d1.b, 40)).items);
      const t3 = parseUqTable3Minimum((await pdfRows(d3.b, 5)).pages.flatMap((p) => p.rows));
      const programs = t1.programs.map(({ ielts_text, page, ...x }) => x);
      const { data: preview, error } = await c.rpc("svc_english_table_preview", { p_provider_cricos: et.provider_cricos, p_programs: programs, p_minimum: t3.requirements });
      if (error) throw Error(error.message);
      const parse = { programs: t1.programs.length, unassigned: t1.unassigned, issues: [...t1.issues, ...t3.issues], minimum: t3.requirements,
        table1: t1.programs.map((p) => ({ name: p.name, section: p.section, page: p.page, ielts: p.ielts_text, tests: p.requirements.map((q) => q.test_code) })) };
      if (mode === "elp_apply") {
        if (parse.issues.length || parse.unassigned.length || t1.programs.length < 30 || t3.requirements.length < 3) throw Error("parser reported issues; apply refused");
        const docs: Record<string, unknown> = {};
        for (const [k, d, url] of [["table1", d1, et.table1], ["table3", d3, et.table3]] as const) {
          const path = `layer2/AU/english-requirements/${et.provider_cricos}/${k}/${d.sha}.pdf`;
          const up = await c.storage.from("evidence").upload(path, d.b, { contentType: "application/pdf", upsert: true });
          if (up.error) throw Error("evidence upload failed: " + up.error.message);
          docs[k] = { storage_path: path, sha256: d.sha, url, document: k };
        }
        const { data: applied, error: ae } = await c.rpc("svc_english_table_apply", { p_provider_cricos: et.provider_cricos, p_programs: programs,
          p_minimum: t3.requirements, p_table1: docs.table1, p_table3: docs.table3 });
        if (ae) throw Error(ae.message);
        return j({ ok: true, mode, table: t(body.table), sha256: { table1: d1.sha, table3: d3.sha }, parse: { programs: parse.programs, issues: parse.issues },
          preview: { by_plan: preview?.by_plan, would_write: preview?.would_write }, applied, workerVersion: VERSION });
      }
      return j({ ok: true, mode, table: t(body.table), label: et.label, sha256: { table1: d1.sha, table3: d3.sha }, parse, preview, workerVersion: VERSION });
    }
    if (mode !== "inspect") throw Error("supported modes: inspect, capture, dry_run, apply, preview_overlay, elp_dry_run, elp_apply, check_documents");
    const u = new URL(t(body.url));
    if (!t(body.provider_cricos)) throw Error("inspect needs provider_cricos: an address is read only on that provider's own site");
    if (!(await ownSite(c, t(body.provider_cricos), u))) throw Error("address must be https on the provider's own site");
    const r = await fetch(u, { redirect: "follow", headers: { "user-agent": "CourseFinder-Pilot/fee-schedule-0.1" } });
    if (!r.ok) throw Error(`HTTP ${r.status}`);
    const type = t(r.headers.get("content-type")).toLowerCase();
    const bytes = new Uint8Array(await r.arrayBuffer());
    const hashBuf = await crypto.subtle.digest("SHA-256", bytes);
    const sha256 = [...new Uint8Array(hashBuf)].map((x) => x.toString(16).padStart(2, "0")).join("");
    if ((type.includes("pdf") || u.pathname.toLowerCase().endsWith(".pdf")) && body.positions === true) {
      const d = await pdfItems(bytes, Number(body.max_pages || 3));
      return j({ ok: true, mode, kind: "pdf_items", url: u.toString(), bytes: bytes.length, sha256, numPages: d.numPages, items: d.items, workerVersion: VERSION });
    }
    if (type.includes("pdf") || u.pathname.toLowerCase().endsWith(".pdf")) {
      const d = await pdfRows(bytes, Number(body.max_pages || 3));
      const all = d.pages.flatMap((p) => p.rows).join("\n");
      return j({ ok: true, mode, kind: "pdf", url: u.toString(), bytes: bytes.length, sha256, numPages: d.numPages,
        cricosLikeOnInspectedPages: (all.match(CRICOS) || []).length, moneyOnInspectedPages: (all.match(MONEY) || []).length,
        pages: d.pages.map((p) => ({ page: p.page, rows: p.rows.slice(0, Number(body.max_rows || 45)) })), workerVersion: VERSION });
    }
    const html = new TextDecoder().decode(bytes);
    const links = [...html.matchAll(/href=["']([^"']+\.(?:pdf|xlsx|csv))["']/gi)].map((m) => new URL(m[1], u).toString());
    const text = htmlTextLines(html);
    const want = t(body.grep);
    const lines = want ? text.filter((l) => new RegExp(want, "i").test(l)) : text;
    return j({ ok: true, mode, kind: "html", url: u.toString(), bytes: bytes.length, sha256, lineCount: text.length,
      lines: lines.slice(Number(body.from || 0), Number(body.from || 0) + Number(body.max_rows || 120)),
      documentLinks: [...new Set(links)].filter((l) => /fee|tuition|intl|international/i.test(l)).slice(0, 60),
      cricosLike: (html.match(CRICOS) || []).length, workerVersion: VERSION });
  } catch (e) {
    return j({ ok: false, error: e instanceof Error ? e.message : String(e), workerVersion: VERSION }, 422);
  }
});
