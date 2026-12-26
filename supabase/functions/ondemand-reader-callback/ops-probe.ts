// Untether-Cutover stop (b) (COORD-S1 release 260 §1, 26 Dec 2026 21:56 AEDT; release 245 §3): a read-only test of the signed gateway route /ops-v1.
// It answers whether one stored PDF read through /ops-v1 fits the caller's limits, cold and warm, before the dispatcher is built around it.
//   - Called only on the service path the function already has (a one-time x-cf-run-nonce, svc_pilot_consume_nonce); no new caller, no weaker check.
//   - Input: one stored evidence id and one gateway slot. Any other field is refused, and a value that is an address is refused by name, before
//     anything is read.
//   - The stored copy must be a PDF (its own bytes start %PDF and their SHA-256 equals the evidence row's); it is read from the evidence bucket only.
//   - The request is a pdf_cell_grid read with no rule keys (both of its keys are optional), so it holds no catalogue value.
//   - The answer holds only times, the HTTP status, the build the answer names and whether the signed answer verifies (with a fixed reason code).
//     The key, the request signature and the signed answer never leave this function: not in the answer, a log line or a row. It writes nothing.
//   - Removed in the Untether-Cutover step 2 PR, which replaces it with the dispatcher (release 260 §1, last condition).
import { hmacHex, ruleDigest, sha256Hex, verifyAnswer, type ProbeRequest } from "./ops-verify.ts";
import { retainedDocumentBytes } from "../ondemand-crawl/provider-document.ts";

export const PROBE_OP = "pdf_cell_grid";
export const PROBE_OP_VERSION = 1;
export const PROBE_FIELD = "aer";
const GATEWAY_TIMEOUT_MS = 110000;           // fixed: API time-out, below the one-time caller's 120 s (svc_pilot_submit_nonce)
const MAX_PDF_BYTES = 30 * 1024 * 1024;     // fixed: decompression guard; its base64 form stays inside the gateway's 40 MiB body limit
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;  // format check
const SLOT = /^reader-[0-9]{2}$/;                                                  // format check (the gateway's own slot list decides)
const SHA256 = /^[0-9a-f]{64}$/;                                                   // format check

export type ProbeInput = { evidence_id: string; slot: string };
/** The probe's input, or a fixed refusal code. Only action, evidence_id and slot are accepted; an address anywhere is refused by name. */
export function probeInput(b: Record<string, unknown>): ProbeInput | { error: string } {
  const body = b || {};
  if (Object.values(body).some((v) => typeof v === "string" && v.includes("://"))) return { error: "ADDRESS_REFUSED" };
  if (Object.keys(body).some((k) => k !== "action" && k !== "evidence_id" && k !== "slot")) return { error: "UNKNOWN_FIELD" };
  const evidence_id = String(body.evidence_id ?? ""), slot = String(body.slot ?? "");
  if (!UUID.test(evidence_id)) return { error: "BAD_EVIDENCE_ID" };
  if (!SLOT.test(slot)) return { error: "BAD_SLOT" };
  return { evidence_id, slot };
}
export const isPdf = (b: Uint8Array) => b.length > 4 && b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;
export function base64(bytes: Uint8Array): string {
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));  // fixed: call-stack chunk
  return btoa(s);
}

type Ms = { read: number; gateway: number; total: number; limit: number };
export type ProbeResult = { ok: boolean; error?: string; evidence_id?: string; slot?: string; pdf_bytes?: number; http?: number; build?: string | null;
  verified?: boolean; reason?: string | null; ms?: Ms };
/** The only fields a probe answer carries (release 260 §1): no key, signature, signed body, address or page text. */
export function probeAnswer(a: ProbeResult, workerVersion: string): Record<string, unknown> {
  return { ok: a.ok, error: a.error, evidence_id: a.evidence_id, slot: a.slot, pdf_bytes: a.pdf_bytes, http: a.http, build: a.build,
    verified: a.verified, reason: a.reason, ms: a.ms, workerVersion };
}

