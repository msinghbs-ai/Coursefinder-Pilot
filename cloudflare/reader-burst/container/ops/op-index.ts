// Untether-Core C1: the container's read operations (route /ops-v1). One fixed set of generic operations, each chosen by name and parameterised only
// by reader rule keys; each answer is typed, names the evidence, rules and build it was read under, and points every value to its source span.
// The gateway signs the answer (ops/contract.ts sign) with its own key; the container holds no key, fetches nothing and writes nothing.
import { admitBytes, type OpRequest, type Refusal, type Span } from "./op-contract.ts";
import * as fee from "./op-fee-schedule-block.ts";
import * as term from "./op-term-date-join.ts";
import { htmlRows, htmlTextLines, markdownRows, pdfRows } from "./op-rows.ts";

export type OpContext = { build: string; maxBytes: number; maxPages: number;
  // deno-lint-ignore no-explicit-any
  pdf?: (bytes: Uint8Array) => Promise<any> };
export type OpAnswer = { ok: boolean; op: string; op_version: number; evidence_sha256: string; rule_digest: string; build: string;
  refusal?: Refusal; detail?: string; key?: string; rows_digest?: string; result?: unknown; spans?: Span[]; unbacked_values?: unknown[] };

/** The operations this build answers, with the rule keys each reads (the closed key set S1-Build registers). */
export const OPERATIONS: Record<string, { version: number; keys: typeof fee.KEYS }> = { [fee.OP]: { version: fee.OP_VERSION, keys: fee.KEYS },
  [term.OP]: { version: term.OP_VERSION, keys: term.KEYS } };

const sha256 = async (s: string) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))].map((x) => x.toString(16).padStart(2, "0")).join("");
function decode(ev: OpRequest["evidence"]): Uint8Array | null {
  if (typeof ev?.text === "string") return new TextEncoder().encode(ev.text);
  if (typeof ev?.bytes_b64 === "string") { try { return Uint8Array.from(atob(ev.bytes_b64), (c) => c.charCodeAt(0)) } catch { return null } }
  return null;
}

export async function runOp(req: OpRequest, ctx: OpContext): Promise<OpAnswer> {
  const base = { op: String(req?.op || ""), op_version: Number(req?.op_version || 0), evidence_sha256: String(req?.evidence?.sha256 || ""),
    rule_digest: String(req?.rule_digest || ""), build: ctx.build };
  const refuse = (refusal: Refusal, extra: Record<string, unknown> = {}): OpAnswer => ({ ok: false, ...base, refusal, ...extra });
  const def = OPERATIONS[base.op];
  if (!def || def.version !== base.op_version) return refuse("RULE_KEY_UNKNOWN", { detail: "operation" });
  const bytes = decode(req.evidence);
  if (!bytes) return refuse("CONTENT_TYPE_UNSUPPORTED");
  const admitted = await admitBytes(req, def.keys, bytes, ctx.maxBytes);
  if (!admitted.ok) return refuse(admitted.reason, admitted.key ? { key: admitted.key } : {});
  if (base.op === fee.OP) return { ...base, ...(await feeScheduleBlock(req, bytes, ctx)) };
  if (base.op === term.OP) return { ...base, ...termDateJoin(req, bytes) };
  return refuse("RULE_KEY_UNKNOWN", { detail: "operation" });
}

