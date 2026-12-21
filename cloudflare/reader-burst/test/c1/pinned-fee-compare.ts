// Untether-Core C1 fee-schedule block: the rolled-back comparison on pinned stored evidence (COORD-S1 UI-6 B proof; C1 spec draft §10; QA-1 06:07).
// Run by S1-Build (storage read access; S2-Build has none). Read-only: it calls only existing read routes (svc_fee_schedule_registrations_v1,
// svc_reader_rule_v1) and downloads the pinned stored copies; it writes nothing live, captures nothing and spends nothing.
//
//   1. The pairs, read-only, written to a local file kept out of the repository (it names registrations):
//        select json_agg(json_build_object('schedule_key', w.schedule_key, 'evidence_id', w.evidence_id, 'sha256', w.sha256,
//          'storage_path', e.storage_path, 'provider_cricos', r.provider_cricos)) from (select distinct schedule_key, evidence_id, sha256
//          from pipeline.brain_fee_schedule_work where evidence_id is not null and updated_at >= '2026-11-20' and updated_at < '2026-12-20 05:30+11') w
//        join pipeline.evidence_artifacts e on e.id = w.evidence_id join pipeline.fee_schedule_registrations r using (schedule_key);
//   2. SUPABASE_URL=… SUPABASE_SERVICE_ROLE_KEY=… deno run --allow-net --allow-env --allow-read --allow-write=/tmp \
//        cloudflare/reader-burst/test/c1/pinned-fee-compare.ts pairs.json > ledger.jsonl
//
// Coverage is exact: the pairs must be the 36 pinned in manifest.json (evidence id, SHA-256 and the SHA-256 of the schedule key), none missing,
// duplicated or unexpected, or the run fails before reading anything. One ledger row per pair, with its registration digest: the legacy comparison,
// and the operation's own answer (rows, exclusions, spans, build and request fingerprint) with its spans re-sliced from the bytes.
// A format today's parser does not read, a rule read error, a truncated document or a stored copy whose hash differs is NOT_RUN. A NEW key not yet
// registered is read with the value today's code holds and the row is marked qualifying: false (fixture fallbacks never qualify).
// The run exits non-zero unless every pair ran and qualified. Qualification is the final answer's (QA-1 11:14, fee-compare.mjs qualifyAnswer): a refusal
// to run, a row without its proof or its spans in the stored copy, an unbacked value or a difference from today without a typed class never qualifies.
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { getDocumentProxy } from "npm:unpdf@0.12.1";
import { KEYS } from "../../container/ops/op-fee-schedule-block.ts";
import { runOp } from "../../container/ops/op-index.ts";
import { feeScheduleInput } from "../../container/ops/op-request.ts";
import { canonicalJson, sha256Hex } from "../../container/ops/op-contract.ts";
// @ts-ignore: plain module
import { baselineRead, diff, NEW_KEYS_FROM_TODAYS_LITERALS, opRead, qualifyAnswer } from "./fee-compare.mjs";
import * as fee from "../../container/ops/op-fee-schedule-block.ts";
import * as rows from "../../container/ops/op-rows.ts";

const here = new URL(".", import.meta.url).pathname;
const manifest = JSON.parse(await Deno.readTextFile(here + "fee_schedule_block/manifest.json"));
// deno-lint-ignore no-explicit-any
const pairs: Record<string, any>[] = JSON.parse(await Deno.readTextFile(Deno.args[0]));
const key = (e: { evidence_id: string; sha256: string; registration: string }) => `${e.evidence_id}|${e.sha256}|${e.registration}`;
const pinned = new Set<string>(manifest.pairs.map(key));
const given = await Promise.all(pairs.map(async (p) => key({ evidence_id: p.evidence_id, sha256: p.sha256, registration: await sha256Hex(String(p.schedule_key)) })));
const missing = [...pinned].filter((k) => !given.includes(k)), unexpected = given.filter((k) => !pinned.has(k)), duplicated = given.filter((k, i) => given.indexOf(k) !== i);
if (missing.length || unexpected.length || duplicated.length || given.length !== pinned.size) {
  console.error(JSON.stringify({ coverage: "FAILED", missing, unexpected, duplicated, given: given.length, pinned: pinned.size }));
  Deno.exit(2);
}
const c = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

