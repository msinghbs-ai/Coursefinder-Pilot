// Untether-Core C1 fee-schedule block: the rolled-back comparison on pinned stored evidence (COORD-S1 UI-6 B proof; C1 spec draft §10).
// Run by S1-Build (storage read access; S2-Build has none). Read-only: it calls only existing read routes (svc_fee_schedule_registrations_v1,
// svc_reader_rule_v1) and downloads the pinned stored copies; it writes nothing live, captures nothing and spends nothing.
//
//   1. The pairs (registration and stored copy), read-only, written to a local file (kept out of the repository: it names registrations):
//        select json_agg(json_build_object('schedule_key', w.schedule_key, 'evidence_id', w.evidence_id, 'sha256', w.sha256,
//          'storage_path', e.storage_path, 'provider_cricos', r.provider_cricos)) from (select distinct schedule_key, evidence_id, sha256
//          from pipeline.brain_fee_schedule_work where evidence_id is not null and updated_at > now() - interval '30 days') w
//        join pipeline.evidence_artifacts e on e.id = w.evidence_id join pipeline.fee_schedule_registrations r using (schedule_key);
//   2. SUPABASE_URL=… SUPABASE_SERVICE_ROLE_KEY=… deno run --allow-net --allow-env --allow-read --allow-write=/tmp \
//        cloudflare/reader-burst/test/c1/pinned-fee-compare.ts pairs.json > ledger.jsonl
//
// Each pair must be in manifest.json (evidence id and SHA-256), and each stored copy must hash to it. One ledger row per pair:
//   op, evidence_id, sha256, baseline_reader, baseline_output_digest, c1_output_digest, equal, class, note, diff
// A NEW rule key not yet registered is read with the value today's code holds (fee-compare.mjs NEW_KEYS_FROM_TODAYS_LITERALS) and named in the note.
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { getDocumentProxy } from "npm:unpdf@0.12.1";
import { KEYS } from "../../container/ops/op-fee-schedule-block.ts";
import { pdfRows } from "../../container/ops/op-rows.ts";
import { canonicalJson, sha256Hex } from "../../container/ops/op-contract.ts";
// @ts-ignore: plain module
import { baselineRead, diff, NEW_KEYS_FROM_TODAYS_LITERALS, opRead } from "./fee-compare.mjs";
import * as fee from "../../container/ops/op-fee-schedule-block.ts";
import * as rows from "../../container/ops/op-rows.ts";

const here = new URL(".", import.meta.url).pathname;
const manifest = JSON.parse(await Deno.readTextFile(here + "fee_schedule_block/manifest.json"));
const pinned = new Map<string, string>(manifest.evidence.map((e: { evidence_id: string; sha256: string }) => [e.evidence_id, e.sha256]));
const pairs = JSON.parse(await Deno.readTextFile(Deno.args[0]));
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
if (re) throw Error("registrations: " + re.message);
const ruleCache = new Map<string, unknown>();
async function rule(providerCricos: string, key: string) {
  const [field, ...k] = key.split("."), ck = `${providerCricos}|${key}`;
  if (!ruleCache.has(ck)) {
    const { data, error } = await c.rpc("svc_reader_rule_v1", { p_provider: null, p_provider_cricos: providerCricos, p_field: field, p_key: k.join(".") });
    ruleCache.set(ck, error ? undefined : data?.value);
  }
  return ruleCache.get(ck);
}
const gunzip = async (b: Uint8Array) => new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer());

for (const p of pairs) {
  const row: Record<string, unknown> = { op: "fee_schedule_block", evidence_id: p.evidence_id, sha256: p.sha256, baseline_reader: "fee-schedule-etl-v0.9.30" };
  try {
    if (pinned.get(p.evidence_id) !== p.sha256) throw Error("NOT_PINNED");
    const reg = (regs as Record<string, any>)[p.schedule_key];
    if (!reg) throw Error("REGISTRATION_NOT_HANDED_OVER");
    const dl = await c.storage.from("evidence").download(p.storage_path);
    if (dl.error) throw Error("DOWNLOAD: " + dl.error.message);
    let b = new Uint8Array(await dl.data.arrayBuffer());
    if (/\.gz$/i.test(p.storage_path)) b = await gunzip(b);
    if (await sha256Hex(b) !== p.sha256) throw Error("EVIDENCE_HASH_MISMATCH");
    const keys: Record<string, unknown> = {}, unregistered: string[] = [];
    for (const k of KEYS) {
      const v = await rule(p.provider_cricos, k.key);
      if (v !== undefined && v !== null) keys[k.key] = v;
      else if (k.key in NEW_KEYS_FROM_TODAYS_LITERALS) { keys[k.key] = NEW_KEYS_FROM_TODAYS_LITERALS[k.key]; unregistered.push(k.key); }
    }
    const isPdf = b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;
    const isMd = !isPdf && /\.md(\.gz)?$/i.test(p.storage_path);
    const schedule = { fee_year: Number(reg.fee_year), ...(reg.fee_period ? { fee_period: reg.fee_period } : {}), ...(Array.isArray(reg.codes) ? { codes: reg.codes } : {}),
      ...(reg.amountHeader ? { amount_header: reg.amountHeader } : {}), ...(reg.header ? { header: reg.header } : {}), ...(reg.bareAmounts ? { bare_amounts: true } : {}) };
    const doc = isPdf ? { type: "application/pdf", schedule, rows: (await pdfRows(await getDocumentProxy(b.slice()), 400)).pages.flatMap((x) => x.rows) }
      : { type: isMd ? "text/markdown" : reg.format === "html" ? "text/html" : "application/octet-stream", schedule, text: new TextDecoder().decode(b) };
    // the baseline reads its own PDF rows: they must equal the operation's row stream before the reads are compared
    if (isPdf) {
      const today = (await B.pdfRows(b.slice(), 400)).pages.flatMap((x: { rows: string[] }) => x.rows);
      if (canonicalJson(today) !== canonicalJson((doc as { rows: string[] }).rows)) throw Error("PDF_ROWS_DIFFER");
    }
    const a = doc.type === "application/octet-stream" ? { ok: false, reason: "FORMAT_NOT_READ" } : baselineRead(B, keys, doc);
    const o = doc.type === "application/octet-stream" ? { ok: false, reason: "FORMAT_NOT_READ" } : opRead(fee, rows, keys, doc);
    const d = diff(a, o);
    Object.assign(row, { baseline_output_digest: await sha256Hex(canonicalJson(a)), c1_output_digest: await sha256Hex(canonicalJson(o)), equal: d.length === 0,
      class: d.length ? "UNCLASSIFIED" : null, note: unregistered.length ? `read with today's literal values for unregistered keys: ${unregistered.join(", ")}` : null,
      rows_today: a.ok ? a.rows.length : 0, rows_c1: o.ok ? o.rows.length : 0, outcome_today: a.ok ? "read" : a.reason, outcome_c1: o.ok ? "read" : o.reason, ...(d.length ? { diff: d.slice(0, 20) } : {}) });
  } catch (e) {
    Object.assign(row, { equal: false, class: "NOT_RUN", note: String((e as Error).message).slice(0, 200) });
  }
  console.log(JSON.stringify(row));
}
await Deno.remove(tmp);
