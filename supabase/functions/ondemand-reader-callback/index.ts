// ondemand-reader-callback (CF-247 s1574/s1575/s1577, S1-Build, 3 Dec 2026; Platform Admin direction 14:36 AEDT, decision D8: reader container batch jobs).
// 1. Platform call (POST with a one-time x-cf-run-nonce, from security.reader_job_dispatch_v1): {"action": "dispatch", route, evidence_ids, settings,
//    reader_version, requested_by, reason}. The gate opens the job (public.svc_reader_job_open_v1: container on, ondemand route switches, caps, yield
//    breaker, slot, resource claim); for each stored object one read-only signed URL is made (it expires on its own); the manifest is signed with
//    READER_BURST_SIGNING_KEY exactly as burst_read signs /process, and posted to the gateway's /jobs.
// 2. Container callbacks (POST signed by the slot's Durable Object with READER_CALLBACK_KEY: HMAC-SHA256 over method, path, job id, time and body hash,
//    constant-time compare, 300 s skew): results (public.svc_reader_job_results_v1: once per evidence, route and reader version), heartbeat
//    (public.svc_reader_job_heartbeat_v1: the kill switch, the route switch or a stale claim answer stop) and finish (public.svc_reader_job_finish_v1).
// Results are never canonical: the trusted caller admits through GDAM. Errors to callers carry fixed codes only.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { retainedDocumentBytes } from "../ondemand-crawl/provider-document.ts";
import { challengeMarker, pageIsEnglish } from "../ondemand-crawl/page.ts";
import { htmlToText } from "../coverage-sweep/extract.ts";
import { stripHiddenContent } from "../coverage-sweep/untrusted.ts";
import { signAll, type SignStore } from "./sign.ts";
import { opsRead } from "./ops-read.ts";  // s2264 Untether-Cutover step 3: stored signed answers for database readers

