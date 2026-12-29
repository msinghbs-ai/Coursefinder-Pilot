// Untether-Core C1 operation 5: PDF cell grid (UNTETHER-01 phase 3; COORD-S1 UI-21 order 4, UI-24 §1 option A; C1 spec §5 PG1 to PG5; AER v2
// PDF_TABLE, Charter §1; ruled-cells-v1). Proven structure only: the ruled tables of one stored PDF, read in the container with the image's own prover
// (pdf.ts through op-pdf.ts): pdfTableCells runs pdfTables' proof once and gives every proven cell with its text, row, column and ruled box.
//   - Pages: the stored PDF's positioned pages, extracted by the container's own pdfPages (the caller hands them in), never past the page allowance
//     (the setting entry.pdf_max_pages, sent by the caller; G2). A longer document is a typed hold (TRUNCATED, with the pages read), never a signed
//     partial read (PC 06:16, as op 1). A page with no text layer is held for itself (NO_MATCH); no OCR is run (PG5).
//   - The read is today's container read (server.ts pdfTablesScoped, the s1253 retry): the whole document first; when it is not proven, the pages the
//     scope rule selects; when that is still not proven, the same pages with their running footer clipped (clipRunningFooter, generic, PG2).
//     The scope rule is configuration (all.pdf_page_scope_patterns, PostgreSQL patterns read with pgRegex, case ignored): a run starts at a page whose
//     top lines one pattern matches and that draws a table (horizontal and vertical rules), and continues over the next pages while each draws a table.
//     Without the key the document is read whole only.
//   - A table continued on the next page keeps its columns (pdfTables keeps the header when the next page's table has the same width, or prints the
//     same header again; PG3): the table says it is continued.
//   - Column names by position (a pdf_rows mapping's header_columns, v7.2 PR-A A3) come in the request's input as the mapping holds them.
//   - Header roles, when the field gives all.table_column_roles (op 3's map), name each header cell's role; a cell two roles match is AMBIGUOUS.
// A document the prover holds (a crossed column edge or row rule, columns without rules) gives NO_MATCH with the prover's reason: a partial table is
// never given. Values are the cells as proven; nothing is converted or inferred here. No word, pattern or name of any university is written here.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { clipRunningFooter, PDF_METHOD, pdfTableCells, type PdfCellResult, type PdfPage } from "./op-pdf.ts";
import { pgRegex } from "./op-pg-regex.ts";
import { compileRoles, FIELDS as TABLE_FIELDS } from "./op-table.ts";

export const OP = "pdf_cell_grid";
export const OP_VERSION = 1;
export const FIELDS = TABLE_FIELDS;
export const KEYS: KeySpec[] = [
  { key: "all.pdf_page_scope_patterns", kind: "pattern_list", required: false },  // NEW (C1 spec §11): a page that starts the tables' pages
  { key: "all.table_column_roles", kind: "map", required: false },               // op 3's header role map (release 57)
];
/** The container's PDF extraction (server.ts: unpdf getDocumentProxy and pdf.ts pdfPages), bounded by the page allowance. */
export type PdfPositioned = (bytes: Uint8Array, maxPages: number) => Promise<{ numPages: number; pages: PdfPage[] }>;
export type GridContext = { maxPages: number; pdfPositioned?: PdfPositioned };

const TOP_LINES = 6;  // fixed: the lines a page's title is printed in (as the s1253 scope reads a page's top)
// a page's text lines from the top: items on one baseline joined left to right (generic layout only)
function topLines(pg: PdfPage): string[] {
  const rows = new Map<number, { x: number; s: string }[]>();
  for (const it of pg.items) { const k = Math.round(it.y / 3); if (!rows.has(k)) rows.set(k, []); rows.get(k)!.push({ x: it.x, s: it.s }) }  // fixed: one baseline
  return [...rows.keys()].sort((a, b) => b - a).slice(0, TOP_LINES).map((k) => rows.get(k)!.sort((a, b) => a.x - b.x).map((i) => i.s).join(" ").replace(/\s+/g, " ").trim());
}
const drawsTable = (pg: PdfPage) => pg.rules.some((r) => r.o === "h") && pg.rules.some((r) => r.o === "v");
/** The values of all.pdf_page_scope_patterns as patterns, or null when one does not translate exactly. */
export function scopeRules(values: unknown): RegExp[] | null {
  const out: RegExp[] = [];
  for (const p of Array.isArray(values) ? values : []) { const rx = pgRegex(String(p), true, false); if (!rx) return null; out.push(rx); }
  return out;
}
/** The pages the scope rule selects: runs that start at a page a pattern matches in its top lines and that draws a table, while each next page draws one. */
export function scopePages(pages: PdfPage[], scope: RegExp[]): number[] {
  const out: number[] = []; let open = false;
  for (const pg of pages) {
    const starts = drawsTable(pg) && topLines(pg).some((l) => scope.some((rx) => rx.test(l)));
    open = starts || (open && drawsTable(pg));
    if (open) out.push(pg.p);
  }
  return out;
}

