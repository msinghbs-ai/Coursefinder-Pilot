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
import { signAll, type SignStore } from "./sign.ts";
import { createRemoteJWKSet, jwtVerify } from "npm:jose@6.1.0";
const githubIssuer = "https://token.actions.githubusercontent.com";
const githubKeys = createRemoteJWKSet(new URL(githubIssuer + "/.well-known/jwks"));

const VERSION = "ondemand-reader-callback-v1.5.2";  // v1.5.2 (s1643): items are signed in batches before the job opens; an item that cannot be signed is logged and counted, never dropped silently; v1.5.1 (s1637): a database error on results, heartbeat or finish is logged with its code and the job, and the 500 names the code; v1.5.0 (s1618, C43): the manifest carries the job's claim and each result carries the callback's claim; v1.4.0 (s1600): results cleaned of NUL and lone surrogates, an unstorable item recorded as failed; v1.3.0 (s1586): stop-proof probe action; v1.2.0 (s1580): forced restart action; v1.1.0 (s1577, DR-1): submissions name their job id, items their university
const SKEW_S = 300;               // fixed: callback signature time window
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
    const nomination = req.headers.get("x-ss-reader-nomination");
    if (nomination) {
      const token = await jwtVerify(nomination, githubKeys, { algorithms: ["RS256"], issuer: githubIssuer,
        audience: "studysearch-reader-stage", requiredClaims: ["exp", "iat", "nbf", "sub"] }).catch(() => null);
      const claims = token?.payload;
      if (!claims || claims.repository_id !== "1330265111" || claims.repository_owner_id !== "305823770"
        || claims.workflow_ref !== "msinghbs-ai/Coursefinder-Pilot/.github/workflows/cloudflare-reader-stage.yml@refs/heads/main"
        || claims.ref !== "refs/heads/main" || claims.event_name !== "workflow_dispatch" || typeof claims.sha !== "string"
        || !/^[0-9a-f]{40}$/.test(claims.sha)) return j({ error: "UNAUTHORISED" }, 401);
      const build = claims.sha.slice(0, 12);
      const trial = await c.rpc("svc_reader_build_trial_v1", { p_build: build, p_reason: "D60 nomination from GitHub deployment " + claims.run_id });
      if (trial.error) return dbFail("D60_NOMINATE", build, trial.error);
      return j(trial.data, trial.data?.candidate === build && trial.data?.run ? 200 : 409);
    }
    if (req.headers.get("x-ss-d60-verify") === "1") {
      if (raw.byteLength > 1024) return j({ error: "BODY_SIZE" }, 413); // fixed: signed reader headers only
      const { build, signed, sig } = JSON.parse(new TextDecoder().decode(raw));
      const root = Deno.env.get("READER_BURST_SIGNING_KEY");
      if (!root || !/^[0-9a-f]{12}$/.test(build) || typeof signed !== "string" || !/^[0-9a-f]{64}$/.test(sig)) return j({ error: "UNAUTHORISED" }, 401);
      const key = await hmac(root, "D60 dispatch " + build);
      if (!safeEqual(await hmac(key, signed), sig)) return j({ error: "UNAUTHORISED" }, 401);
      return j({ ok: true, build });
    }
    const nonce = (req.headers.get("x-cf-run-nonce") || "").trim();
    if (nonce) {
      const { data: ok } = await c.rpc("svc_pilot_consume_nonce", { p_function: "ondemand-reader-callback", p_nonce: nonce });
      if (!ok) return j({ error: "UNAUTHORISED" }, 401);
      const b = JSON.parse(new TextDecoder().decode(raw) || "{}");
      // Bind each dispatch to its pool once. Probes and restarts use that same pool after a later build switch.
      async function transport(job: string, action: string) {
        const root = Deno.env.get("READER_BURST_SIGNING_KEY") || "";
        const active = Deno.env.get("READER_BURST_URL") || "";
        const t = await c.rpc("svc_reader_transport_v1", { p_job: job, p_action: action });
        if (t.error || !t.data || !root || !active) throw new Error("READER_TRANSPORT_UNAVAILABLE");
        const build = t.data.versioned_build;
        if (!build) return { base: active, key: root, build: null };
        if (!/^[0-9a-f]{12}$/.test(build)) throw new Error("READER_BUILD_INVALID");
        return { base: "https://studysearch-reader-" + build + ".techm.workers.dev", key: await hmac(root, "D60 dispatch " + build), build };
      }
      if (b.action === "restart") {
        // s1580 (DR-1, C36): a forced restart of a running job's slot, signed like a status read; the job resumes from its checkpoint
        const job = String(b.job_id || ""), slot = String(b.slot || "");
        const { base, key } = await transport(job, b.action);
        if (!base || !key || !/^[0-9a-f-]{36}$/.test(job) || !/^reader-[0-9]{2}$/.test(slot)) return j({ ok: false, error: "BAD_RESTART" }, 400);
        const body = "{}", ts = Math.floor(Date.now() / 1000), bodySha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body))), path = `/jobs/${job}/restart`;
        const sig = await hmac(key, ["POST", path, job, String(ts), slot, bodySha].join("\n"));
        const r = await fetch(base.replace(/\/$/, "") + path, { method: "POST", body, headers: { "content-type": "application/json", "x-ss-request-id": job, "x-ss-ts": String(ts),
          "x-ss-slot": slot, "x-ss-body-sha256": bodySha, "x-ss-signature": sig } });
        return j({ ok: r.ok, gateway: r.status, answer: await r.json().catch(() => null), workerVersion: VERSION }, r.ok ? 202 : 502);
      }
      if (b.action === "probe") {
        // s1586 (v7.2 P0): a stopped job's worker claim is cleared only by the gateway's own signed status answer for that job on its slot
        const job = String(b.job_id || ""), slot = String(b.slot || "");
        const { base, key } = await transport(job, b.action);
        if (!base || !key || !/^[0-9a-f-]{36}$/.test(job) || !/^reader-[0-9]{2}$/.test(slot)) return j({ ok: false, error: "BAD_PROBE" }, 400);
        const ts = Math.floor(Date.now() / 1000), bodySha = hex(await crypto.subtle.digest("SHA-256", new Uint8Array())), path = `/jobs/${job}`;
        const sig = await hmac(key, ["GET", path, job, String(ts), slot, bodySha].join("\n"));
        const r = await fetch(base.replace(/\/$/, "") + path, { method: "GET", headers: { "x-ss-request-id": job, "x-ss-ts": String(ts), "x-ss-slot": slot, "x-ss-body-sha256": bodySha, "x-ss-signature": sig } });
        const answer = await r.json().catch(() => ({}));
        const { data, error } = await c.rpc("svc_reader_job_stop_proof_v1", { p_job: job, p_http: r.status, p_answer: answer });
        return j({ ok: !error && !!data?.ok, gateway: r.status, answer, proof: data, workerVersion: VERSION }, 200);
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
      const contexts = new Map<string, { provider_hosts: string[]; site_years: unknown[] }>();
      if (["fields_v1", "page_text_v1", "crawl_page", "reparse"].includes(b.route)) {
        for (const id of new Set<string>((items || []).map((it: any) => it.provider_id).filter(Boolean))) {
          const mapping = b.settings?.mappings?.[id] || b.settings?.mapping || {};
          const ctx = await c.rpc("svc_reader_provider_context_v1", { p_provider: id, p_mapping: mapping });
          if (ctx.error) return dbFail("READER_PROVIDER_CONTEXT", b.job_id, ctx.error);
          contexts.set(id, ctx.data);
        }
      }
      const openArgs = { p_route: String(b.route), p_items: (items || []).length, p_reader_version: String(b.reader_version),
        p_settings_sha256: settingsSha, p_requested_by: String(b.requested_by), p_reason: String(b.reason) };
      const { data: g, error: ge } = /^[0-9a-f-]{36}$/.test(String(b.job_id || ""))
        ? await c.rpc("svc_reader_job_open_v2", { p_job: String(b.job_id), ...openArgs })
        : await c.rpc("svc_reader_job_open_v1", openArgs);
      if (ge || g?.state !== "open") return j({ ok: false, refused: g?.refused || "GATE", workerVersion: VERSION }, 200);
      const signed = (items || []).filter((it: any) => urls.has(String(it.storage_path)))
        .map((it: any) => ({ evidence_id: it.evidence_id, sha256: it.sha256, page_url: it.page_url, provider_id: it.provider_id || null, ...contexts.get(it.provider_id), url: urls.get(String(it.storage_path)) }));
      // s1643: an item that could not be signed is logged (finish records it as failed, receipt missing); never dropped silently
      if (unsigned.length) console.error(JSON.stringify({ at: "SIGN", job: g.job_id, unsigned: unsigned.length, evidence: unsigned.slice(0, 50) }));
      const { base, key, build } = await transport(g.job_id, "dispatch");
      const callbackRoot = Deno.env.get("READER_CALLBACK_KEY");
      if (build && !callbackRoot) return j({ error: "CALLBACK_NOT_CONFIGURED" }, 503);
      if (build) {
        const pin = /@([a-f0-9]{12})$/.exec(b.reader_version)?.[1];
        if (pin && pin !== build) return j({ error: "BUILD_MISMATCH" }, 409);
      }
      const manifest = JSON.stringify({ ...(build ? { callback_key: await hmac(callbackRoot!, "D60 callback " + build + " " + g.job_id) } : {}), job_id: g.job_id, route: b.route, reader_version: build && !b.reader_version.endsWith("@" + build) ? b.reader_version + "@" + build : b.reader_version, settings: b.settings || {}, settings_sha256: settingsSha,
        claim: claimOf(g.claim), items: signed });  // s1618 (C43): the job's claim, sent back with every callback
      if (!base || !key) return j({ ok: false, error: "NOT_CONFIGURED" }, 503);
      const ts = Math.floor(Date.now() / 1000), bodySha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(manifest)));
      const sig = await hmac(key, ["POST", "/jobs", g.job_id, String(ts), g.slot, bodySha].join("\n"));
      const r = await fetch(base.replace(/\/$/, "") + "/jobs", { method: "POST", body: manifest, headers: { "content-type": "application/json", "x-ss-request-id": g.job_id,
        "x-ss-ts": String(ts), "x-ss-slot": g.slot, "x-ss-body-sha256": bodySha, "x-ss-signature": sig } });
      if (!r.ok) await c.rpc("svc_reader_job_finish_v1", { p_job: g.job_id, p_ok: false, p_wall_ms: 0, p_physical_stopped: true });
      return j({ ok: r.ok, job_id: g.job_id, slot: g.slot, items: signed.length, unsigned: unsigned.length, gateway: r.status, workerVersion: VERSION }, r.ok ? 202 : 502);
    }
    // a callback from the container's Durable Object
    const job = req.headers.get("x-ss-job") || "", ts = Number(req.headers.get("x-ss-ts") || 0);
    const bodySha = (req.headers.get("x-ss-body-sha256") || "").toLowerCase(), sig = (req.headers.get("x-ss-signature") || "").toLowerCase();
    const root = Deno.env.get("READER_CALLBACK_KEY") || "";
    const build = req.headers.get("x-ss-reader-build");
    if (build && (!root || !/^[0-9a-f]{12}$/.test(build))) return j({ error: "UNAUTHORISED" }, 401);
    const key = build ? await hmac(root, "D60 callback " + build + " " + job) : root;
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