const VERSION = "ondemand-reader-callback-v1.5.12";  // v1.5.12 (s2328 OpsRead-GateEveryCopy, COORD-S1 release 531): ops_read asks the gate's own evidence test for every copy of the batch and refuses each copy that fails by name (NOT_PUBLIC_STORED_EVIDENCE); v1.5.11 (s2319 AdmitNow-EntryAndDescription, COORD-S1 release 513): ops_read takes the subjects a caller names and reads the due readings of those alone; v1.5.10 (OpsAnswer-BuildIdentity, COORD-S1 release 502): ops_read takes an answer that names the image code recorded on the confirmed build's own confirmation; v1.5.9 (Untether-Cutover step 3, s2253): ops_read hands an operation that reads the stored copy's own bytes that copy, its SHA-256 checked; v1.5.8 (Untether-Cutover step 3, s2264): action ops_read asks /ops-v1 for the due readings of one operation and university and stores the verified signed answers; it switches nothing; v1.5.7 (Untether-Cutover step 2, s2197; COORD-S1 release 260 §1, last condition): the stop (b) test mode ops_probe is removed, replaced by the fee dispatcher; its verifier moved to fee-schedule-etl/ops-verify.ts; v1.5.6 (Untether-Cutover stop (b), COORD-S1 release 260 §1): action ops_probe, a read-only test of the signed /ops-v1 route on one stored PDF (times, HTTP status, build and verification only; removed in the step 2 PR); v1.5.5 (s1977 ECB-1, COORD-S1 #3354): a 409 is re-queued only when the gateway says SLOT_BUSY; BUILD_MISMATCH and any other refusal are a terminal failure; v1.5.4 (s1971 ECB-1): a gateway 409 re-queues the dispatch as a new job through the existing queue; v1.5.3 (s1713): new nonce actions use the existing signed callback protocol; v1.5.2 (s1643): items are signed in batches before the job opens; an item that cannot be signed is logged and counted, never dropped silently; v1.5.1 (s1637): a database error on results, heartbeat or finish is logged with its code and the job, and the 500 names the code; v1.5.0 (s1618, C43): the manifest carries the job's claim and each result carries the callback's claim; v1.4.0 (s1600): results cleaned of NUL and lone surrogates, an unstorable item recorded as failed; v1.3.0 (s1586): stop-proof probe action; v1.2.0 (s1580): forced restart action; v1.1.0 (s1577, DR-1): submissions name their job id, items their university
const SKEW_S = 300;               // fixed: callback signature time window
const OPS_COPY_BYTES = 30 * 1024 * 1024;  // fixed: decompression guard; its base64 form stays inside the gateway's 40 MiB body limit
const URL_TTL_S = 6 * 3600;       // fixed: a signed object URL outlives the longest job it serves
const j = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "content-type": "application/json" } });
// s1637 (COORD-20261205-106 (1)): a database error is logged with its code, job and message (server log only), and the answer names only the
// fixed database code, never the message, so a failing finish or heartbeat shows its cause (on 5 Dec a bare 500 hid an 8 s statement time-out)
export function dbFail(what: string, job: string, error: { code?: string; message?: string; hint?: string } | null): Response {
  console.error(JSON.stringify({ at: what, job, code: error?.code || null, message: String(error?.message || "").slice(0, 300), hint: error?.hint || null }));
  return j({ error: what, code: error?.code || null, workerVersion: VERSION }, 500);
}
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
async function hmac(key: string, msg: string) {
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(msg)));
}
// s1600 (Platform Admin 4 Dec 2026 10:51, item 0): the jsonb store refuses "\u0000" (La Trobe pages print a NUL after "Learning mode"), which made
// every result callback for such an item answer 500 until the container gave the item up 20 tries later. Results are cleaned here too, so a
// container build without the gateway's own cleaning is safe; a batch the store still refuses is recorded item by item, a refused item as failed.
export function cleanText(v: unknown): unknown {
  if (typeof v === "string") return v.replace(/\u0000/g, "").replace(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/g, "");
  if (Array.isArray(v)) return v.map(cleanText);
  if (v && typeof v === "object") return Object.fromEntries(Object.entries(v as Record<string, unknown>).map(([k, x]) => [cleanText(k) as string, cleanText(x)]));
  return v;
}
// s1618 (C43, COORD-20261205-011 (3)): the claim a callback carries (claim_id, generation), or null. It is put on each result, replacing any claim a
// result names itself, so public.svc_reader_job_results_v1 checks it against the job's current claim; a callback with none is recorded as unfenced.
export function claimOf(v: unknown): { claim_id: string; generation: number } | null {
  const c = v as any;
  if (!c || typeof c !== "object" || !/^[0-9a-f-]{36}$/.test(String(c.claim_id || "")) || !/^[0-9]{1,18}$/.test(String(c.generation ?? ""))) return null;
  return { claim_id: String(c.claim_id), generation: Number(c.generation) };
}
export function withClaim(results: unknown[], claim: unknown): unknown[] {
  const c = claimOf(claim);
  return results.map((r) => {
    if (!r || typeof r !== "object") return r;
    const { claim: _ignored, ...rest } = r as Record<string, unknown>;
    return c ? { ...rest, claim: c } : rest;
  });
}
export function safeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return j({ error: "POST_REQUIRED", workerVersion: VERSION }, 405);
  const c = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const raw = new Uint8Array(await req.arrayBuffer());
  try {
    const nonce = (req.headers.get("x-cf-run-nonce") || "").trim();
    if (nonce) {
      const { data: ok } = await c.rpc("svc_pilot_consume_nonce", { p_function: "ondemand-reader-callback", p_nonce: nonce });
      if (!ok) return j({ error: "UNAUTHORISED" }, 401);
      const b = JSON.parse(new TextDecoder().decode(raw) || "{}");
      if (b.action === "provider_quote_health") {
        const response = await fetch("https://studysearch-engine-pilot.techm.workers.dev/provider-quote-health", {signal:AbortSignal.timeout(10000)});
        const health = response.ok ? await response.json() : null;
        if (health?.version !== "provider-small-quotes-v1") return j({error:"PROVIDER_QUOTE_RUNTIME_UNAVAILABLE"},503);
        const receipt = await c.rpc("svc_small_provider_runtime_v1", {p_version:health.version,p_ticket:b.ticket});
        return j({ok:receipt.data === true,workerVersion:VERSION},receipt.data === true ? 200 : 409);
      }
      if (b.action === "field_extract_prepare") {
        let sha = null, text = null, reason = null;
        try {
          const {data: blob, error} = await c.storage.from("evidence").download(b.path);
          if (error || !blob) throw Error("STORAGE_READ_FAILED");
          const bytes = await retainedDocumentBytes(blob, b.path.endsWith(".gz"), b.byte_limit);
          sha = hex(await crypto.subtle.digest("SHA-256", bytes));
          if (sha !== b.sha256) throw Error("SOURCE_HASH_MISMATCH");
          const rawPage = new TextDecoder("utf-8", {fatal:true}).decode(bytes);
          if (challengeMarker(rawPage)) throw Error("PAGE_CHALLENGE");
          if (!pageIsEnglish(rawPage)) throw Error("NOT_ENGLISH");
          text = cleanText(htmlToText(stripHiddenContent(rawPage))) as string;
        } catch (e) { reason = e instanceof Error ? e.message.slice(0,150) : "STORED_READ_FAILED"; }
        const received = await c.rpc("svc_field_extract_prepare_v1", {
          p_id:b.id, p_lease:b.lease, p_sha:sha, p_text:text, p_error:reason,
        });
        if (received.error) return dbFail("FIELD_EXTRACT_PREPARE", b.id, received.error);
        return j({ok:received.data, reason, workerVersion:VERSION});
      }
      if (b.action === "engine_pilot_plan" || b.action === "small_provider_quotes" || b.action === "field_extract") {
        const courseRead = b.action === "field_extract";
        const quoteRead = b.action === "small_provider_quotes";
        const id = String(b.id || ""), ticket = String(b.ticket || ""), anon = Deno.env.get("SUPABASE_ANON_KEY");
        if (!anon || ![id,ticket].every(x => /^[0-9a-f-]{36}$/.test(x))) return j({ error: "PILOT_GATEWAY_UNAVAILABLE" }, 503);
        let answer: any;
        try {
          const upstream = await fetch(courseRead ? "https://studysearch-engine-pilot.techm.workers.dev/field-extract" : quoteRead ? "https://studysearch-engine-pilot.techm.workers.dev/provider-quotes" : "https://studysearch-engine-pilot.techm.workers.dev/plan", { method: "POST",
            headers: { "content-type": "application/json", apikey: anon }, body: JSON.stringify({ p_request: id, p_ticket: ticket }),
            signal: AbortSignal.timeout(110000) });
          answer = await upstream.json().catch(() => ({ error: "PILOT_RESPONSE_UNKNOWN" }));
          if (!upstream.ok && !answer?.error) answer = { error: "PILOT_HTTP_ERROR" };
        } catch { answer = { error: "PILOT_BILL_UNKNOWN" }; }
        const result = await c.rpc(courseRead ? "svc_field_extract_answer_v1" : quoteRead ? "svc_small_provider_quote_answer_v1" : "svc_engine_pilot_answer_v1", { p_request: id, p_answer: answer });
        if (result.error) return dbFail("PILOT_RECORD", id, result.error);
        return j({ ok: true, workerVersion: VERSION });
      }
      if (b.action === "restart") {
        // s1580 (DR-1, C36): a forced restart of a running job's slot, signed like a status read; the job resumes from its checkpoint
        const base = Deno.env.get("READER_BURST_URL") || "", key = Deno.env.get("READER_BURST_SIGNING_KEY") || "";
        const job = String(b.job_id || ""), slot = String(b.slot || "");
        if (!base || !key || !/^[0-9a-f-]{36}$/.test(job) || !/^reader-[0-9]{2}$/.test(slot)) return j({ ok: false, error: "BAD_RESTART" }, 400);
        const body = "{}", ts = Math.floor(Date.now() / 1000), bodySha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body))), path = `/jobs/${job}/restart`;
        const sig = await hmac(key, ["POST", path, job, String(ts), slot, bodySha].join("\n"));
        const r = await fetch(base.replace(/\/$/, "") + path, { method: "POST", body, headers: { "content-type": "application/json", "x-ss-request-id": job, "x-ss-ts": String(ts),
          "x-ss-slot": slot, "x-ss-body-sha256": bodySha, "x-ss-signature": sig } });
        return j({ ok: r.ok, gateway: r.status, answer: await r.json().catch(() => null), workerVersion: VERSION }, r.ok ? 202 : 502);
      }
      if (b.action === "probe") {
        // s1586 (v7.2 P0): a stopped job's worker claim is cleared only by the gateway's own signed status answer for that job on its slot
        const base = Deno.env.get("READER_BURST_URL") || "", key = Deno.env.get("READER_BURST_SIGNING_KEY") || "";
        const job = String(b.job_id || ""), slot = String(b.slot || "");
        if (!base || !key || !/^[0-9a-f-]{36}$/.test(job) || !/^reader-[0-9]{2}$/.test(slot)) return j({ ok: false, error: "BAD_PROBE" }, 400);
        const ts = Math.floor(Date.now() / 1000), bodySha = hex(await crypto.subtle.digest("SHA-256", new Uint8Array())), path = `/jobs/${job}`;
        const sig = await hmac(key, ["GET", path, job, String(ts), slot, bodySha].join("\n"));
        const r = await fetch(base.replace(/\/$/, "") + path, { method: "GET", headers: { "x-ss-request-id": job, "x-ss-ts": String(ts), "x-ss-slot": slot, "x-ss-body-sha256": bodySha, "x-ss-signature": sig } });
        const answer = await r.json().catch(() => ({}));
        const { data, error } = await c.rpc("svc_reader_job_stop_proof_v1", { p_job: job, p_http: r.status, p_answer: answer });
        return j({ ok: !error && !!data?.ok, gateway: r.status, answer, proof: data, workerVersion: VERSION }, 200);
      }
      if (b.action === "ops_read") {
        // s2264 (release 320 §3): the due readings of one operation and university through the signed /ops-v1 route, each verified answer stored once
        const r = await opsRead({ rpc: (fn, args) => c.rpc(fn, args), body: b, env: (k) => Deno.env.get(k), readCopy: async (path) => {
          const { data: blob, error } = await c.storage.from("evidence").download(path);
          if (error || !blob) throw Error("STORAGE_READ_FAILED");
          const head = new Uint8Array(await blob.slice(0, 2).arrayBuffer());
          return await retainedDocumentBytes(blob, head[0] === 0x1f && head[1] === 0x8b, OPS_COPY_BYTES);
        } });
        return j({ ...r.body, workerVersion: VERSION }, r.status);
      }
      if (b.action !== "dispatch") return j({ error: "UNKNOWN_ACTION" }, 400);
      const ids: string[] = (b.evidence_ids || []).map(String);
      const { data: items, error: ie } = await c.rpc("svc_reader_job_items_v1", { p_evidence: ids });
      if (ie) return j({ error: "ITEMS" }, 500);
      const settingsSha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(JSON.stringify(b.settings || {}))));
      // s1643: sign every item before the job opens; nothing is opened if no item can be signed (the dispatch queue sends it again later)
      const urls = await signAll(c.storage.from("evidence") as unknown as SignStore, (items || []).map((it: any) => String(it.storage_path)), URL_TTL_S);
      const unsigned = (items || []).filter((it: any) => !urls.has(String(it.storage_path))).map((it: any) => String(it.evidence_id));
      if ((items || []).length > 0 && unsigned.length === (items || []).length) {
        console.error(JSON.stringify({ at: "SIGN", job: b.job_id || null, unsigned: unsigned.length }));
        return j({ ok: false, refused: "SIGN_FAILED", workerVersion: VERSION }, 200);
      }
      // s1577 (DR-1): a submission names its job id first (svc_ondemand_submit_v1); the open is idempotent per job id and has no gate but the kill switch
      const openArgs = { p_route: String(b.route), p_items: (items || []).length, p_reader_version: String(b.reader_version),
        p_settings_sha256: settingsSha, p_requested_by: String(b.requested_by), p_reason: String(b.reason) };
      const { data: g, error: ge } = /^[0-9a-f-]{36}$/.test(String(b.job_id || ""))
        ? await c.rpc("svc_reader_job_open_v2", { p_job: String(b.job_id), ...openArgs })
        : await c.rpc("svc_reader_job_open_v1", openArgs);
      if (ge || g?.state !== "open") return j({ ok: false, refused: g?.refused || "GATE", workerVersion: VERSION }, 200);
      const signed = (items || []).filter((it: any) => urls.has(String(it.storage_path)))
        .map((it: any) => ({ evidence_id: it.evidence_id, sha256: it.sha256, page_url: it.page_url, provider_id: it.provider_id || null, url: urls.get(String(it.storage_path)) }));
      // s1643: an item that could not be signed is logged (finish records it as failed, receipt missing); never dropped silently
      if (unsigned.length) console.error(JSON.stringify({ at: "SIGN", job: g.job_id, unsigned: unsigned.length, evidence: unsigned.slice(0, 50) }));
      const manifest = JSON.stringify({ job_id: g.job_id, route: b.route, reader_version: b.reader_version, settings: b.settings || {}, settings_sha256: settingsSha,
        claim: claimOf(g.claim), items: signed });  // s1618 (C43): the job's claim, sent back with every callback
      const base = Deno.env.get("READER_BURST_URL") || "", key = Deno.env.get("READER_BURST_SIGNING_KEY") || "";
      if (!base || !key) return j({ ok: false, error: "NOT_CONFIGURED" }, 503);
      const ts = Math.floor(Date.now() / 1000), bodySha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(manifest)));
      const sig = await hmac(key, ["POST", "/jobs", g.job_id, String(ts), g.slot, bodySha].join("\n"));
      const r = await fetch(base.replace(/\/$/, "") + "/jobs", { method: "POST", body: manifest, headers: { "content-type": "application/json", "x-ss-request-id": g.job_id,
        "x-ss-ts": String(ts), "x-ss-slot": g.slot, "x-ss-body-sha256": bodySha, "x-ss-signature": sig } });
      if (!r.ok) {
        const { error: fe } = await c.rpc("svc_reader_job_finish_v1", { p_job: g.job_id, p_ok: false, p_wall_ms: 0, p_physical_stopped: true });
        // s1971 (ECB-1): a failed settlement is a failure of this call, visible and recoverable, never answered as success
        if (fe) { console.error(JSON.stringify({ at: "FINISH", job: g.job_id, code: (fe as any).code ?? null })); return j({ ok: false, error: "FINISH_FAILED", code: (fe as any).code ?? null, job_id: g.job_id, gateway: r.status, workerVersion: VERSION }, 500) }
      }
      // s1971 (ECB-1): a 409 is "no free slot" (or another reader build): the dispatch goes back to the existing dispatch queue as a new job, so its pages
      // are read later; the failed job keeps its receipt. Only a confirmed re-queue is answered 200; a failed one keeps a failure status (S3-Release-QA,
      // SS-Programme-Control #3315): an error 502, the re-queue limit reached 429 (a terminal hold), any other refusal 502.
      // s1977 (COORD-S1 #3354): only the gateway's SLOT_BUSY is re-queued. BUILD_MISMATCH (the job pins another reader build) and any other refusal
      // are a terminal failure of this job, kept with its receipt; a retry would be refused the same way
      const refusal = r.status === 409 ? String((await r.clone().json().catch(() => ({})))?.error || "") : ""
      if (r.status === 409 && refusal !== "SLOT_BUSY")
        return j({ ok: false, error: refusal === "BUILD_MISMATCH" ? "BUILD_MISMATCH" : "GATEWAY_REFUSED", gateway_error: refusal || null, terminal: true, job_id: g.job_id, gateway: r.status, workerVersion: VERSION }, 409);
      if (r.status === 409) {
        const { data: rq, error: re } = await c.rpc("svc_reader_job_slot_busy_v1", { p_job: g.job_id });
        if (re) { console.error(JSON.stringify({ at: "SLOT_BUSY_REQUEUE", job: g.job_id, code: (re as any).code ?? null })); return j({ ok: false, slot_busy: true, error: "SLOT_BUSY_REQUEUE_FAILED", code: (re as any).code ?? null, job_id: g.job_id, gateway: r.status, workerVersion: VERSION }, 502) }
        if (rq?.ok === true) return j({ ok: false, slot_busy: true, slot_busy_requeued: true, requeued: rq, job_id: g.job_id, slot: g.slot, items: signed.length, gateway: r.status, workerVersion: VERSION }, 200);
        return j({ ok: false, slot_busy: true, error: rq?.code === "REQUEUE_LIMIT" ? "SLOT_BUSY_EXHAUSTED" : "SLOT_BUSY_REQUEUE_REFUSED", requeued: rq ?? null, job_id: g.job_id, gateway: r.status, workerVersion: VERSION }, rq?.code === "REQUEUE_LIMIT" ? 429 : 502);
      }
      return j({ ok: r.ok, job_id: g.job_id, slot: g.slot, items: signed.length, unsigned: unsigned.length, gateway: r.status, workerVersion: VERSION }, r.ok ? 202 : 502);
    }
    // a callback from the container's Durable Object
    const job = req.headers.get("x-ss-job") || "", ts = Number(req.headers.get("x-ss-ts") || 0);
    const bodySha = (req.headers.get("x-ss-body-sha256") || "").toLowerCase(), sig = (req.headers.get("x-ss-signature") || "").toLowerCase();
    const key = Deno.env.get("READER_CALLBACK_KEY") || "";
    if (!key || !/^[0-9a-f-]{36}$/.test(job) || !/^[0-9a-f]{64}$/.test(sig) || !Number.isFinite(ts) || Math.abs(Date.now() / 1000 - ts) > SKEW_S) return j({ error: "UNAUTHORISED" }, 401);
    if (hex(await crypto.subtle.digest("SHA-256", raw)) !== bodySha) return j({ error: "BODY_HASH" }, 400);
    if (!safeEqual(await hmac(key, ["POST", "/ondemand-reader-callback", job, String(ts), bodySha].join("\n")), sig)) return j({ error: "UNAUTHORISED" }, 401);
    const b = JSON.parse(new TextDecoder().decode(raw) || "{}");
    if (b.action === "results") {
      const results = withClaim(cleanText(b.results || []) as any[], b.claim) as any[];
      const { data, error } = await c.rpc("svc_reader_job_results_v1", { p_job: job, p_results: results });
      if (!error) return j(data);
      if (!String(error.code || "").startsWith("22") || !Array.isArray(results) || !results.length) return dbFail("RESULTS", job, error);
      // s1600: a data error (class 22) is the content, not the platform: each item is recorded alone and one the store still refuses is
      // recorded as failed (UNSTORABLE_OUTPUT, no output), so the container moves on instead of retrying it
      const acked: string[] = []; let last: any = null;
      for (const r of results) {
        let a = await c.rpc("svc_reader_job_results_v1", { p_job: job, p_results: [r] });
        if (a.error && String(a.error.code || "").startsWith("22")) a = await c.rpc("svc_reader_job_results_v1", { p_job: job, p_results: [{ evidence_id: r?.evidence_id,
          status: "failed", error: "UNSTORABLE_OUTPUT", wall_ms: Number(r?.wall_ms) || 0, sha256: r?.sha256, reader_build: r?.reader_build, ...(r?.claim ? { claim: r.claim } : {}) }] });
        if (a.error) return dbFail("RESULTS", job, a.error);
        last = a.data; if (Array.isArray(a.data?.acked)) acked.push(...a.data.acked);
      }
      return j({ ...(last || {}), ok: true, acked });
    }
    if (b.action === "heartbeat") { const { data, error } = await c.rpc("svc_reader_job_heartbeat_v1", { p_job: job }); return error ? dbFail("HEARTBEAT", job, error) : j(data) }
    if (b.action === "finish") {
      const { data, error } = await c.rpc("svc_reader_job_finish_v1", { p_job: job, p_ok: !!b.ok, p_wall_ms: Number(b.wall_ms) || 0, p_physical_stopped: b.physical_stopped !== false });
      return error ? dbFail("FINISH", job, error) : j(data);
    }
    return j({ error: "UNKNOWN_ACTION" }, 400);
  } catch {
    return j({ error: "FAILED", workerVersion: VERSION }, 500);
  }
});
