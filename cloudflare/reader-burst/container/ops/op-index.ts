// Untether-Core C1: the container's read operations (route /ops-v1). One fixed set of generic operations, each chosen by name and parameterised only
// by reader rule keys; each answer is typed, names the evidence, rules and build it was read under, and points every value to its source span.
// The gateway signs the answer (ops/contract.ts sign) with its own key; the container holds no key, fetches nothing and writes nothing.
import { admitBytes, requestFingerprint, type OpRequest, type Refusal, type Span } from "./op-contract.ts";
import * as countryRows from "./op-course-country-rows.ts";
import * as fee from "./op-fee-schedule-block.ts";
import * as term from "./op-term-date-join.ts";
import * as table from "./op-table.ts";
import * as termRow from "./op-term-row-deadline.ts";
import * as central from "./op-central-deadline.ts";
import * as link from "./op-official-link.ts";
import * as accordion from "./op-accordion.ts";
import * as labelled from "./op-labelled-value.ts";
import * as list from "./op-list.ts";
import * as ladder from "./op-band-ladder.ts";
import * as pdfGrid from "./op-pdf-cell-grid.ts";
import * as entryRank from "./op-course-entry-rank.ts";
import * as entryClause from "./op-entry-clause.ts";
import * as englishPolicy from "./op-english-policy.ts";
import * as englishPolicyTable from "./op-english-policy-table.ts";
import { htmlRows, htmlTextLines, markdownRowsAt, pdfRows } from "./op-rows.ts";

export type OpContext = { build: string; maxBytes: number; maxPages: number;
  // deno-lint-ignore no-explicit-any
  pdf?: (bytes: Uint8Array) => Promise<any>;
  // op 5 (PDF cell grid): the container's positioned pages of a stored PDF (unpdf and pdf.ts pdfPages), bounded by the page allowance
  pdfPositioned?: pdfGrid.PdfPositioned };
export type OpAnswer = { ok: boolean; op: string; op_version: number; evidence_sha256: string; rule_digest: string; build: string;
  request?: { fingerprint: string; job_id: string; item_id: string; evidence_id: string };
  refusal?: Refusal; detail?: string; key?: string; rows_digest?: string; result?: unknown; spans?: Span[]; unbacked_values?: unknown[] };

/** The operations this build answers: the rule field each reads and its closed key set (S1-Build registers both). */
export const OPERATIONS: Record<string, { version: number; field: string | string[]; keys: typeof fee.KEYS }> = {
  [fee.OP]: { version: fee.OP_VERSION, field: "fees", keys: fee.KEYS },
  [term.OP]: { version: term.OP_VERSION, field: "intakes", keys: term.KEYS },
  [table.OP]: { version: table.OP_VERSION, field: table.FIELDS, keys: table.KEYS },
  [termRow.OP]: { version: termRow.OP_VERSION, field: "intakes", keys: termRow.KEYS },
  [central.OP]: { version: central.OP_VERSION, field: "intakes", keys: central.KEYS },
  [link.OP]: { version: link.OP_VERSION, field: "all", keys: link.KEYS },
  [accordion.OP]: { version: accordion.OP_VERSION, field: accordion.FIELDS, keys: accordion.KEYS },
  [labelled.OP]: { version: labelled.OP_VERSION, field: labelled.FIELDS, keys: labelled.KEYS },
  [list.OP]: { version: list.OP_VERSION, field: list.FIELDS, keys: list.KEYS },
  [ladder.OP]: { version: ladder.OP_VERSION, field: ladder.FIELDS, keys: ladder.KEYS },
  [countryRows.OP]: { version: countryRows.OP_VERSION, field: "aer", keys: countryRows.KEYS },
  [pdfGrid.OP]: { version: pdfGrid.OP_VERSION, field: pdfGrid.FIELDS, keys: pdfGrid.KEYS },
  [entryRank.OP]: { version: entryRank.OP_VERSION, field: "aer", keys: entryRank.KEYS },
  [entryClause.OP]: { version: entryClause.OP_VERSION, field: "aer", keys: entryClause.KEYS },
  [englishPolicy.OP]: { version: englishPolicy.OP_VERSION, field: "english", keys: englishPolicy.KEYS },
  [englishPolicyTable.OP]: { version: englishPolicyTable.OP_VERSION, field: "english", keys: englishPolicyTable.KEYS } };

const sha256 = async (s: string) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))].map((x) => x.toString(16).padStart(2, "0")).join("");
function decode(ev: OpRequest["evidence"]): Uint8Array | null {
  if (typeof ev?.text === "string") return new TextEncoder().encode(ev.text);
  if (typeof ev?.bytes_b64 === "string") { try { return Uint8Array.from(atob(ev.bytes_b64), (c) => c.charCodeAt(0)) } catch { return null } }
  return null;
}
const nonEmpty = (v: unknown) => typeof v === "string" && v.trim() !== "";

