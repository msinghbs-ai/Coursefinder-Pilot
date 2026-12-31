// CF-247 s2264 Untether-Cutover step 3 (COORD-S1 release 320 §3): the trusted caller of /ops-v1 for reading families whose old reader is a database
// function. SQL cannot call the reader container and wait, so this asks it once for each reading that has no stored answer on the confirmed build,
// checks the gateway's signature and the request binding (ops-verify.ts), and hands the signed answer to the store. The database reading takes a stored
// answer only where the read pointer says core; storing one switches nothing.
//   - Called only on the service path this function already has (a one-time x-cf-run-nonce): action ops_read, one operation and one university.
//   - The text, rule keys and question come from public.svc_untether_op_requests_v1; nothing here parses, fills or corrects a value.
//   - One gate run (slot, budget) for one call; its readings go one after another on that slot, inside the time limit; the rest stay due.
//   - s2253: an operation that reads the stored copy's own bytes names the stored file (copy_file) in place of a text. The file is read from the evidence
//     store by the reader this function is handed, its SHA-256 must be the copy the reading is proved on, and it goes to the container as it is stored.
//   - s2319: a caller that names its subjects (the list's own column: the course of an entry clause) is handed the due readings of those alone.
//   - s2328: every copy of the batch is asked the gate's own test of public stored university evidence (svc_cloudflare_reader_v1 "evidence_check", read only)
//     before anything is read. A copy that fails is refused by name (NOT_PUBLIC_STORED_EVIDENCE) and not read; the gate run is opened on a copy that passed.
//   - The answer of this action holds counts and fixed reason codes only: never the key, a signature, page text or a value.
import { answerOfBuild, hmacHex, ruleDigest, sha256Hex, verifyAnswer, type ProbeRequest } from "../fee-schedule-etl/ops-verify.ts";

const CALL_TIMEOUT_MS = 30000;   // fixed: API time-out of one /ops-v1 read of a stored text
const RUN_LIMIT_MS = 90000;      // fixed: this call stops asking for more after this time, below the one-time caller's 120 s
const SUBJECTS_MAX = 200;        // fixed: one call's ceiling of named subjects
const CHECK_MAX = 500;           // fixed: the evidence_check action's own input bound of one call
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;  // format check
const NAME = /^[a-z][a-z0-9_]{2,60}$/;                                              // format check (the database decides which operations exist)
// a refusal that every other reading of this university would meet too: stop, so the cause is fixed once
const STOPS = /^RULE_/;  // the contract's rule refusals (op-contract.ts): a key missing, unknown, invalid or of another field

type CopyFile = { path: string; content_type: string };
type Due = { evidence_id: string; text: string | null; copy_file?: CopyFile | null; field: string; op_version: number; keys: Record<string, unknown>; input: Record<string, unknown>; ref: Record<string, string> };
type OpReq = ProbeRequest & { evidence: ProbeRequest["evidence"] & { text?: string } };
/** Reads one stored file of the evidence store, unpacked when it is stored packed; it throws when the file cannot be read. */
export type ReadCopy = (path: string) => Promise<Uint8Array>;
// deno-lint-ignore no-explicit-any
type Rpc = (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: any; error: { message: string } | null }>;
export type OpsReadResult = { ok: boolean; error?: string; operation?: string; build?: string; due?: number; asked?: number; stored?: number; refused?: Record<string, number>; stopped?: string | null };

const base64 = (bytes: Uint8Array): string => {
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));  // fixed: call-stack chunk
  return btoa(s);
};
export async function opRequest(operation: string, d: Due, rid: string, bytes?: Uint8Array): Promise<OpReq> {
  const rules = { field: d.field, keys: d.keys };
  const evidence = bytes ? { evidence_id: d.evidence_id, sha256: await sha256Hex(bytes), content_type: d.copy_file!.content_type, bytes_b64: base64(bytes) }
    : { evidence_id: d.evidence_id, sha256: await sha256Hex(d.text ?? ""), content_type: "text/plain", text: d.text ?? "" };
  return { job_id: rid, item_id: `${d.evidence_id}:${d.ref.key}`, op: operation, op_version: d.op_version, evidence, rules, rule_digest: await ruleDigest(rules), input: d.input };
}