type Reg = { fee_year: number; fee_period?: string; codes?: string[]; amount_header?: string; header?: string; bare_amounts?: boolean };
async function feeScheduleBlock(req: OpRequest, bytes: Uint8Array, ctx: OpContext): Promise<Omit<OpAnswer, "op" | "op_version" | "evidence_sha256" | "rule_digest" | "build">> {
  const keys = req.rules.keys || {};
  const R = fee.compileRules(keys);
  const reg = (req.input?.schedule ?? {}) as Reg;
  const sc: fee.Schedule = { fee_year: Number(reg.fee_year), ...(reg.fee_period ? { fee_period: String(reg.fee_period) } : {}),
    ...(Array.isArray(reg.codes) ? { codes: reg.codes.map(String) } : {}), ...(reg.amount_header ? { amount_header: String(reg.amount_header) } : {}) };
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  let rows: string[], headings: string[];
  if (type === "text/markdown") {
    const text = new TextDecoder().decode(bytes);
    rows = markdownRows(text); headings = text.split(/\r?\n/);
    if (!rows.length) return { ok: false, refusal: "NO_MATCH", detail: "no table rows" };
  } else if (type === "text/html") {
    if (!reg.header) return { ok: false, refusal: "RULE_KEY_MISSING", detail: "registration header" };
    let header: RegExp; try { header = new RegExp(String(reg.header), "i") } catch { return { ok: false, refusal: "RULE_KEY_MISSING", detail: "registration header" } }
    const text = new TextDecoder().decode(bytes);
    const h = htmlRows(text, header, !!reg.bare_amounts, { footnote: (Array.isArray(keys["fees.schedule_amount_footnote_patterns"]) ? keys["fees.schedule_amount_footnote_patterns"] as string[] : []).map((x) => new RegExp(x)),
      bare: (Array.isArray(keys["fees.schedule_bare_amount_patterns"]) ? keys["fees.schedule_bare_amount_patterns"] as string[] : []).map((x) => new RegExp(x)),
      barePrefix: String((keys["fees.schedule_bare_amount_prefix"] as string[] | undefined)?.[0] ?? "") });
    if (!h.tablesRead) return { ok: false, refusal: "NO_MATCH", detail: "no table with the registration header" };
    if (reg.bare_amounts && !(keys["fees.schedule_bare_amount_patterns"] as unknown[] | undefined)?.length) return { ok: false, refusal: "RULE_KEY_MISSING", key: "fees.schedule_bare_amount_patterns" };
    rows = h.rows; headings = htmlTextLines(text);
  } else if (type === "application/pdf") {
    if (!ctx.pdf) return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
    const d = await pdfRows(await ctx.pdf(bytes), ctx.maxPages);
    rows = d.pages.flatMap((p) => p.rows); headings = rows;
  } else return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const read = fee.readSchedule(R, rows, headings, sc, true);
  const rowsDigest = await sha256(rows.join("\n"));
  if (!read.ok) return { ok: false, refusal: "NO_MATCH", detail: read.reason + (read.detail ? `:${read.detail}` : ""), rows_digest: rowsDigest };
  const spans: Span[] = [];
  const unbacked: unknown[] = [];
  const out = read.rows.map((r, i) => {
    const id = `r${i}`;
    spans.push({ id, kind: "line", stream: "rows", row: r.line, text: rows[r.line] ?? r.raw });
    // every value is printed in its own span: the code, and the amount as one of the span's numbers
    const text = rows[r.line] ?? "";
    const numbers = (text.match(/\d[\d,]*(?:\.\d+)?/g) ?? []).map((n) => Number(n.replace(/,/g, "")));
    if (!r.block && (!text.includes(r.code) || !numbers.includes(r.amount))) unbacked.push({ code: r.code, amount: r.amount, span: id });
    return { code: r.code, title: r.title, amount: r.amount, period: read.period, year: sc.fee_year, span: id };
  });
  // the year proof: the heading lines it was read from, re-sliced from the heading stream (an audience line printed apart is its own span)
  if (read.year_context) {
    const at = (want: string[]) => { for (let i = 0; i + want.length <= headings.length; i++) if (headings.slice(i, i + want.length).join("\n").trim() === want.join("\n").trim()) return i; return -1 };
    const lines = read.year_context.split("\n"), whole = at(lines);
    if (whole >= 0) spans.push({ id: "year", kind: "line", stream: "headings", row: whole, text: headings.slice(whole, whole + lines.length).join("\n").trim() });
    else {
      const aud = at([lines[0]]), head = at(lines.slice(1));
      spans.push({ id: "audience", kind: "line", stream: "headings", row: aud, text: lines[0] });
      spans.push({ id: "year", kind: "line", stream: "headings", row: head, text: lines.slice(1).join("\n") });
      if (aud < 0 || head < 0) unbacked.push({ year_context: read.year_context });
    }
  }
  return { ok: true, rows_digest: rowsDigest, spans, unbacked_values: unbacked,
    result: { rows: out, rejected: read.rejected.map((x) => ({ row: x.line, text: x.raw })), skipped: read.skipped, parked: read.parked,
      year_context: read.year_context, table: read.table, amount_header: read.amount_header ?? null, period: read.period } };
}

type TermInput = { code?: string; terms?: string[]; start?: string };
/** Operation 2: one course page's own section proves its intake terms against the intake's calendar start (dated, or month only). */
function termDateJoin(req: OpRequest, bytes: Uint8Array): Omit<OpAnswer, "op" | "op_version" | "evidence_sha256" | "rule_digest" | "build"> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (!type.startsWith("text/")) return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const keys = req.rules.keys || {};
  const N = term.names(keys);
  if (N.months.length !== 12) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.month_names" };  // fixed: a year has twelve months
  if (N.short.length !== 12) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.month_abbreviations" };
  const input = (req.input ?? {}) as TermInput;
  const start = typeof input.start === "string" && /^\d{4}-\d{2}-\d{2}$/.test(input.start) ? input.start : null;
  const layout = { ...term.readerLayout(keys["intakes.course_section_layout"]), date_formats: keys["intakes.date_formats"] };
  const text = new TextDecoder().decode(bytes);
  const p = term.termProof(text, layout, input.code ?? null, Array.isArray(input.terms) ? input.terms.map(String) : null, start, N);
  if (p.hold !== null) return { ok: true, spans: [], unbacked_values: [], result: { hold: p.hold, rows: [] } };
  const lines = text.split(/\r?\n/).map((x) => x.replace(/^ +| +$/g, ""));
  const sectionRow = lines.indexOf(p.proof.section);
  const spans: Span[] = [{ id: "section", kind: "line", stream: "lines", row: sectionRow, text: p.proof.section }];
  const unbacked: unknown[] = [];
  const rows = p.proof.rows.map((r, i) => {
    const id = `t${i}`;
    spans.push({ id, kind: "line", stream: "lines", row: r.line - 1, text: r.quote });
    if (lines[r.line - 1] !== r.quote || !r.quote.includes(r.term)) unbacked.push({ term: r.term, span: id });
    return { term: r.term, month: start!.slice(0, 7), day: r.month_only ? null : Number(start!.slice(8, 10)), month_only: !!r.month_only, span: id };
  });
  return { ok: true, spans, unbacked_values: unbacked, result: { hold: null, code: p.proof.code, rows } };
}