type Out = Record<string, unknown>;
export async function answer(req: OpRequest, bytes: Uint8Array, ctx: GridContext): Promise<Out> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "application/pdf" || !ctx.pdfPositioned) return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const keys = req.rules.keys || {};
  const scope = scopeRules(keys["all.pdf_page_scope_patterns"]);
  if (!scope) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.pdf_page_scope_patterns", detail: "a pattern that does not translate exactly" };
  const roles = keys["all.table_column_roles"] === undefined ? null : compileRoles(keys["all.table_column_roles"]);
  if (keys["all.table_column_roles"] !== undefined && !roles) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.table_column_roles" };
  const input = (req.input ?? {}) as { header_columns?: unknown };
  if (input.header_columns !== undefined && !(Array.isArray(input.header_columns) && input.header_columns.every((c) => typeof c === "string"))) return { ok: false, refusal: "RULE_VALUE_INVALID", detail: "header_columns" };
  const columns = (input.header_columns as string[] | undefined) ?? [];
  if (!(ctx.maxPages >= 1)) return { ok: false, refusal: "TRUNCATED", detail: "no page allowance" };
  let doc: { numPages: number; pages: PdfPage[] };
  try { doc = await ctx.pdfPositioned(bytes, ctx.maxPages) } catch { return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED", detail: "not a readable PDF" } }
  // PG4: pages past the allowance are not read; a longer document is a typed hold that says how many pages were read
  if (doc.numPages > ctx.maxPages) return { ok: false, refusal: "TRUNCATED", detail: `pages ${doc.numPages}, allowance ${ctx.maxPages}, read ${doc.pages.length}` };
  // PG5: a page with no text layer is held for itself; no OCR
  const noText = doc.pages.filter((pg) => !pg.items.some((it) => String(it.s || "").trim())).map((pg) => pg.p);
  // the container's read: whole; then the scoped pages; then the scoped pages with the running footer clipped (server.ts pdfTablesScoped)
  let pages = doc.pages, read: PdfCellResult = pdfTableCells(pages, { columns }), how = "whole";
  if (read.status !== "ok" && scope.length) {
    const sel = scopePages(doc.pages, scope);
    if (sel.length && sel.length < doc.pages.length) {
      let sp = doc.pages.filter((pg) => sel.includes(pg.p)), st = pdfTableCells(sp, { columns }), sh = "scoped";
      if (st.status !== "ok") { const cp = clipRunningFooter(sp); if (cp !== sp) { sp = cp; st = pdfTableCells(sp, { columns }); sh = "scoped, footer clipped" } }
      if (st.status === "ok") { pages = sp; read = st; how = sh }
    }
  }
  if (read.status !== "ok") return { ok: false, refusal: "NO_MATCH", detail: `${read.status}: ${read.reason}`.slice(0, 300), ...(noText.length ? { no_text_pages: noText } : {}) };
  const spans: Span[] = [], refusals: unknown[] = [];
  const byPage = new Map<number, unknown[]>();
  read.tables.forEach((t, i) => {
    const id = `t${i}`;
    const cells = t.cells.map((c) => {
      const sid = `${id}.r${c.row}.c${c.col}`;
      spans.push({ id: sid, kind: "cell", stream: "table", page: t.page, table: id, row: c.row, col: c.col, bbox: c.bbox, text: c.text });
      return { text: c.text, row: c.row, col: c.col, bbox: c.bbox, role: c.role, span: sid };
    });
    const header = t.header.map((h, col) => {
      const hit = roles ? [...new Set(roles.filter((r) => r.pattern.test(h)).map((r) => r.role))] : [];
      if (hit.length > 1) refusals.push({ reason: "AMBIGUOUS", table: id, col, roles: hit });
      const own = cells.find((c) => c.role === "header" && c.col === col);
      return { text: h, role: hit.length === 1 ? hit[0] : null, ...(own ? { span: own.span } : {}) };
    });
    if (!byPage.has(t.page)) byPage.set(t.page, []);
    byPage.get(t.page)!.push({ id, header, continued: t.continued, columns: t.columns, cells });
  });
  const out = pages.map((pg) => ({ n: pg.p, tables: byPage.get(pg.p) ?? [], ...(noText.includes(pg.p) ? { hold: "NO_MATCH" } : {}) }));
  return { ok: true, result: { method: PDF_METHOD, read: how, doc_pages: doc.numPages, read_pages: doc.pages.length, pages: out, refusals,
    ...(read.reason ? { reason: read.reason } : {}) }, spans, unbacked_values: [] };
}
