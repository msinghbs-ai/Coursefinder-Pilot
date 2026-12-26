// Untether-Equivalence (UNTETHER-01 phase 4; COORD-S1 release 153, option (a)): the fee-schedule block harness on the phase 4 set's third component.
// Started by scripts/untether/equivalence.mjs under the runner's own Deno (its version is pinned in the fee manifest, global.deno). It takes, on
// standard input, the cases the runner selected by rule (each cohort registration's newest own-host stored copy at or before the cutoff that
// brain_fee_schedule_work pairs with it) with their checked stored bytes, the registration as svc_fee_schedule_registrations_v1 hands it over, and the
// rule keys (live or drafted) the runner read and pinned. It has no network and no database: run with --allow-read and --allow-write to one temporary
// folder only (today's reader is cut there before its server); it writes nothing else, captures nothing and spends nothing.
//
//   deno run --no-prompt --no-lock --node-modules-dir=none --allow-read --allow-write=<tmp> cloudflare/reader-burst/test/c1/pinned-fee-offline.ts <tmp> < cases.json | grep '^FEE-LEDGER'
//
// Each case is decided as the 36-pair history harness (pinned-fee-compare.ts) decides a pair: today's fee-schedule-etl reading and the operation's own
// answer on the same bytes (PDF rows read by both and required equal), qualified by fee-compare.mjs qualifyAnswer. A copy whose bytes are not the signed
// ones, a format today's parser does not read (HTML, PDF or Markdown; a JSON copy is not one of them unless its registration says html), a truncated
// document or differing PDF rows is a fault row for that case, never skipped and never read in part.
import { getDocumentProxy } from "npm:unpdf@0.12.1";
// @ts-ignore: plain module
import { baselineRead, diff, opRead, qualifyAnswer, SHARED_READERS } from "./fee-compare.mjs";

/** The extractor this harness reads PDF rows with (the import above), named in the runner's Deno digest. */
export const UNPDF = "0.12.1";
export const BASELINE_READER = "fee-schedule-etl (cut before Deno.serve)";

const tmpDir = Deno.args[0];
if (!tmpDir) { console.error(JSON.stringify({ harness: "NOT_RUN", reason: "the temporary folder is required" })); Deno.exit(2); }
// deno-lint-ignore no-explicit-any
const input: { max_pages: number; cases: Record<string, any>[] } = JSON.parse(new TextDecoder().decode(await new Response(Deno.stdin.readable).arrayBuffer()));
const MAX_PAGES = Number(input.max_pages);
if (!Number.isInteger(MAX_PAGES) || MAX_PAGES < 1) { console.error(JSON.stringify({ harness: "NOT_RUN", reason: "max_pages is required" })); Deno.exit(2); }

// the operations in the image's own layout (container/Dockerfile): the op sources and the shared coverage-sweep readers they import side by side
const reader = tmpDir + "/reader/";
await Deno.mkdir(reader, { recursive: true });
const opsDir = new URL("../../container/ops/", import.meta.url).pathname, sweep = new URL("../../../../supabase/functions/coverage-sweep/", import.meta.url).pathname;
for await (const f of Deno.readDir(opsDir)) if (f.isFile && f.name.endsWith(".ts")) await Deno.copyFile(opsDir + f.name, reader + f.name);
for (const f of SHARED_READERS as string[]) await Deno.copyFile(sweep + f, reader + f);
const { runOp, feeReadContext } = await import("file://" + reader + "op-index.ts");
const { feeScheduleInput } = await import("file://" + reader + "op-request.ts");
const { canonicalJson, sha256Hex } = await import("file://" + reader + "op-contract.ts");
const fee = await import("file://" + reader + "op-fee-schedule-block.ts");
const rows = await import("file://" + reader + "op-rows.ts");