export async function opsRead(p: { rpc: Rpc; body: Record<string, unknown>; env: (k: string) => string | undefined; readCopy?: ReadCopy; fetcher?: typeof fetch; now?: () => number }): Promise<{ status: number; body: OpsReadResult }> {
  const now = p.now ?? (() => Date.now()), t0 = now();
  const { action: _action, operation: op, provider_id, limit: lim, subjects: named, ...unknown } = p.body;
  const operation = String(op ?? ""), provider = String(provider_id ?? ""), limit = Number(lim ?? 40);
  if (Object.keys(unknown).length) return { status: 400, body: { ok: false, error: "UNKNOWN_FIELD" } };
  if (!NAME.test(operation) || !UUID.test(provider) || !Number.isInteger(limit) || limit < 1) return { status: 400, body: { ok: false, error: "BAD_REQUEST" } };
  const subjects = Array.isArray(named) ? named.map(String) : [];
  if (named !== undefined && (!subjects.length || subjects.length > SUBJECTS_MAX || subjects.some((s) => !UUID.test(s)))) return { status: 400, body: { ok: false, error: "BAD_SUBJECTS" } };
  const base = p.env("READER_BURST_URL") || "", key = p.env("READER_BURST_SIGNING_KEY") || "";
  if (!/^https:\/\//.test(base) || key.length < 32) return { status: 503, body: { ok: false, error: "NOT_CONFIGURED" } };
  const got = subjects.length ? await p.rpc("svc_untether_op_requests_v2", { p_operation: operation, p_provider: provider, p_limit: limit, p_subjects: subjects })
    : await p.rpc("svc_untether_op_requests_v1", { p_operation: operation, p_provider: provider, p_limit: limit });
  if (got.error) return { status: 500, body: { ok: false, error: "REQUESTS_NOT_READ" } };
  if (got.data?.held) return { status: 409, body: { ok: false, error: String(got.data.held) } };
  const build = String(got.data?.build ?? ""), due: Due[] = Array.isArray(got.data?.requests) ? got.data.requests : [];
  const out: OpsReadResult = { ok: true, operation, build, due: Number(got.data?.due ?? 0), asked: 0, stored: 0, refused: {}, stopped: null };
  if (!due.length) return { status: 200, body: out };
  const by = "untether ops_read " + operation, refuse = (r: string) => { out.refused![r] = (out.refused![r] ?? 0) + 1 };
  // s2328: the gate's own test for every copy, read only; a copy that fails is refused by name and never read
  const ids = [...new Set(due.map((d) => String(d.evidence_id)))], passed = new Set<string>();
  for (let i = 0; i < ids.length; i += CHECK_MAX) {
    const c = await p.rpc("svc_cloudflare_reader_v1", { p_action: "evidence_check", p_args: { evidence_ids: ids.slice(i, i + CHECK_MAX) }, p_by: by });
    if (c.error || c.data?.ok !== true || !Array.isArray(c.data?.passed)) return { status: 409, body: { ...out, ok: false, error: "EVIDENCE_NOT_CHECKED" } };
    for (const id of c.data.passed) passed.add(String(id));
  }
  const readable = due.filter((d) => passed.has(String(d.evidence_id)));
  for (let n = due.length - readable.length; n > 0; n--) refuse("NOT_PUBLIC_STORED_EVIDENCE");
  if (!readable.length) return { status: 200, body: out };
  const g = await p.rpc("svc_cloudflare_reader_v1", { p_action: "gate", p_args: { evidence_id: readable[0].evidence_id, route: readable[0].field }, p_by: by });
  if (g.error || !g.data?.ok) return { status: 409, body: { ...out, ok: false, error: "GATE:" + String(g.data?.held || "refused") } };
  const slot = String(g.data.slot);
  let http = 200;
  for (const d of readable) {
    if (now() - t0 > RUN_LIMIT_MS) { out.stopped = "TIME"; break }
    let bytes: Uint8Array | undefined;
    if (d.copy_file) {
      try { if (!p.readCopy) throw Error("NO_READER"); bytes = await p.readCopy(d.copy_file.path) } catch { refuse("COPY_NOT_READ"); continue }
    } else if (typeof d.text !== "string") { refuse("NOTHING_TO_READ"); continue }
    const rid = crypto.randomUUID(), req = await opRequest(operation, d, rid, bytes), body = JSON.stringify(req), ts = Math.floor(Date.now() / 1000), bodySha = await sha256Hex(body);
    if (req.evidence.sha256 !== d.ref.copy) { refuse("TEXT_DIGEST_DIFFERS"); continue }
    out.asked!++;
    let answer: Record<string, unknown> | null = null;
    try {
      const r = await (p.fetcher ?? fetch)(base.replace(/\/+$/, "") + "/ops-v1", { method: "POST", body, signal: AbortSignal.timeout(CALL_TIMEOUT_MS),
        headers: { "content-type": "application/json", "x-ss-request-id": rid, "x-ss-ts": String(ts), "x-ss-slot": slot, "x-ss-body-sha256": bodySha, "x-ss-source-sha256": req.evidence.sha256,
          "x-ss-signature": await hmacHex(key, "POST\n/ops-v1\n" + rid + "\n" + ts + "\n" + slot + "\n" + bodySha) } });
      http = r.status;
      answer = await r.json().catch(() => null);
    } catch (e) { http = 504; out.stopped = (e as Error)?.name === "TimeoutError" ? "GATEWAY_TIMEOUT" : "GATEWAY_UNREACHABLE"; break }
    const v = await verifyAnswer(answer, req, key);
    if (!v.ok) { refuse("UNVERIFIED:" + v.reason); if (http === 409 || http >= 500) { out.stopped = "GATEWAY_" + http; break } continue }
    if (!answerOfBuild(answer!.build, build, got.data?.image_code)) { out.stopped = "BUILD_NOT_CONFIRMED"; break }  // the slot runs another build: nothing it says may be stored
    if (answer!.ok !== true) { const r = String(answer!.refusal ?? "REFUSED"); refuse(r); if (STOPS.test(r)) { out.stopped = r; break } continue }
    const s = await p.rpc("svc_untether_op_answer_store_v1", { p_operation: operation, p_evidence: d.evidence_id, p_ref: d.ref, p_answer: answer, p_by: by });
    if (s.error) { out.stopped = "STORE_FAILED"; break }
    if (s.data?.stored === true) out.stored!++; else refuse("STORE:" + String(s.data?.reason ?? "REFUSED"));
  }
  // the gate's own ledger: times, status and counts only
  await p.rpc("svc_cloudflare_reader_v1", { p_action: "record", p_args: { run_id: g.data.run_id, http, wall_ms: Math.round(now() - t0),
    result: { route: operation, build, asked: out.asked, stored: out.stored, refused: out.refused, stopped: out.stopped } }, p_by: by });
  out.ok = out.stopped === null || out.stopped === "TIME";
  return { status: out.ok ? 200 : 502, body: out };
}