export async function runOp(req: OpRequest, ctx: OpContext): Promise<OpAnswer> {
  // every answer, a refusal included, names the exact request it answers (PC 06:16): a verifier refuses it for any other item
  const request = { fingerprint: await requestFingerprint(req), job_id: String(req?.job_id ?? ""), item_id: String(req?.item_id ?? ""),
    evidence_id: String(req?.evidence?.evidence_id ?? "") };
  const base = { op: String(req?.op || ""), op_version: Number(req?.op_version || 0), evidence_sha256: String(req?.evidence?.sha256 || ""),
    rule_digest: String(req?.rule_digest || ""), build: ctx.build, request };
  const refuse = (refusal: Refusal, extra: Record<string, unknown> = {}): OpAnswer => ({ ok: false, ...base, refusal, ...extra });
  const def = OPERATIONS[base.op];
  if (!def || def.version !== base.op_version) return refuse("RULE_KEY_UNKNOWN", { detail: "operation" });
  if (!nonEmpty(req.job_id) || !nonEmpty(req.item_id) || !nonEmpty(req.evidence?.evidence_id)) return refuse("REQUEST_IDENTITY_MISSING");
  if (!(Array.isArray(def.field) ? def.field.includes(String(req.rules?.field)) : req.rules?.field === def.field)) return refuse("RULE_FIELD_MISMATCH", { detail: `expected ${[def.field].flat().join(" or ")}` });
  const bytes = decode(req.evidence);
  if (!bytes) return refuse("CONTENT_TYPE_UNSUPPORTED");
  const admitted = await admitBytes(req, def.keys, bytes, ctx.maxBytes);
  if (!admitted.ok) return refuse(admitted.reason, admitted.key ? { key: admitted.key } : {});
  if (base.op === countryRows.OP) return { ...base, ...(countryRows.answer(req, bytes) as Out) };
  if (base.op === fee.OP) return { ...base, ...(await feeScheduleBlock(req, bytes, ctx)) };
  if (base.op === term.OP) return { ...base, ...termDateJoin(req, bytes) };
  if (base.op === table.OP) return { ...base, ...tableOp(req, bytes) };
  if (base.op === termRow.OP) return { ...base, ...termRowDeadline(req, bytes) };
  if (base.op === central.OP) return { ...base, ...centralDeadlineJoin(req, bytes) };
  if (base.op === link.OP) return { ...base, ...(await officialLinkIdentity(req, bytes, ctx)) };
  if (base.op === accordion.OP) return { ...base, ...(accordion.answer(req, bytes) as Out) };
  if (base.op === labelled.OP) return { ...base, ...(labelled.answer(req, bytes) as Out) };
  if (base.op === list.OP) return { ...base, ...(list.answer(req, bytes) as Out) };
  if (base.op === ladder.OP) return { ...base, ...(ladder.answer(req, bytes) as Out) };
  if (base.op === pdfGrid.OP) return { ...base, ...((await pdfGrid.answer(req, bytes, ctx)) as Out) };
  if (base.op === entryRank.OP) return { ...base, ...(entryRank.answer(req, bytes) as Out) };
  if (base.op === entryClause.OP) return { ...base, ...(entryClause.answer(req, bytes) as Out) };
  if (base.op === englishPolicy.OP) return { ...base, ...(englishPolicy.answer(req, bytes) as Out) };
  if (base.op === englishPolicyTable.OP) return { ...base, ...(englishPolicyTable.answer(req, bytes) as Out) };
  return refuse("RULE_KEY_UNKNOWN", { detail: "operation" });
}

type Reg = { fee_year: number; fee_period?: string; codes?: string[]; amount_header?: string; header?: string; bare_amounts?: boolean; row_code?: string; amount_by_header?: boolean; table_heading?: string };
type FeeOut = Omit<OpAnswer, "op" | "op_version" | "evidence_sha256" | "rule_digest" | "build" | "request">;
/** What feeScheduleBlock reads before binding (release 212 §3: exported so the equivalence proof walks the same rows, headings and header rows): the
 *  compiled rules, the schedule, the verified period proof and the row streams of the stored copy; or the refusal the operation answers with. */
export type FeeReadContext = { R: ReturnType<typeof fee.compileRules>; sc: fee.Schedule; proof: fee.PeriodProof; rows: string[]; headings: string[];
  place: (l: number) => number; header: (l: number) => string | null; page: (l: number) => number | undefined; tableHeads: { start: number; end: number; head?: number; skipped?: true }[];
  cells?: fee.PlacedCell[][];  // s2285: a PDF row's cells in place
  tableOf?: (l: number) => number | undefined };  // s2234: a web page row's own table (htmlRows), for a registration that names its table