// today's reader, cut before its server (nothing it serves is started); its imports are the real ones
const dir = new URL("../../../../supabase/functions/fee-schedule-etl/", import.meta.url).pathname;
let src = await Deno.readTextFile(dir + "index.ts");
// the edge runtime's type declaration (an import "jsr:…" line) is dropped, as fee-compare.mjs loadBaseline drops it: it declares types only
src = src.slice(0, src.indexOf("Deno.serve(")).replace(/^import "jsr:[^"]*";\s*$/m, "").replace(/from "\.\/([^"]+)"/g, (_, f) => `from "${dir}${f}"`).replace(/from "\.\.\/coverage-sweep\//g, `from "${dir}../coverage-sweep/`);
src += `\nexport { parseRows, htmlTextLines, pdfRows };\nexport { htmlRows } from "${dir}html-rows.ts";\nexport { markdownRows } from "${dir}md-rows.ts";\n` +
  `export { scheduleHeaderPrinted } from "${dir}header.ts";\nexport { splitBlockRead, splitBlockConfigured } from "${dir}split-block.ts";\n`;
const tmp = await Deno.makeTempFile({ dir: tmpDir, suffix: ".ts" });
await Deno.writeTextFile(tmp, src);
const B = await import("file://" + tmp);

// each ledger row is one line marked FEE-LEDGER and a tab (the runner reads only these lines: the PDF reader prints its own warnings to stdout)
const row = (r: Record<string, unknown>) => console.log("FEE-LEDGER\t" + JSON.stringify(r));
const fromB64 = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const b64 = (b: Uint8Array) => { let s = ""; for (let i = 0; i < b.length; i += 0x8000) s += String.fromCharCode(...b.subarray(i, i + 0x8000)); return btoa(s); };
const fault = (c: Record<string, unknown>, refusal: string, detail: string | null = null) =>
  row({ key: c.key, evidence_id: c.evidence_id, registration: c.registration, fault: refusal, detail });

// Release 212 §3 and §4: why each row today kept is not in the operation's answer, walked on the same rows, headings and header rows the operation reads
// (feeReadContext, nearestHeading: the operation's own code, so the walk cannot drift from bindRows). Per excluded row: its typed reason, its row (line
// counted from 1 in the row stream), the boundary line that stopped the walk (OTHER_YEAR, TABLE_END, OTHER_AUDIENCE, OTHER_PERIOD: its line counted
// from 1 in the heading stream and its text), the header row above it and the row's cell count, amount cells and amount column. Per code today kept with
// no exclusion: the stage that dropped it. Strings at most 200 characters (release 206 §2). Diagnostics only: nothing here decides a class.
const BOUNDARY_REASONS = ["OTHER_YEAR", "TABLE_END", "OTHER_AUDIENCE", "OTHER_PERIOD"];  // fixed: the boundary kinds bindRows can return
const cut = (x: unknown) => (x == null ? null : String(x).replace(/\s+/g, " ").trim().slice(0, 200));  // fixed: release 206 §2 quote length
// deno-lint-ignore no-explicit-any
async function explainRows(req: any, ctx: any, ans: any, today: any) {
  const got = await feeReadContext(req, fromB64(req.evidence.bytes_b64), ctx);
  if (!got.ok) return { proven_windows: null, explain: [] };
  const { R, sc, proof, rows: rs, headings, place, header, tableHeads } = got.c;
  const P = { rows: rs, headings, place, header, tableHeads };
  const windows = fee.provenWindows(R, headings, sc, tableHeads);
  const read = fee.readSchedule(R, rs, headings, sc, true, false);
  if (!read.ok) return { proven_windows: windows.length, explain: [] };
  // PROBE (release 235 §2 with S1-Acceptance 26 Dec 10:55): shapes (a) and (b) on the operation's own streams; codes and line numbers only, no page text
  try {
    const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
    // deno-lint-ignore no-explicit-any
    const readRows = read.rows as any[];
    // deno-lint-ignore no-explicit-any
    const keptCodes = new Set(((ans?.result?.rows ?? []) as any[]).map((r) => r.code));
    const cellOwner = new Map<string, string[]>();
    for (const r of readRows) for (const cl of String(r.raw).split(" | ").map(flat).filter(Boolean)) cellOwner.set(cl, [...(cellOwner.get(cl) ?? []), r.code]);
    headings.forEach((line: string, i: number) => {
      if (fee.isRow(R, line)) return;
      const kind = fee.boundary(R, line, sc);
      const owners = cellOwner.get(flat(line));
      if (kind && owners) console.error(`SHAPE_A ${req.evidence.evidence_id} heading_line=${i + 1} kind=${kind} cell_of=${[...new Set(owners)].join(",")} kept=${[...new Set(owners)].filter((c) => keptCodes.has(c)).join(",") || "-"}`);
    });
    for (let k = 0; k + 2 < rs.length; k++) {
      const h = rs[k], m = rs[k + 1], c = rs[k + 2];
      if (fee.isRow(R, h) || h.split(" | ").length < 4) continue;
      if (!(fee.amountLine(R, m) && fee.codesIn(R, m).length === 0)) continue;
      const codes = fee.codesIn(R, c);
      if (!codes.length) continue;
      console.error(`SHAPE_B ${req.evidence.evidence_id} header_row=${k + 1} cells=${h.split(" | ").length} course_row=${k + 3} codes=${codes.join(",")} kept=${codes.filter((x: string) => keptCodes.has(x)).join(",") || "-"}`);
    }
    console.error(`SHAPES_SCANNED ${req.evidence.evidence_id} headings=${headings.length} rows=${rs.length} read_rows=${readRows.length} kept=${keptCodes.size}`);
  } catch (e) { console.error(`SHAPES_ERROR ${req.evidence.evidence_id} ${String((e as Error).message).slice(0, 120)}`); }
  // deno-lint-ignore no-explicit-any
  const cand = (code: string, line: number) => read.rows.find((r: any) => r.code === code && r.line === line);
  // deno-lint-ignore no-explicit-any
  const explain: Record<string, unknown>[] = ((ans?.result?.excluded ?? []) as any[]).filter((x) => Number.isInteger(x.row)).map((x) => {
    // the answer names an excluded row by `row` (its line in the row stream, bindRows' `line`)
    const at = Number(x.row), near = BOUNDARY_REASONS.includes(x.reason) ? fee.nearestHeading(R, P, windows, sc, at) : null, c = cand(x.code, at);
    return { code: x.code, reason: x.reason, row_line: at + 1, row_text: cut(rs[at]),
      ...(near && near.at !== null ? { boundary_line: near.at + 1, boundary_text: cut(headings[near.at]) } : {}),
      header_row: cut(header(at)), cell_count: c?.cellCount ?? null, amount_cells: c?.amountCells ?? null, fee_at: c?.feeAt ?? null };
  });
  // deno-lint-ignore no-explicit-any
  const kept = new Set(((ans?.result?.rows ?? []) as any[]).map((r) => r.code)), told = new Set(explain.map((x) => x.code));
  // deno-lint-ignore no-explicit-any
  const lost = ((today?.ok && Array.isArray(today.rows) ? today.rows : []) as any[]).filter((r) => !kept.has(r.code) && !told.has(r.code));
  if (lost.length) {
    const differing = new Set(fee.resolveBound(fee.bindRows(R, read.rows, P, sc, proof).rows).differing);
    // deno-lint-ignore no-explicit-any
    const held = (code: string) => ((read.skipped?.held_identity ?? []) as any[]).find((h) => Array.isArray(h.codes) && h.codes.includes(code))?.reason ?? null;
    for (const r of lost) {
      // deno-lint-ignore no-explicit-any
      const c = read.rows.find((x: any) => x.code === r.code);
      const stage = differing.has(r.code) ? "BOUND_AMOUNTS_DIFFER" : c ? "CANDIDATE_NOT_KEPT" : (read.parked ?? []).includes(r.code) ? "PARKED_NOT_LISTED"
        : (read.skipped?.ranges ?? []).includes(r.code) ? "RANGE" : held(r.code) ? `HELD:${held(r.code)}` : "NOT_A_CANDIDATE";
      const line = Number.isInteger(r.line) ? r.line : null;
      explain.push({ code: r.code, reason: null, stage, ...(line !== null ? { today_line: line + 1, today_text: cut(rs[line]) } : {}),
        ...(c ? { row_line: c.line + 1, header_row: cut(header(c.line)), cell_count: c.cellCount ?? null, amount_cells: c.amountCells ?? null, fee_at: c.feeAt ?? null } : {}) });
    }
  }
  return { proven_windows: windows.length, explain };
}

for (const c of input.cases) {
  try {
    const b = fromB64(String(c.bytes_b64));
    if (await sha256Hex(b) !== c.evidence_sha256) { fault(c, "EVIDENCE_HASH_MISMATCH"); continue; }
    const reg = c.reg ?? {};
    const isPdf = b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;
    const isMd = !isPdf && /\.md(\.gz)?$/i.test(String(c.storage_path));
    const type = isPdf ? "application/pdf" : isMd ? "text/markdown" : reg.format === "html" ? "text/html" : null;
    if (!type) { fault(c, "FEE_SCHEDULE_FORMAT_UNREADABLE", `a format today's parser does not read (stored as ${c.content_type ?? "unknown"})`); continue; }
    const schedule = { fee_year: Number(reg.fee_year), ...(reg.fee_period ? { fee_period: reg.fee_period } : {}), ...(Array.isArray(reg.codes) ? { codes: reg.codes } : {}),
      ...(reg.amountHeader ? { amount_header: reg.amountHeader } : {}), ...(reg.header ? { header: reg.header } : {}), ...(reg.bareAmounts ? { bare_amounts: true } : {}) };
    // deno-lint-ignore no-explicit-any
    let doc: Record<string, any>, source: Record<string, unknown>, sourceText: string;
    if (isPdf) {
      const opRows = await rows.pdfRows(await getDocumentProxy(b.slice()), MAX_PAGES);
      if (opRows.numPages > MAX_PAGES) { fault(c, "TRUNCATED", `${opRows.numPages} pages`); continue; }
      const today = (await B.pdfRows(b.slice(), MAX_PAGES)).pages.flatMap((x: { rows: string[] }) => x.rows);
      const mine = opRows.pages.flatMap((x: { rows: string[] }) => x.rows);
      if (canonicalJson(today) !== canonicalJson(mine)) { fault(c, "PDF_ROWS_DIFFER"); continue; }
      doc = { type, schedule, rows: mine }; source = { rows: mine }; sourceText = canonicalJson(mine);
    } else { const text = new TextDecoder().decode(b); doc = { type, schedule, text }; source = { text }; sourceText = text; }
    const keys = c.keys ?? {}, unregistered: string[] = Array.isArray(c.unregistered) ? c.unregistered : [];
    const a = baselineRead(B, keys, doc), o = opRead(fee, rows, keys, doc);
    const d = diff(a, o);
    const rules = { field: "fees", keys };
    const inp = await feeScheduleInput(String(c.registration), schedule);  // release 82: with the registration's period proof
    const req = { op: "fee_schedule_block", op_version: 1, job_id: "untether-equivalence", item_id: `${c.evidence_id}:${c.registration}`,
      evidence: { evidence_id: c.evidence_id, sha256: c.evidence_sha256, content_type: type, bytes_b64: b64(b) }, rules, rule_digest: await sha256Hex(canonicalJson(rules)), input: inp };
    // deno-lint-ignore no-explicit-any
    const octx = { build: "untether-equivalence", maxBytes: 200 * 1024 * 1024, maxPages: MAX_PAGES, pdf: (x: Uint8Array) => getDocumentProxy(x) };
    const ans: any = await runOp(req as any, octx);
    const ex = await explainRows(req, octx, ans, a);
    const q = qualifyAnswer({ today: a, answer: ans, legacyDiff: d, unregistered, schedule, source });
    row({ key: c.key, evidence_id: c.evidence_id, registration: c.registration, content_type: type, source_sha256: await sha256Hex(sourceText),
      schedule, input: inp, today: a, outcome_today: a.ok ? "read" : a.reason, outcome_c1: ans.ok ? "read" : `${ans.refusal}${ans.detail ? ":" + ans.detail : ""}`,
      answer: { ok: ans.ok, refusal: ans.refusal ?? null, detail: ans.detail ?? null, rows: ans.result?.rows ?? [], excluded: ans.result?.excluded ?? [], unbacked_values: ans.unbacked_values ?? null },
      c1_output_digest: await sha256Hex(canonicalJson(ans.result ?? null)), qualifying: q.qualifying, class: q.class, deltas: q.deltas, blocks: q.blocks, legacy_equal: q.legacy_equal,
      proven_windows: ex.proven_windows, explain: ex.explain, ...(d.length ? { diff: d.slice(0, 20) } : {}) });
  } catch (e) {
    fault(c, "FEE_SCHEDULE_HARNESS_ERROR", String((e as Error).message).slice(0, 200));
  }
}
await Deno.remove(tmp);
await Deno.remove(reader, { recursive: true });