// deno-lint-ignore no-explicit-any
export async function opsProbe(c: any, b: Record<string, unknown>, version: string, env: (k: string) => string | undefined): Promise<{ status: number; body: Record<string, unknown> }> {
  const done = (status: number, a: ProbeResult) => ({ status, body: probeAnswer(a, version) });
  const input = probeInput(b);
  if ("error" in input) return done(400, { ok: false, error: input.error });
  const base = env("READER_BURST_URL") || "", key = env("READER_BURST_SIGNING_KEY") || "";
  if (!base || !key) return done(503, { ok: false, error: "NOT_CONFIGURED" });
  const evidence_id = input.evidence_id, slot = input.slot;
  const t0 = performance.now();
  const { data: items, error: ie } = await c.rpc("svc_reader_job_items_v1", { p_evidence: [evidence_id] });
  const it = !ie && Array.isArray(items) ? items[0] : null;
  if (!it?.storage_path || !SHA256.test(String(it.sha256 || ""))) return done(404, { ok: false, error: "EVIDENCE_NOT_STORED", evidence_id });
  let bytes: Uint8Array;
  try {
    const { data: blob, error } = await c.storage.from("evidence").download(String(it.storage_path));
    if (error || !blob) throw Error("STORAGE_READ_FAILED");
    const head = new Uint8Array(await blob.slice(0, 2).arrayBuffer());
    bytes = await retainedDocumentBytes(blob, head[0] === 0x1f && head[1] === 0x8b, MAX_PDF_BYTES);
  } catch { return done(502, { ok: false, error: "STORAGE_READ_FAILED", evidence_id }) }
  if (await sha256Hex(bytes) !== String(it.sha256)) return done(409, { ok: false, error: "EVIDENCE_HASH_MISMATCH", evidence_id });
  if (!isPdf(bytes)) return done(415, { ok: false, error: "NOT_PDF", evidence_id });
  const rid = crypto.randomUUID();
  const rules = { field: PROBE_FIELD, keys: {} };
  const req: ProbeRequest = { job_id: rid, item_id: evidence_id, op: PROBE_OP, op_version: PROBE_OP_VERSION,
    evidence: { evidence_id, sha256: String(it.sha256), content_type: "application/pdf", bytes_b64: base64(bytes) },
    rules, rule_digest: await ruleDigest(rules) };
  const body = JSON.stringify(req);
  const tRead = performance.now();
  const ts = Math.floor(Date.now() / 1000), bodySha = await sha256Hex(body);
  const sig = await hmacHex(key, "POST\n/ops-v1\n" + rid + "\n" + ts + "\n" + slot + "\n" + bodySha);
  const ms = (tAnswer: number): Ms => ({ read: Math.round(tRead - t0), gateway: Math.round(tAnswer - tRead), total: Math.round(performance.now() - t0), limit: GATEWAY_TIMEOUT_MS });
  let http = 0, answer: Record<string, unknown> | null = null;
  try {
    const r = await fetch(base.replace(/\/$/, "") + "/ops-v1", { method: "POST", body, signal: AbortSignal.timeout(GATEWAY_TIMEOUT_MS),
      headers: { "content-type": "application/json", "x-ss-request-id": rid, "x-ss-ts": String(ts), "x-ss-slot": slot, "x-ss-body-sha256": bodySha,
        "x-ss-source-sha256": String(it.sha256), "x-ss-signature": sig } });
    http = r.status;
    answer = await r.json().catch(() => null);
  } catch (e) {
    const timedOut = (e as Error)?.name === "TimeoutError";
    return done(504, { ok: false, error: timedOut ? "GATEWAY_TIMEOUT" : "GATEWAY_UNREACHABLE", evidence_id, slot, pdf_bytes: bytes.length, ms: ms(performance.now()) });
  }
  const tAnswer = performance.now();
  const v = await verifyAnswer(answer, req, key);
  const build = answer && typeof answer.build === "string" ? answer.build : null;
  return done(200, { ok: v.ok, evidence_id, slot, pdf_bytes: bytes.length, http, build, verified: v.ok, reason: v.reason, ms: ms(tAnswer) });
}