export async function feeReadContext(req: OpRequest, bytes: Uint8Array, ctx: OpContext): Promise<{ ok: true; c: FeeReadContext } | { ok: false; out: FeeOut }> {
  const keys = req.rules.keys || {};
  let R = fee.compileRules(keys);
  const input = (req.input ?? {}) as { identity?: string; schedule?: Reg; period_proof?: { source?: string; digest?: string; period?: string } };
  if (!nonEmpty(input.identity)) return { ok: false, out: { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "registration identity" } };
  const reg = (input.schedule ?? {}) as Reg;
  const sc: fee.Schedule = { fee_year: Number(reg.fee_year), ...(reg.fee_period ? { fee_period: String(reg.fee_period) } : {}),
    ...(Array.isArray(reg.codes) ? { codes: reg.codes.map(String) } : {}), ...(reg.amount_header ? { amount_header: String(reg.amount_header) } : {}) };
  if (!Number.isInteger(sc.fee_year) || sc.fee_year < 1000 || sc.fee_year > 9999) return { ok: false, out: { ok: false, refusal: "RULE_VALUE_INVALID", detail: "registration year" } };  // fixed: a calendar year
  // s2225 FeeSchedule-OwnCodeRows (release 287 §1 and §2): each reading is stated by the registration; anything else it says is refused, never guessed
  const rowCode = reg.row_code == null || reg.row_code === "" ? "registry" : String(reg.row_code);
  if (rowCode !== "registry" && rowCode !== "own_code" && rowCode !== "registry_below") return { ok: false, out: { ok: false, refusal: "RULE_VALUE_INVALID", detail: "registration row code" } };  // fixed: the registration's closed set
  if (rowCode === "own_code") {
    const own = fee.ownCodeRules(R);
    if (!own) return { ok: false, out: { ok: false, refusal: "RULE_KEY_MISSING", key: "fees.schedule_own_code_cell_patterns" } };
    R = own; sc.row_code = "own_code";
  }
  if (reg.amount_by_header === true) {
    if (!sc.amount_header) return { ok: false, out: { ok: false, refusal: "RULE_KEY_MISSING", detail: "registration amount header" } };
    sc.amount_by_header = true;
  }
  // s2285 (release 466 §2): the code on the line below its row, read from a stored PDF only, with its amount column named and no table named
  if (rowCode === "registry_below") {
    if (sc.amount_by_header !== true) return { ok: false, out: { ok: false, refusal: "RULE_KEY_MISSING", detail: "registration amount column" } };
    if (reg.table_heading != null && reg.table_heading !== "") return { ok: false, out: { ok: false, refusal: "RULE_VALUE_INVALID", detail: "registration table heading" } };
    if (String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim() !== "application/pdf") return { ok: false, out: { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED", detail: "registration row code" } };
    sc.row_code = "registry_below";
  }
  // s2234 FeeSchedule-NamedTableAndColumn (release 370 §4, 400 §2): a named table is read only with its amount column named as well
  if (reg.table_heading != null && reg.table_heading !== "") {
    if (typeof reg.table_heading !== "string") return { ok: false, out: { ok: false, refusal: "RULE_VALUE_INVALID", detail: "registration table heading" } };
    if (sc.amount_by_header !== true) return { ok: false, out: { ok: false, refusal: "RULE_KEY_MISSING", detail: "registration amount column" } };
    sc.table_heading = reg.table_heading;
  }
  // QA-1 11:14: a pinned period proof counts only with a defined source and the digest recomputed for this registration, year and period
  const proof = await fee.verifiedPeriodProof(input.period_proof, String(input.identity), sc);
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  let cells: fee.PlacedCell[][] | undefined;
  let rows: string[], headings: string[], place: (l: number) => number, header: (l: number) => string | null, page: (l: number) => number | undefined = () => undefined;
  let tableHeads: { start: number; end: number; head?: number; skipped?: true }[] = [], tableOf: ((l: number) => number | undefined) | undefined;  // release 226 §3: a web table's own header blocks (htmlRows), and a skipped table's header cells (release 230 §2); none for PDF or Markdown
  if (type === "text/markdown") {
    const text = new TextDecoder().decode(bytes);
    const m = markdownRowsAt(text);
    rows = m.rows; headings = text.split(/\r?\n/); place = (l) => m.at[l]; header = (l) => fee.headerAbove(R, rows, l);
    if (!rows.length) return { ok: false, out: { ok: false, refusal: "NO_MATCH", detail: "no table rows" } };
  } else if (type === "text/html") {
    if (!reg.header) return { ok: false, out: { ok: false, refusal: "RULE_KEY_MISSING", detail: "registration header" } };
    let hx: RegExp; try { hx = new RegExp(String(reg.header), "i") } catch { return { ok: false, out: { ok: false, refusal: "RULE_KEY_MISSING", detail: "registration header" } } }
    const text = new TextDecoder().decode(bytes);
    const h = htmlRows(text, hx, !!reg.bare_amounts, { footnote: (Array.isArray(keys["fees.schedule_amount_footnote_patterns"]) ? keys["fees.schedule_amount_footnote_patterns"] as string[] : []).map((x) => new RegExp(x)),
      bare: (Array.isArray(keys["fees.schedule_bare_amount_patterns"]) ? keys["fees.schedule_bare_amount_patterns"] as string[] : []).map((x) => new RegExp(x)),
      barePrefix: String((keys["fees.schedule_bare_amount_prefix"] as string[] | undefined)?.[0] ?? "") });
    if (!h.tablesRead) return { ok: false, out: { ok: false, refusal: "NO_MATCH", detail: "no table with the registration header" } };
    if (reg.bare_amounts && !(keys["fees.schedule_bare_amount_patterns"] as unknown[] | undefined)?.length) return { ok: false, out: { ok: false, refusal: "RULE_KEY_MISSING", key: "fees.schedule_bare_amount_patterns" } };
    rows = h.rows; headings = htmlTextLines(text); place = (l) => h.at[l]; header = (l) => h.header[l] ?? null; tableHeads = [...h.blocks, ...h.others]; tableOf = (l) => h.table[l];
  } else if (type === "application/pdf") {
    if (!ctx.pdf) return { ok: false, out: { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" } };
    if (!(ctx.maxPages >= 1)) return { ok: false, out: { ok: false, refusal: "TRUNCATED", detail: "no page allowance" } };
    const d = await pdfRows(await ctx.pdf(bytes), ctx.maxPages, sc.amount_by_header === true);  // s2308
    // no silent page cap (PC 06:16): a document longer than the allowance is a typed hold, never a signed partial read
    if (d.numPages > ctx.maxPages) return { ok: false, out: { ok: false, refusal: "TRUNCATED", detail: `pages ${d.numPages}, allowance ${ctx.maxPages}` } };
    rows = d.pages.flatMap((p) => p.rows); headings = rows; place = (l) => l; header = (l) => fee.headerAbove(R, rows, l);
    cells = d.pages.flatMap((p) => p.cells);
    const pageOf = d.pages.flatMap((p) => p.rows.map(() => p.page)); page = (l) => pageOf[l];
  } else return { ok: false, out: { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" } };
  return { ok: true, c: { R, sc, proof, rows, headings, place, header, page, tableHeads, ...(tableOf ? { tableOf } : {}), ...(cells ? { cells } : {}) } };
}
async function feeScheduleBlock(req: OpRequest, bytes: Uint8Array, ctx: OpContext): Promise<FeeOut> {
  const got = await feeReadContext(req, bytes, ctx);
  if (!got.ok) return got.out;
  const { R, sc, proof, rows, headings, place, header, page, tableHeads, tableOf, cells } = got.c;
  // QA-1 11:14 scope before conflicts: every candidate row is bound to its own proven heading first; conflicts are decided among the bound rows only
  const named = sc.table_heading !== undefined ? fee.namedTable(R, { rows, headings, place, ...(tableOf ? { tableOf } : {}), tableHeads }, sc) : undefined;  // s2234
  const below = sc.row_code === "registry_below" && cells ? fee.codeBelowRows(R, rows, cells, page, sc.amount_header ?? "") : undefined;  // s2285
  const read = fee.readSchedule(R, rows, headings, sc, true, false, named, below);
  const rowsDigest = await sha256(rows.join("\n"));
  if (!read.ok) return { ok: false, refusal: "NO_MATCH", detail: read.reason + (read.detail ? `:${read.detail}` : ""), rows_digest: rowsDigest };
  const binding = fee.bindRows(R, read.rows, { rows, headings, place, header, tableHeads, ...(cells ? { placed: { cells, page } } : {}) }, sc, proof);
  const resolved = fee.resolveBound(binding.rows);
  const listed = sc.codes ? new Set(sc.codes) : null;
  const bound = { rows: resolved.rows, excluded: [...(below?.excluded ?? []).filter((x) => !listed || listed.has(x.code)), ...binding.excluded] };
  const spans: Span[] = [];
  const unbacked: unknown[] = [];
  const cellOf = (row: number, col: number) => (rows[row] ?? "").split(" | ").map((x) => x.trim()).filter(Boolean)[col];
  const numbersIn = (t: string) => (t.match(/\d[\d,]*(?:\.\d+)?/g) ?? []).map((n) => Number(n.replace(/,/g, "")));
  // s2285: an amount cell printed with spaces between its thousands is that one number
  const spaced = (s: Span) => (s.kind === "cell" && s.text ? numbersIn(s.text.split(" ").join("")) : []);
  const headingIds = new Map<string, string>();
  const out = bound.rows.map((r, i) => {
    // the code and the amount each have their own span: a split block's opener and fee line, or the code cell and the amount cell of one row
    const codeId = `c${i}`, amountId = `a${i}`;
    if (r.blockLine !== undefined) {
      spans.push({ id: codeId, kind: "line", stream: "rows", row: r.blockLine, text: rows[r.blockLine], ...(page(r.blockLine) ? { page: page(r.blockLine) } : {}) });
      spans.push({ id: amountId, kind: "line", stream: "rows", row: r.line, text: rows[r.line], ...(page(r.line) ? { page: page(r.line) } : {}) });
    } else if (r.codeLine !== undefined) {  // s2285: the code's own line below the row, and the amount's cell in the row
      spans.push({ id: codeId, kind: "line", stream: "rows", row: r.codeLine, text: rows[r.codeLine], ...(page(r.codeLine) ? { page: page(r.codeLine) } : {}) });
      spans.push({ id: amountId, kind: "cell", stream: "rows", row: r.line, col: r.feeCol, text: cellOf(r.line, r.feeCol!), ...(page(r.line) ? { page: page(r.line) } : {}) });
    } else {
      spans.push({ id: codeId, kind: "cell", stream: "rows", row: r.line, col: r.codeCol, text: cellOf(r.line, r.codeCol!), ...(page(r.line) ? { page: page(r.line) } : {}) });
      spans.push({ id: amountId, kind: "cell", stream: "rows", row: r.line, col: r.feeCol, text: cellOf(r.line, r.feeCol!), ...(page(r.line) ? { page: page(r.line) } : {}) });
    }
    const codeText = spans[spans.length - 2].text ?? "", amountText = spans[spans.length - 1].text ?? "";
    if (!codeText.includes(r.code) || ![...numbersIn(amountText), ...spaced(spans[spans.length - 1])].includes(r.amount)) unbacked.push({ code: r.code, amount: r.amount, code_span: codeId, span: amountId });
    // the period: printed in the row's own heading, or a separately pinned proof (split blocks print none)
    let headingId: string | null = null;
    if (r.heading) {
      const k = `${r.heading.start}:${r.heading.end}`;
      if (!headingIds.has(k)) { headingIds.set(k, `h${headingIds.size}`); spans.push({ id: headingIds.get(k)!, kind: "line", stream: "headings", row: r.heading.start, text: r.heading.text }); }
      headingId = headingIds.get(k)!;
    }
    return { code: r.code, title: r.title, amount: r.amount, period: read.period, period_source: r.period_source, year: sc.fee_year,
      ...(sc.row_code === "own_code" ? { own_code_prints: fee.codePrints(R, headings, r.code) } : {}),  // s2288: counted here over the whole document (a PDF's rows are its lines), checked by the database
      code_span: codeId, span: amountId, ...(headingId ? { heading_span: headingId } : {}), ...(r.period_source === "pinned" ? { period_proof: proof } : {}) };
  });
  // the year proof: the heading lines it was read from, re-sliced from the heading stream (an audience line printed apart is its own span)
  if (read.year_context) {
    const at = (want: string[]) => { for (let i = 0; i + want.length <= headings.length; i++) if (headings.slice(i, i + want.length).join("\n").trim() === want.join("\n").trim()) return i; return -1 };
    // release 206 §5: a split-block document's year and audience lines are read with their cells joined (split-block.ts normalises " | " and white
    // space); such a line is found on the same normalised form, and its span holds the line as stored, so it re-slices from the heading stream
    const flat = (t: string) => String(t ?? "").replace(/\s*\|\s*/g, " ").replace(/\s+/g, " ").trim();
    const atLine = (want: string) => { const k = at([want]); if (k >= 0) return k; for (let i = 0; i < headings.length; i++) if (flat(headings[i]) === flat(want)) return i; return -1 };
    const lines = read.year_context.split("\n"), whole = at(lines);
    if (whole >= 0) spans.push({ id: "year", kind: "line", stream: "headings", row: whole, text: headings.slice(whole, whole + lines.length).join("\n").trim() });
    else {
      const aud = atLine(lines[0]), head = lines.length === 2 ? atLine(lines[1]) : at(lines.slice(1));
      spans.push({ id: "audience", kind: "line", stream: "headings", row: aud, text: aud >= 0 ? headings[aud].trim() : lines[0] });
      spans.push({ id: "year", kind: "line", stream: "headings", row: head, text: head >= 0 && lines.length === 2 ? headings[head].trim() : lines.slice(1).join("\n") });
      if (aud < 0 || head < 0) unbacked.push({ year_context: read.year_context });
    }
  }
  return { ok: true, rows_digest: rowsDigest, spans, unbacked_values: unbacked,
    result: { rows: out, excluded: bound.excluded.map((x) => ({ code: x.code, row: x.line, reason: x.reason })), rejected: read.rejected.map((x) => ({ row: x.line, text: x.raw })),
      skipped: { ...read.skipped, differing_fees: resolved.differing }, parked: read.parked, year_context: read.year_context, table: read.table, amount_header: read.amount_header ?? (bound.rows.some((r) => r.placed) ? sc.amount_header! : null), period: read.period } };
}

type TermInput = { offering?: string; code?: string; terms?: string[]; start?: string };
/**
 * Operation 2: one course page's own section proves its intake terms against the intake's calendar start (dated, or month only, Rule B).
 * The answer names the offering it was asked for, the code's own line (identity span), the section and each term's row; the day is the start's own
 * day only when a dated row proves it, and null for a month-only proof.
 */
function termDateJoin(req: OpRequest, bytes: Uint8Array): Omit<OpAnswer, "op" | "op_version" | "evidence_sha256" | "rule_digest" | "build" | "request"> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (!type.startsWith("text/")) return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const input = (req.input ?? {}) as TermInput;
  if (!nonEmpty(input.offering)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "offering" };
  const keys = req.rules.keys || {};
  const N = term.names(keys);
  const layout: Record<string, unknown> = { ...term.readerLayout(keys["intakes.course_section_layout"]), date_formats: keys["intakes.date_formats"] };
  const formats = [...((keys["intakes.date_formats"] as string[]) ?? []), ...((layout.month_formats as string[] | undefined) ?? [])];
  const names = term.monthNamesValid(N, formats);
  if (!names.ok) return { ok: false, refusal: "RULE_VALUE_INVALID", key: names.key };
  const start = typeof input.start === "string" ? input.start : null;
  const text = new TextDecoder().decode(bytes);
  const found: { codeLine?: number } = {};
  const p = term.termProof(text, layout, input.code ?? null, Array.isArray(input.terms) ? input.terms.map(String) : null, start, N, found);
  if (p.hold !== null) return { ok: true, spans: [], unbacked_values: [], result: { hold: p.hold, offering: input.offering, rows: [] } };
  const lines = text.split(/\r?\n/).map((x) => x.replace(/^ +| +$/g, ""));
  const sectionRow = lines.indexOf(p.proof.section);
  const spans: Span[] = [{ id: "section", kind: "line", stream: "lines", row: sectionRow, text: p.proof.section }];
  const unbacked: unknown[] = [];
  const codeRow = (found.codeLine ?? 0) - 1;
  spans.push({ id: "code", kind: "line", stream: "lines", row: codeRow, text: lines[codeRow] ?? "" });
  if (lines[codeRow] !== p.proof.code) unbacked.push({ code: p.proof.code, span: "code" });
  const rows = p.proof.rows.map((r, i) => {
    const id = `t${i}`;
    spans.push({ id, kind: "line", stream: "lines", row: r.line - 1, text: r.quote });
    if (lines[r.line - 1] !== r.quote || !r.quote.includes(r.term)) unbacked.push({ term: r.term, span: id });
    return { term: r.term, month: start!.slice(0, 7), day: r.month_only ? null : Number(start!.slice(8, 10)), month_only: !!r.month_only, span: id };
  });
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: null, offering: input.offering, code: p.proof.code, code_span: "code", rows } };
}

type TableInput = { identity?: string; anchor?: string; required_roles?: string[]; label_role?: string; row_labels?: string[]; block_end?: string; peers?: string[] };
/**
 * Operation 3: one table of a stored HTML or Markdown copy, its columns named only by all.table_column_roles. The answer is the chosen table (block-bound
 * by the caller's anchor when given), its header roles and its cells, each with its own span; with row_labels, exactly those rows, each printed once.
 */
function tableOp(req: OpRequest, bytes: Uint8Array): Omit<OpAnswer, "op" | "op_version" | "evidence_sha256" | "rule_digest" | "build" | "request"> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/html" && type !== "text/markdown") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const input = (req.input ?? {}) as TableInput;
  if (!nonEmpty(input.identity)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "identity" };
  const required = Array.isArray(input.required_roles) ? input.required_roles.map(String).filter((x) => x.trim()) : [];
  if (!required.length || new Set(required).size !== required.length) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "required roles" };
  const roles = table.compileRoles(req.rules.keys?.["all.table_column_roles"]);
  if (!roles) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.table_column_roles" };
  const doc = new TextDecoder().decode(bytes);
  const tables = type === "text/html" ? table.htmlTables(doc) : table.markdownTables(doc);
  const lines = type === "text/html" ? table.htmlLines(doc) : doc.split(/\r?\n/);
  const anchor = nonEmpty(input.anchor) ? String(input.anchor) : null;
  const bound = { block_end: nonEmpty(input.block_end) ? String(input.block_end) : null, peers: Array.isArray(input.peers) ? input.peers.map(String) : null };
  // COORD-S1 release 82 §3: an anchored request must carry its block bound (peer headings or a block end); without one it is refused, not guessed
  if (anchor !== null && !bound.block_end && !(bound.peers ?? []).some((x) => x.trim())) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "an anchored table needs peers or block_end" };
  const choice = table.chooseTable(tables, lines, roles, required, anchor, bound);
  if (!choice.ok) return { ok: true, spans: [], unbacked_values: [], result: { hold: choice.hold, ...(choice.detail ? { detail: choice.detail } : {}), candidates: choice.candidates, rows: [] } };
  const t = choice.table;
  const spans: Span[] = [];
  const spanOf = (c: table.Cell, id: string): string => {
    const where = t.kind === "markdown" ? { stream: "lines" as const, row: t.lineOf![c.row], col: c.col } : { stream: "table" as const, table: t.id, row: c.row, col: c.col };
    spans.push({ id, kind: "cell", ...where, text: c.text, ...(c.hidden ? { hidden: true } : {}), ...(c.source ? { source: c.source } : {}) });
    return id;
  };
  let anchorSpan: string | null = null;
  if (anchor !== null) { const i = lines.findIndex((l) => l.replace(/\s+/g, " ").trim() === anchor.replace(/\s+/g, " ").trim()); spans.push({ id: "anchor", kind: "line", stream: "lines", row: i, text: lines[i] }); anchorSpan = "anchor"; }
  const header = t.header.map((c, i) => ({ text: c.text, role: choice.roles[i], span: spanOf(c, `${t.id}.h${i}`) }));
  let data = t.rows;
  if (Array.isArray(input.row_labels) && input.row_labels.length) {
    const col = nonEmpty(input.label_role) ? choice.roles.indexOf(String(input.label_role)) : 0;
    if (col < 0 || choice.roles.filter((r) => r === input.label_role).length > 1) return { ok: true, spans: [], unbacked_values: [], result: { hold: "LABEL_ROLE_NOT_ONE_COLUMN", candidates: choice.candidates, rows: [] } };
    const picked: table.Cell[][] = [];
    for (const label of input.row_labels.map(String)) {
      const hits = t.rows.filter((r) => (r[col]?.text ?? "") === label.replace(/\s+/g, " ").trim());
      if (hits.length !== 1) return { ok: true, spans: [], unbacked_values: [], result: { hold: hits.length ? "ROW_LABEL_NOT_UNIQUE" : "ROW_LABEL_NOT_PRINTED", detail: label, candidates: choice.candidates, rows: [] } };
      picked.push(hits[0]);
    }
    data = picked;
  }
  // QA-1 11:14: a selected row must have the header's width (merged cells already expanded, empty cells kept in place), so each role reads its own
  // column; a short or long row is held before any role is assigned, never shifted onto the next column
  const width = t.header.length;
  const misaligned = data.find((r) => r.length !== width);
  if (misaligned) return { ok: true, spans: [], unbacked_values: [], result: { hold: "ROW_WIDTH_NOT_HEADER_WIDTH", detail: `row ${misaligned[0]?.row ?? "?"}: ${misaligned.length} cells, header ${width}`, candidates: choice.candidates, rows: [] } };
  for (const role of required) {
    if (choice.roles.filter((x) => x === role).length !== 1) return { ok: true, spans: [], unbacked_values: [], result: { hold: "ROLE_NOT_ONE_CELL", detail: role, candidates: choice.candidates, rows: [] } };
  }
  const rows = data.map((r) => r.map((c) => ({ text: c.text, role: choice.roles[c.col] ?? null, span: spanOf(c, `${t.id}.r${c.row}c${c.col}`) })));
  // every span re-slices from a fresh read of the same bytes: a Markdown cell from its own line, an HTML cell from its table grid
  const unbacked: unknown[] = [];
  const again = (t.kind === "markdown" ? table.markdownTables(doc) : table.htmlTables(doc)).find((x) => x.id === t.id);
  const grid = again ? [again.header, ...again.rows] : [];
  for (const s of spans) {
    if (s.id === "anchor") { if (lines[s.row] !== s.text) unbacked.push({ span: s.id }); continue; }
    const r = t.kind === "markdown" ? (again?.lineOf ?? []).indexOf(s.row) : s.row;
    if (r < 0 || grid[r]?.[s.col!]?.text !== s.text) unbacked.push({ span: s.id });
  }
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: null, table: t.id, candidates: choice.candidates, ...(anchorSpan ? { anchor_span: anchorSpan } : {}), header, rows } };
}