// today's reader, cut before its server (nothing it serves is started); its imports are the real ones
const dir = new URL("../../../../supabase/functions/fee-schedule-etl/", import.meta.url).pathname;
let src = await Deno.readTextFile(dir + "index.ts");
src = src.slice(0, src.indexOf("Deno.serve(")).replace(/from "\.\/([^"]+)"/g, (_, f) => `from "${dir}${f}"`).replace(/from "\.\.\/coverage-sweep\//g, `from "${dir}../coverage-sweep/`);
src += `\nexport { parseRows, htmlTextLines, pdfRows };\nexport { htmlRows } from "${dir}html-rows.ts";\nexport { markdownRows } from "${dir}md-rows.ts";\n` +
  `export { scheduleHeaderPrinted } from "${dir}header.ts";\nexport { splitBlockRead, splitBlockConfigured } from "${dir}split-block.ts";\n`;
const tmp = await Deno.makeTempFile({ dir: "/tmp", suffix: ".ts" });
await Deno.writeTextFile(tmp, src);
const B = await import("file://" + tmp);

const { data: regs, error: re } = await c.rpc("svc_fee_schedule_registrations_v1", {});
if (re) { console.error(JSON.stringify({ registrations: "NOT_RUN", error: re.message })); Deno.exit(2); }
async function rule(providerCricos: string, k: string): Promise<{ value?: unknown; error?: string }> {
  const [field, ...rest] = k.split(".");
  const { data, error } = await c.rpc("svc_reader_rule_v1", { p_provider: null, p_provider_cricos: providerCricos, p_field: field, p_key: rest.join(".") });
  return error ? { error: error.message } : { value: data?.value };  // an error is never read as a missing value
}
const gunzip = async (b: Uint8Array) => new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer());
const b64 = (b: Uint8Array) => { let s = ""; for (let i = 0; i < b.length; i += 0x8000) s += String.fromCharCode(...b.subarray(i, i + 0x8000)); return btoa(s) };
const MAX_PAGES = Number(Deno.env.get("C1_MAX_PAGES") ?? "400");  // the deployed allowance; a longer document is TRUNCATED, never read in part
let failures = 0;
for (const p of pairs) {
  const registration = await sha256Hex(String(p.schedule_key));
  const row: Record<string, unknown> = { op: "fee_schedule_block", evidence_id: p.evidence_id, sha256: p.sha256, registration, baseline_reader: "fee-schedule-etl-v0.9.30" };
  try {
    // deno-lint-ignore no-explicit-any
    const reg = (regs as Record<string, any>)[p.schedule_key];
    if (!reg) throw Error("NOT_RUN: registration not handed over by svc_fee_schedule_registrations_v1");
    const dl = await c.storage.from("evidence").download(p.storage_path);
    if (dl.error) throw Error("NOT_RUN: download " + dl.error.message);
    let b = new Uint8Array(await dl.data.arrayBuffer());
    if (/\.gz$/i.test(p.storage_path)) b = await gunzip(b);
    if (await sha256Hex(b) !== p.sha256) throw Error("NOT_RUN: EVIDENCE_HASH_MISMATCH");
    const keys: Record<string, unknown> = {}, unregistered: string[] = [];
    for (const k of KEYS) {
      const v = await rule(p.provider_cricos, k.key);
      if (v.error) throw Error(`NOT_RUN: rule ${k.key}: ${v.error}`);
      if (v.value !== undefined && v.value !== null) keys[k.key] = v.value;
      else if (k.key in NEW_KEYS_FROM_TODAYS_LITERALS) { keys[k.key] = NEW_KEYS_FROM_TODAYS_LITERALS[k.key]; unregistered.push(k.key); }
    }
    const isPdf = b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;
    const isMd = !isPdf && /\.md(\.gz)?$/i.test(p.storage_path);
    const type = isPdf ? "application/pdf" : isMd ? "text/markdown" : reg.format === "html" ? "text/html" : null;
    if (!type) throw Error("NOT_RUN: a format today's parser does not read");
    const schedule = { fee_year: Number(reg.fee_year), ...(reg.fee_period ? { fee_period: reg.fee_period } : {}), ...(Array.isArray(reg.codes) ? { codes: reg.codes } : {}),
      ...(reg.amountHeader ? { amount_header: reg.amountHeader } : {}), ...(reg.header ? { header: reg.header } : {}), ...(reg.bareAmounts ? { bare_amounts: true } : {}) };
    let doc: Record<string, unknown>, source: Record<string, unknown>;
    if (isPdf) {
      const opRows = await rows.pdfRows(await getDocumentProxy(b.slice()), MAX_PAGES);
      if (opRows.numPages > MAX_PAGES) throw Error(`NOT_RUN: TRUNCATED ${opRows.numPages} pages`);
      const today = (await B.pdfRows(b.slice(), MAX_PAGES)).pages.flatMap((x: { rows: string[] }) => x.rows);
      const mine = opRows.pages.flatMap((x) => x.rows);
      if (canonicalJson(today) !== canonicalJson(mine)) throw Error("NOT_RUN: PDF_ROWS_DIFFER");
      doc = { type, schedule, rows: mine }; source = { rows: mine };
    } else { doc = { type, schedule, text: new TextDecoder().decode(b) }; source = { text: doc.text }; }
    const a = baselineRead(B, keys, doc), o = opRead(fee, rows, keys, doc);
    const d = diff(a, o);
    // the operation's own answer: the reading, the per-row binding, the spans and the request fingerprint
    const rules = { field: "fees", keys };
    const req = { op: "fee_schedule_block", op_version: 1, job_id: "pinned-comparison", item_id: `${p.evidence_id}:${registration}`,
      evidence: { evidence_id: p.evidence_id, sha256: p.sha256, content_type: type, bytes_b64: b64(b) },
      rules, rule_digest: await sha256Hex(canonicalJson(rules)), input: await feeScheduleInput(registration, schedule) };  // release 82: with the registration's period proof
    // deno-lint-ignore no-explicit-any
    const ans: any = await runOp(req as any, { build: "pinned-comparison", maxBytes: 200 * 1024 * 1024, maxPages: MAX_PAGES, pdf: (x) => getDocumentProxy(x) });
    // QA-1 11:14: the final answer against today's reader decides (rows, holds, exclusions, spans re-sliced from the stored copy); the helper equality
    // is kept as its own column; a refusal, a missing proof or an unclassified difference never qualifies
    const q = qualifyAnswer({ today: a, answer: ans, legacyDiff: d, unregistered, schedule, source });
    const qualifying = q.qualifying;
    Object.assign(row, { outcome_today: a.ok ? "read" : a.reason, outcome_c1: ans.ok ? "read" : `${ans.refusal}${ans.detail ? ":" + ans.detail : ""}`, legacy_equal: q.legacy_equal,
      baseline_output_digest: await sha256Hex(canonicalJson(a)), c1_output_digest: await sha256Hex(canonicalJson(ans)),
      answer: { ok: ans.ok, refusal: ans.refusal ?? null, rows: ans.result?.rows ?? [], excluded: ans.result?.excluded ?? [], skipped: ans.result?.skipped ?? null,
        spans: ans.spans ?? [], unbacked_values: ans.unbacked_values ?? null, build: ans.build, request: ans.request },
      qualifying, class: q.class, deltas: q.deltas, blocks: q.blocks,
      note: unregistered.length ? `fixture values for unregistered keys (not qualifying): ${unregistered.join(", ")}` : null, ...(d.length ? { diff: d.slice(0, 20) } : {}) });
    if (!qualifying) failures++;
  } catch (e) {
    Object.assign(row, { qualifying: false, class: "NOT_RUN", note: String((e as Error).message).slice(0, 200) });
    failures++;
  }
  console.log(JSON.stringify(row));
}
await Deno.remove(tmp);
if (failures) Deno.exit(1);