// ---- UI-10 order 2: deadlines ----------------------------------------------------------------------------------------------------------------------
type Out = Omit<OpAnswer, "op" | "op_version" | "evidence_sha256" | "rule_digest" | "build" | "request">;
/** The month names and date formats a deadline operation reads with, refused when the names would make a date mean two things (QA-1 06:07). */
function dateRules(keys: Record<string, unknown>, extra: string[] = []): { ok: true; N: term.Names; formats: unknown } | { ok: false; key: string } {
  const N = term.names(keys), formats = keys["intakes.date_formats"];
  const v = term.monthNamesValid(N, [...((formats as string[]) ?? []), ...extra]);
  return v.ok ? { ok: true, N, formats } : { ok: false, key: v.key };
}
const btrimLine = (x: string) => x.replace(/^ +| +$/g, "");
const isYear = (y: unknown) => Number.isInteger(y) && (y as number) >= 1000 && (y as number) <= 9999;

type TermRowInput = { offering?: string; terms?: string[]; year?: number; start?: string };
/**
 * Term-row deadline: one course page's term rows (intakes.term_row_layout) give the closing date for exactly the intake's terms in its year. The answer
 * names its offering; each row it used is a span (the line as printed), with the scope heading and the marker note when the layout uses them.
 */
function termRowDeadline(req: OpRequest, bytes: Uint8Array): Out {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (!type.startsWith("text/")) return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const input = (req.input ?? {}) as TermRowInput;
  if (!nonEmpty(input.offering)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "offering" };
  const keys = req.rules.keys || {};
  const list = keys["intakes.term_row_layout"];
  const problem = termRow.layoutProblem(list);
  if (problem) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "intakes.term_row_layout", detail: problem };
  const dr = dateRules(keys);
  if (!dr.ok) return { ok: false, refusal: "RULE_VALUE_INVALID", key: dr.key };
  const terms = Array.isArray(input.terms) ? input.terms.map(String) : [];
  const start = typeof input.start === "string" && term.gregorian(input.start) ? input.start : null;
  const year = isYear(input.year) ? Number(input.year) : null;
  const held = (hold: string, extra: Record<string, unknown> = {}): Out => ({ ok: true, spans: [], unbacked_values: [], result: { hold, offering: input.offering, rows: [], ...extra } });
  if (!terms.length || !termRow.labelSupported(list, terms)) return held("term_label_unsupported");
  const text = new TextDecoder().decode(bytes);
  const read = termRow.readRows(text, list, dr.formats, year);
  const sel = termRow.selectRows(read, list, dr.formats, terms, start, dr.N);
  if (sel.hold !== null) return held(sel.hold, sel.quote ? { quote: sel.quote } : {});
  const orig = text.split(/\r?\n/).map(btrimLine), spans: Span[] = [], unbacked: unknown[] = [];
  const line = (id: string, n: number) => spans.push({ id, kind: "line", stream: "lines", row: n - 1, text: orig[n - 1] ?? "" });
  if (read.hold === null && read.scopeLine) line("scope", read.scopeLine);
  const L = termRow.termRowLayout(list);
  const marked = sel.rows.some((r) => L.marker != null && r.close.endsWith(L.marker));
  if (marked && read.hold === null && read.noteLine) line("marker_note", read.noteLine);
  const rows = sel.rows.map((r, i) => {
    const id = `t${i}`;
    line(id, r.line);
    const printed = (orig[r.line - 1] ?? "").replace(/[ \t\n\r\f\v]+/g, " ");
    if (printed !== r.quote || !r.quote.toLowerCase().includes(r.term.toLowerCase()) || !r.quote.includes(r.close)) unbacked.push({ term: r.term, span: id });
    // every value the row template captured, as printed ({year}, {start} and {note} when the template names them)
    return { term: r.term, close: r.close, deadline: r.deadline, ...(r.year !== undefined ? { year: r.year } : {}), ...(r.start !== undefined ? { start: r.start } : {}), ...(r.note !== undefined ? { note: r.note } : {}), span: id };
  });
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: null, offering: input.offering, deadline: sel.deadline, start_source: sel.start_source, rows } };
}

type CentralInput = { year?: number; offering?: string; terms?: string[]; start?: string };
/**
 * Central deadline join: the central key-dates page (intakes.central_term_layout) dates its terms for the year; with an intake's terms and start, the one
 * closing date it gives for them. Each dated term points to its heading (or audience row), closing-date and start lines.
 */
function centralDeadlineJoin(req: OpRequest, bytes: Uint8Array): Out {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (!type.startsWith("text/")) return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const input = (req.input ?? {}) as CentralInput;
  if (!isYear(input.year)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "year" };
  const keys = req.rules.keys || {};
  const dr = dateRules(keys);
  if (!dr.ok) return { ok: false, refusal: "RULE_VALUE_INVALID", key: dr.key };
  const layout = central.layoutOf(keys["intakes.central_term_layout"], dr.formats);
  const text = new TextDecoder().decode(bytes);
  const dated = central.centralDates(text, layout, Number(input.year), dr.N);
  const orig = text.split(/\r?\n/).map(btrimLine), spans: Span[] = [], unbacked: unknown[] = [];
  const out = dated.map((d, i) => {
    const ids = { heading: `c${i}h`, deadline: `c${i}d`, start: `c${i}s` };
    for (const [k, id] of Object.entries(ids)) {
      const n = d.lines[k as keyof typeof d.lines];
      spans.push({ id, kind: "line", stream: "lines", row: n - 1, text: orig[n - 1] ?? "" });
      if (!n || !d.quote.includes(orig[n - 1] ?? "\u0000")) unbacked.push({ term: d.term, span: id });
    }
    return { term: d.term, start_date: d.start_date, deadline: d.deadline, quote: d.quote, spans: ids };
  });
  const result: Record<string, unknown> = { hold: dated.length ? null : "no_dated_terms", year: Number(input.year), dated: out };
  if (input.offering !== undefined) {
    if (!nonEmpty(input.offering)) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "offering" };
    const parts = Array.isArray(input.terms) ? input.terms.map(String) : [];
    const start = typeof input.start === "string" && term.gregorian(input.start) ? input.start : null;
    if (!parts.length || start === null) return { ok: false, refusal: "REQUEST_IDENTITY_MISSING", detail: "terms and start" };
    const j = central.joinIntake(dated, parts, start);
    result.join = j.hold === null
      ? { hold: null, offering: input.offering, deadline: j.deadline, terms: j.rows.map((r) => r.term), from: j.rows.map((r) => out[dated.indexOf(r)].spans) }
      : { hold: j.hold, offering: input.offering, matched: j.matched, deadlines: j.deadlines };
  }
  return { ok: true, spans, unbacked_values: unbacked, result };
}

// ---- UI-10 order 3: official course link identity (op-official-link.ts answers it whole) ----------------------------------------------------------
// COORD-S1 UI-25 §1: a PDF copy is read through the container's positioned pages (op 5's context), every other copy as before
async function officialLinkIdentity(req: OpRequest, bytes: Uint8Array, ctx: OpContext): Promise<Out> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type === "application/pdf") return (await link.answerPdf(req, bytes, { maxPages: ctx.maxPages, pdfPositioned: ctx.pdfPositioned })) as Out;
  return link.answer(req, bytes) as Out;
}
