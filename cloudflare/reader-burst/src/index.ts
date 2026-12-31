// studysearch-reader-burst gateway and ReaderContainer (CF-247 s1320, S1-Build, 27 Nov 2026). PREPARED, NOT DEPLOYED: HELD:DEPLOYMENT_APPROVAL.
// M3 Cloudflare Containers runbook v1.0 §4, §5.2 and §7.
//   - The gateway checks a signed request before anything starts: HMAC-SHA256 over method, path, request id, time, slot and body hash,
//     with the shared key READER_BURST_SIGNING_KEY (a Worker secret, set at deployment; the trusted caller in Supabase keeps the other copy).
//     A wrong signature, an old time, a reused request id, an unknown slot or an oversize body is refused and no container is started.
//   - The slot is one of the named slots in READER_SLOTS (reader-01 to reader-04, s1512). The caller reserves the slot under the
//     platform's existing lease; this Worker never derives a name from a provider or request id, and never queues or schedules work.
//   - The container has no internet access. The caller streams the stored copy's bytes; the container proves the hash and returns the
//     existing readers' result (supabase/functions/coverage-sweep/pdf.ts and entry-pdf-scope.ts). It writes nothing anywhere.
//   - Durable Object SQLite state holds only replay ids for this instance, never platform work.
import { DurableObject } from "cloudflare:workers";
import { SUMMARY_MODEL, courseTextPage, summarise } from "./summary.ts";
import { startKeepAlive } from "./keepalive.ts";
import { AWARD_TIMEOUT_MS, readAward } from "./award.ts";  // PR B: route scholarship_award_v1 (stored page text, model gateway)
import { requestFingerprint, sign } from "../container/ops/op-contract.ts";  // Untether-Core C1: the signed answer of /ops-v1
import { UNIFINDER_TIMEOUT_MS, authorItem } from "./unifinder.ts";  // PR I: route unifinder_v1 (stored page texts, model gateway)

type Env = { READER_CONTAINER: DurableObjectNamespace<ReaderContainer>; READER_BURST_SIGNING_KEY: string; READER_SLOTS: string; IDLE_MS: string; MAX_BODY_BYTES: string; MAX_PAGES: string; SIG_SKEW_S: string;
  READER_CALLBACK_URL?: string; READER_CALLBACK_KEY?: string; JOB_CHUNK_MS?: string; READER_BUILD?: string; READER_CODE?: string;
  MODEL_GATEWAY?: { fetch: (u: string, i?: RequestInit) => Promise<Response> } };  // s1605: service binding to studysearch-model-gateway (holds the model key)
// s1575 (D8, Platform Admin 3 Dec 2026 14:36): asynchronous batch jobs. POST /jobs (signed manifest: job id, route, reader version, settings snapshot,
// items with evidence id, content SHA-256 and a short-lived read-only signed storage URL for that one object) starts a job in the slot's Durable Object,
// which runs it in chunks with alarms and checkpoints after every item; GET /jobs/<id> (signed) gives its status. Results go back through a signed
// callback (ondemand-reader-callback); an item is done only when the callback accepted it, so a lost callback leaves it due. The container still has no
// internet and no credential: the Durable Object fetches the one signed object and hands the bytes over.

const PORT = 8080;            // fixed: the container's internal server port
const DELIVERY_TRIES = 20;    // fixed (s1586): a result callback is retried this many times (5 s apart) before the item is reported lost; a delivery guard
const READY_TRIES = 30;       // fixed: readiness polls after start (each 1 s), a start guard, not an operational value
const STOP_TRIES = 20;        // fixed: polls (each 0.5 s) for a replaced container to stop (s1999), a stop guard, not an operational value
// s1640 (COORD-20261205-121 (2)): a model call that has not answered in this time is abandoned and recorded as MODEL_TIMEOUT. Answers take 5 to 25 s;
// on 5 Dec stalled answers came back after 50 to 191 s with 1 to 24 tokens (UNREADABLE_ANSWER) and held the job past its claim lease
const MODEL_TIMEOUT_MS = 60000;  // fixed: an API time-out (G2 keeps these in code)
// s1618 (C43, COORD-20261205-011 (3)): claim fencing. The manifest carries the job's claim (claim_id, generation); every callback sends the claim this
// Durable Object holds, and each heartbeat answer's "current" claim (renewed or not) replaces it before any result is sent. The platform refuses a
// result whose claim is not the job's current one (CLAIM_STALE, CLAIM_WRONG_GENERATION, CLAIM_RECLAIMED); a refused item is not acknowledged.
export type Claim = { claim_id: string; generation: number };
export function claimOf(v: unknown): Claim | null {
  const c = v as any;
  if (!c || typeof c !== "object" || !/^[0-9a-f-]{36}$/.test(String(c.claim_id || "")) || !/^[0-9]{1,18}$/.test(String(c.generation ?? ""))) return null;
  return { claim_id: String(c.claim_id), generation: Number(c.generation) };
}
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const refuse = (code: number, error: string, rid = "") => Response.json({ ok: false, error, request_id: rid }, { status: code });
// s1600 (Platform Admin 4 Dec 2026 10:51, item 0): a page can carry a NUL character (La Trobe prints one after "Learning mode"). The platform's
// jsonb store refuses "\u0000", so the result callback answered 500 and the item was retried 20 times, 5 s apart, before it was reported lost: the
// "fixed 2 minute" gaps of job be13cf0f (59 La Trobe items, 1,180 refused callbacks). Every string of a result is cleaned before it is sent:
// NUL and unpaired UTF-16 surrogates are removed. Nothing else in the text changes.
export function cleanText(v: unknown): unknown {
  if (typeof v === "string") return v.replace(/\u0000/g, "").replace(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/g, "");
  if (Array.isArray(v)) return v.map(cleanText);
  if (v && typeof v === "object") return Object.fromEntries(Object.entries(v as Record<string, unknown>).map(([k, x]) => [cleanText(k) as string, cleanText(x)]));
  return v;
}
// s1600 (item 0): a job may pin the reader build it was qualified on. The submit's reader version carries it after "@" (for example
// "fields-v1@f04bad379a1b"); a gateway running another build refuses the job (BUILD_MISMATCH) before any item is read.
// CF-247 s1999 Engine-ReaderImageBuildBinding (Platform Admin approval by name, 17 Dec 2026 23:13): a slot's container is the image of the deployment
// that started it, and a deploy does not stop a running container. A container started under another build, or with no recorded build, is stale:
// it is replaced before the next item or request, never in the middle of one, so every result's reader_build names the image that read it.
export function staleContainer(running: boolean, recordedBuild: string | null | undefined, wantBuild: string): boolean {
  return running && (recordedBuild ?? null) !== wantBuild
}
export function pinnedBuild(readerVersion: unknown): string | null {
  const m = String(readerVersion || "").match(/@([0-9a-f]{12})$/);
  return m ? m[1] : null;
}
// CF-247 s2008 Engine-ReaderGateMaintenance MAINT-05 (PC-V743-AU53-03 hold): the image is compared, never assumed. The deploy builds the image once
// and passes the code hash it reports (READER_CODE); a container answers only when its own /health code equals that expected hash. An unset,
// unknown or different hash refuses (fail closed), and the result names the build and code the slot recorded for the container that read it.
export function imageMatches(expectedCode: unknown, actualCode: unknown): boolean {
  const e = String(expectedCode ?? ""), a = String(actualCode ?? "");
  return /^[0-9a-f]{16}$/.test(e) && e === a;
}
// s2008: a job resumed by an alarm runs only on the build it started under (or the build it pins); after a deploy it is stopped, never read on
export function resumeAllowed(manifest: { reader_version?: unknown; started_build?: unknown } | null | undefined, build: string): boolean {
  const pin = pinnedBuild(manifest?.reader_version), started = String(manifest?.started_build ?? "");
  if (pin && pin !== build) return false;
  return started === "" ? !!pin && pin === build : started === build;
}

async function hmac(key: string, msg: string): Promise<string> {
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(msg)));
}
function same(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url);
    // s1571: two signed routes: /process (stored PDF) and /fields-v1 (stored page capture read with a university mapping, domain ondemand)
    // s1575: and /jobs (POST a job manifest) and /jobs/<id> (GET its status), signed the same way (a GET signs the hash of an empty body)
    const isStatus = req.method === "GET" && /^\/jobs\/[0-9a-f-]{36}$/.test(url.pathname);
    // s1580 (DR-1, C36): POST /jobs/<id>/restart, signed the same way: kills the slot's container and resets its Durable Object; the job resumes
    // from its checkpoint at the next alarm
    const isRestart = req.method === "POST" && /^\/jobs\/[0-9a-f-]{36}\/restart$/.test(url.pathname);
    // Untether-Core C1: POST /ops-v1, one read operation on one stored copy, signed the same way; its answer is signed by this gateway
    const isOp = req.method === "POST" && url.pathname === "/ops-v1";
    if (!isStatus && !isRestart && !isOp && (req.method !== "POST" || !["/process", "/fields-v1", "/jobs"].includes(url.pathname))) return refuse(404, "NOT_FOUND");
    const rid = req.headers.get("x-ss-request-id") || "", ts = Number(req.headers.get("x-ss-ts") || 0), slot = req.headers.get("x-ss-slot") || "";
    const bodySha = (req.headers.get("x-ss-body-sha256") || "").toLowerCase(), sig = (req.headers.get("x-ss-signature") || "").toLowerCase();
    if (!env.READER_BURST_SIGNING_KEY) return refuse(503, "NOT_CONFIGURED", rid);
    if (!/^[0-9a-f-]{36}$/.test(rid) || !/^[0-9a-f]{64}$/.test(bodySha) || !/^[0-9a-f]{64}$/.test(sig)) return refuse(401, "UNAUTHENTICATED", rid);
    if (!Number.isFinite(ts) || Math.abs(Date.now() / 1000 - ts) > Number(env.SIG_SKEW_S)) return refuse(401, "UNAUTHENTICATED", rid);
    if (!env.READER_SLOTS.split(",").map((s) => s.trim()).includes(slot)) return refuse(403, "SLOT_NOT_PERMITTED", rid);
    const want = await hmac(env.READER_BURST_SIGNING_KEY, [req.method === "GET" ? "GET" : "POST", url.pathname, rid, String(ts), slot, bodySha].join("\n"));
    if (!same(want, sig)) return refuse(401, "UNAUTHENTICATED", rid);
    const len = Number(req.headers.get("content-length") || 0);
    if (!isStatus && (!len || len > Number(env.MAX_BODY_BYTES))) return refuse(413, "BODY_SIZE", rid);  // a status GET has no body
    const body = await req.arrayBuffer();
    if (body.byteLength !== len || hex(await crypto.subtle.digest("SHA-256", body)) !== bodySha) return refuse(400, "BODY_HASH", rid);
    // only now is the slot's Durable Object (and so its container) reached
    if (isStatus) return env.READER_CONTAINER.getByName(slot).jobStatus(url.pathname.split("/")[2]);
    if (isRestart) return env.READER_CONTAINER.getByName(slot).restartJob(url.pathname.split("/")[2]);
    if (url.pathname === "/jobs") return env.READER_CONTAINER.getByName(slot).startJob(rid, body);
    return env.READER_CONTAINER.getByName(slot).process(rid, body, req.headers.get("x-ss-source-sha256") || "", Number(env.MAX_PAGES), Number(env.IDLE_MS), url.pathname);
  },
};

export class ReaderContainer extends DurableObject<Env> {
  private starting: Promise<void> | null = null;
  private busy = false;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.blockConcurrencyWhile(async () => {
      ctx.storage.sql.exec("create table if not exists seen (rid text primary key, at integer not null)");
      // s1575: the job checkpoint lives here (instance state of this slot only); the platform record is pipeline.reader_jobs and reader_job_results
      ctx.storage.sql.exec("create table if not exists jobs (id text primary key, manifest text not null, state text not null, started integer not null, active_ms integer not null default 0)");
      ctx.storage.sql.exec("create table if not exists items (job text not null, idx integer not null, state text not null, tries integer not null default 0, primary key (job, idx))");
      // s1999: the build (and the image's own code hash) the slot's running container was started under
      ctx.storage.sql.exec("create table if not exists slot_build (k text primary key, build text not null, code text, at integer not null)");
    });
  }

  private slotRecord(): { build: string; code: string } | null {
    const row = this.ctx.storage.sql.exec("select build, code from slot_build where k = 'container'").toArray()[0] as any;
    return row ? { build: String(row.build), code: String(row.code ?? "") } : null;
  }

  private recordedBuild(): string | null {
    const row = this.ctx.storage.sql.exec("select build from slot_build where k = 'container'").toArray()[0] as any;
    return row ? String(row.build) : null;
  }

  // s1999: replace a container that another build started (or that no record names) before the next item or request; in-flight work is never cut
  private async bindBuild(): Promise<void> {
    const c = this.ctx.container;
    if (!c || !staleContainer(c.running, this.recordedBuild(), String(this.env.READER_BUILD || "unknown"))) return;
    try { await c.destroy("reader build changed (s1999)") } catch { /* already stopped */ }
    for (let i = 0; i < STOP_TRIES && c.running; i++) await new Promise((r) => setTimeout(r, 500));  // fixed: wait for the old container to stop
    // s2008: a container that did not stop keeps its record and nothing is read on it (fail closed)
    if (c.running) throw new Error("CONTAINER_NOT_REPLACED");
    this.ctx.storage.sql.exec("delete from slot_build where k = 'container'");
    this.starting = null;
  }

  private async ready(idleMs: number): Promise<void> {
    const c = this.ctx.container!;
    const fresh = !c.running, want = String(this.env.READER_BUILD || "unknown");
    // s2008: a running container is used only when this slot recorded it under this build with the expected image code
    if (!fresh) {
      const sb = this.slotRecord();
      if (!sb || sb.build !== want) throw new Error("CONTAINER_BUILD_UNBOUND");
      if (!imageMatches(this.env.READER_CODE, sb.code)) throw new Error("IMAGE_CODE_MISMATCH");
    }
    if (fresh) c.start({ image: c.images.reader, instance: "standard-3", enableInternet: false } as any);
    await c.setInactivityTimeout(idleMs);
    for (let i = 0; i < READY_TRIES; i++) {
      try {
        const r = await c.getTcpPort(PORT).fetch("http://reader/health");
        if (r.ok) {
          // s1999: a container this slot started is recorded with the build that started it and the code hash the image reports
          // s2008: only a container this slot started is recorded, and only when its image code equals the expected one; otherwise it is stopped
          if (fresh) {
            const h: any = await r.json().catch(() => ({}));
            if (!imageMatches(this.env.READER_CODE, h?.code)) {
              try { await c.destroy("image code mismatch (s2008)") } catch { /* already stopped */ }
              throw new Error("IMAGE_CODE_MISMATCH");
            }
            this.ctx.storage.sql.exec("insert into slot_build (k, build, code, at) values ('container', ?, ?, ?) on conflict (k) do update set build = excluded.build, code = excluded.code, at = excluded.at",
              want, String(h.code), Date.now());
          }
          return;
        }
      } catch { /* not listening yet */ }
      await new Promise((r) => setTimeout(r, 1000));
    }
    throw new Error("CONTAINER_NOT_READY");
  }

  async process(rid: string, body: ArrayBuffer, sourceSha: string, maxPages: number, idleMs: number, route = "/process"): Promise<Response> {
    if (!/^[0-9a-f]{64}$/.test(sourceSha)) return refuse(400, "SOURCE_HASH", rid);
    const seen = this.ctx.storage.sql.exec("select 1 from seen where rid = ?", rid).toArray();
    if (seen.length) return refuse(409, "REPLAYED", rid);
    if (this.busy) return refuse(409, "SLOT_BUSY", rid);          // one active job per slot; the caller's lease decides what waits
    this.ctx.storage.sql.exec("insert into seen (rid, at) values (?, ?)", rid, Date.now());
    this.ctx.storage.sql.exec("delete from seen where at < ?", Date.now() - 86_400_000);  // fixed: replay ids kept one day, instance state only
    this.busy = true;
    try {
      await this.bindBuild();  // s1999
      this.starting ??= this.ready(idleMs).finally(() => { this.starting = null });
      await this.starting;
      const r = await this.ctx.container!.getTcpPort(PORT).fetch("http://reader" + (route === "/fields-v1" || route === "/ops-v1" ? route : "/process"), {
        method: "POST", body, headers: { "x-ss-request-id": rid, "x-ss-source-sha256": sourceSha, "x-ss-max-pages": String(maxPages) },
      });
      // Untether-Core C1: an operation's answer is signed here with the gateway's key (the container holds none); the trusted caller verifies it
      // with its copy, so a changed byte of the result, its spans, evidence, rules or build fails verification
      if (route === "/ops-v1") {
        // the answer must name the exact request this gateway forwarded (PC 06:16): anything else is refused, never signed
        const answer = await r.json();
        let expected = "";
        try { expected = await requestFingerprint(JSON.parse(new TextDecoder().decode(body))); } catch { /* an unreadable body has no fingerprint */ }
        if (!expected || answer?.request?.fingerprint !== expected) return refuse(502, "OP_REQUEST_MISMATCH", rid);
        return Response.json(await sign(answer, this.env.READER_BURST_SIGNING_KEY), { status: r.status });
      }
      return new Response(r.body, { status: r.status, headers: { "content-type": "application/json" } });
    } catch (e) {
      return refuse(502, String((e as Error).message || "CONTAINER_ERROR").slice(0, 80), rid);
    } finally {
      this.busy = false;
    }
  }

  // ---- s1575 batch jobs -------------------------------------------------------------------------------------------------------------------------
  private async callback(action: string, job: string, payload: unknown, claim: Claim | null = null): Promise<any> {
    const url = this.env.READER_CALLBACK_URL || "", key = this.env.READER_CALLBACK_KEY || "";
    if (!url || !key) throw new Error("CALLBACK_NOT_CONFIGURED");
    const body = JSON.stringify({ action, job_id: job, ...(payload as object), ...(claim ? { claim } : {}) }), ts = Math.floor(Date.now() / 1000);
    const bodySha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body)));
    const sig = await hmac(key, ["POST", "/ondemand-reader-callback", job, String(ts), bodySha].join("\n"));
    const r = await fetch(url, { method: "POST", body, headers: { "content-type": "application/json", "x-ss-job": job, "x-ss-ts": String(ts), "x-ss-body-sha256": bodySha, "x-ss-signature": sig } });
    if (!r.ok) throw new Error(`CALLBACK_HTTP_${r.status}`);
    return r.json();
  }

  async startJob(rid: string, body: ArrayBuffer): Promise<Response> {
    let m: any;
    try { m = JSON.parse(new TextDecoder().decode(body)) } catch { return refuse(400, "MANIFEST", rid) }
    if (!/^[0-9a-f-]{36}$/.test(String(m?.job_id || "")) || !Array.isArray(m?.items) || !m.items.length) return refuse(400, "MANIFEST", rid);
    const known = this.ctx.storage.sql.exec("select state from jobs where id = ?", m.job_id).toArray();
    if (known.length) return Response.json({ ok: true, job_id: m.job_id, state: known[0].state, repeat: true });  // idempotent per job id
    if (this.ctx.storage.sql.exec("select 1 from jobs where state = 'running'").toArray().length) return refuse(409, "SLOT_BUSY", rid);
    const pin = pinnedBuild(m.reader_version);
    if (pin && pin !== String(this.env.READER_BUILD || "")) return refuse(409, "BUILD_MISMATCH", rid);  // s1600: the job runs only on the build it pins
    m.started_build = String(this.env.READER_BUILD || "");  // s2008: a resumed job is bound to the build it started under
    this.ctx.storage.sql.exec("insert into jobs (id, manifest, state, started) values (?, ?, 'running', ?)", m.job_id, JSON.stringify(m), Date.now());
    m.items.forEach((_: unknown, i: number) => this.ctx.storage.sql.exec("insert into items (job, idx, state) values (?, ?, 'due')", m.job_id, i));
    await this.ctx.storage.setAlarm(Date.now() + 100);
    return Response.json({ ok: true, job_id: m.job_id, state: "running", items: m.items.length }, { status: 202 });
  }

  // s1580 (DR-1, C36): a forced restart, as a crash would do it: the container process is destroyed and the Durable Object instance reset; the
  // checkpoint (jobs, items) and the alarm are kept in storage, so the job resumes at the next alarm and no done item is read again
  async restartJob(id: string): Promise<Response> {
    const j = this.ctx.storage.sql.exec("select state from jobs where id = ?", id).toArray();
    if (!j.length) return refuse(404, "NOT_FOUND");
    const done = (this.ctx.storage.sql.exec("select count(*) n from items where job = ? and state = 'done'", id).toArray()[0] as any).n;
    await this.ctx.storage.setAlarm(Date.now() + 2000);  // fixed: the resume point after the reset
    try { if (this.ctx.container?.running) await this.ctx.container.destroy("forced restart") } catch { /* already stopped */ }
    setTimeout(() => this.ctx.abort("forced restart (s1580)"), 50);  // fixed: let this answer leave first
    return Response.json({ ok: true, job_id: id, state: j[0].state, done_before: done, restart: "container destroyed; instance reset" }, { status: 202 });
  }

  async jobStatus(id: string): Promise<Response> {
    const j = this.ctx.storage.sql.exec("select state, started, active_ms from jobs where id = ?", id).toArray();
    if (!j.length) return refuse(404, "NOT_FOUND");
    const c = Object.fromEntries(this.ctx.storage.sql.exec("select state, count(*) n from items where job = ? group by state", id).toArray().map((r: any) => [r.state, r.n]));
    const sb: any = this.ctx.storage.sql.exec("select build, code, at from slot_build where k = 'container'").toArray()[0] ?? null;  // s1999
    return Response.json({ ok: true, job_id: id, state: j[0].state, active_ms: j[0].active_ms, items: c,
      container: sb ? { build: sb.build, code: sb.code, started_at: sb.at } : null, worker_build: String(this.env.READER_BUILD || "unknown"), expected_code: String(this.env.READER_CODE || "unset") });
  }

  // s1586: every result names the evidence's content sha256 and the reader build, the parts of its identity the container knows
  private ident(it: any): { sha256: string; reader_build: string } { return { sha256: String(it.sha256 || ""), reader_build: String(this.env.READER_BUILD || "unknown") } }
  // s2008: a result read by the container names the build and image code the slot recorded for that container, not the Worker's own setting
  private containerIdent(it: any): { sha256: string; reader_build: string; reader_code: string } {
    const sb = this.slotRecord();
    return { sha256: String(it.sha256 || ""), reader_build: sb ? sb.build : "unbound", reader_code: sb ? sb.code : "unbound" };
  }

  private async readItem(m: any, it: any): Promise<{ evidence_id: string; status: string; output?: unknown; error?: string; wall_ms: number; sha256?: string; reader_build?: string }> {
    const t0 = Date.now();
    if (m.route === "description_summary_v1") {  // s1605 (P0): no page read and no container; the model is reached only through the model gateway
      const s = m.settings?.summary_by_evidence?.[it.evidence_id];
      if (!this.env.MODEL_GATEWAY) return { evidence_id: it.evidence_id, status: "failed", error: "MODEL_GATEWAY_NOT_BOUND", wall_ms: 0, ...this.ident(it) };
      // s1609: the whole bound stored page, as the legacy writer read it (gzip copies unzipped); the page settings come with the job (settings.summary_page)
      let page: { text: string; minChars: number } | undefined;
      const sp = m.settings?.summary_page;
      if (sp) {
        const src = await fetch(String(it.url));  // the one signed read-only object; the URL expires on its own
        if (!src.ok) return { evidence_id: it.evidence_id, status: "failed", error: `SOURCE_HTTP_${src.status}`, wall_ms: Date.now() - t0, ...this.ident(it) };
        const buf = new Uint8Array(await src.arrayBuffer());
        const raw = buf[0] === 0x1f && buf[1] === 0x8b ? await new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(buf);
        page = { text: courseTextPage(raw, Number(sp.page_chars)), minChars: Number(sp.min_quote_chars) };
      }
      const r = await summarise(s, SUMMARY_MODEL, (body) => this.env.MODEL_GATEWAY!.fetch("https://model-gateway/v1/chat", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body),
          signal: AbortSignal.timeout(MODEL_TIMEOUT_MS) })  // s1640: a stalled model answer is abandoned
        .catch((e) => new Response(JSON.stringify({ error: (e as Error)?.name === "TimeoutError" ? "TIMEOUT" : "UNREACHABLE" }), { status: 504 })), page);
      return { evidence_id: it.evidence_id, status: r.ok ? "ok" : "failed", ...(r.ok ? {} : { error: r.reason.slice(0, 120) }), output: r.output, wall_ms: Date.now() - t0, ...this.ident(it) };
    }
    if (m.route === "unifinder_v1") {  // PR I: no page read and no container; the stored texts, model and prompt come in the signed settings
      if (!this.env.MODEL_GATEWAY) return { evidence_id: it.evidence_id, status: "failed", error: "MODEL_GATEWAY_NOT_BOUND", wall_ms: 0, ...this.ident(it) };
      const r = await authorItem(m.settings?.unifinder, m.settings?.unifinder_by_evidence?.[it.evidence_id], (body) => this.env.MODEL_GATEWAY!.fetch("https://model-gateway/v1/unifinder-author",
        { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body), signal: AbortSignal.timeout(UNIFINDER_TIMEOUT_MS) }));
      return { evidence_id: it.evidence_id, status: r.ok ? "ok" : "failed", ...(r.ok ? {} : { error: r.reason }), output: r.output, wall_ms: Date.now() - t0, ...this.ident(it) };
    }
    if (m.route === "scholarship_award_v1") {  // PR B: no page read and no container; the stored text, model and prompt come in the signed settings
      if (!this.env.MODEL_GATEWAY) return { evidence_id: it.evidence_id, status: "failed", error: "MODEL_GATEWAY_NOT_BOUND", wall_ms: 0, ...this.ident(it) };
      const r = await readAward(m.settings?.award, m.settings?.award_by_evidence?.[it.evidence_id], (body) => this.env.MODEL_GATEWAY!.fetch("https://model-gateway/v1/scholarship-award",
        { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body), signal: AbortSignal.timeout(AWARD_TIMEOUT_MS) }));
      return { evidence_id: it.evidence_id, status: r.ok ? "ok" : "failed", ...(r.ok ? {} : { error: r.reason }), output: r.output, wall_ms: Date.now() - t0, ...this.ident(it) };
    }
    const src = await fetch(String(it.url));  // the one signed read-only object; the URL expires on its own
    if (!src.ok) return { evidence_id: it.evidence_id, status: "failed", error: `SOURCE_HTTP_${src.status}`, wall_ms: Date.now() - t0, ...this.ident(it) };
    const bytes = await src.arrayBuffer();
    await this.bindBuild();  // s1999: between items, never inside one
    this.starting ??= this.ready(Number(this.env.IDLE_MS)).finally(() => { this.starting = null });
    await this.starting;
    const port = this.ctx.container!.getTcpPort(PORT);
    let r: Response;
    if (m.route === "pdf_tables") {
      r = await port.fetch("http://reader/process", { method: "POST", body: bytes, headers: { "x-ss-request-id": it.evidence_id, "x-ss-source-sha256": it.sha256, "x-ss-max-pages": String(this.env.MAX_PAGES) } });
    } else {
      const u8 = new Uint8Array(bytes); let bin = "";
      for (let i = 0; i < u8.length; i += 32768) bin += String.fromCharCode(...u8.subarray(i, i + 32768));  // fixed: chunked, so a large capture never overflows the stack
      const b64 = btoa(bin);
      if (m.route === "page_text_v1") {
        // s1628 (COORD-20261205-067 (2a)): page-text-v1 takes the job's text options (settings.page_text) and the page's own address for its links
        r = await port.fetch("http://reader/page-text-v1", { method: "POST", headers: { "content-type": "application/json", "x-ss-request-id": it.evidence_id, "x-ss-source-sha256": it.sha256 },
          // CF-247 s2233: and the item's university's page_source key (its mapping), so the stored text is read as its other routes read it
          body: JSON.stringify({ url: it.page_url || null, opts: m.settings?.page_text || {}, page_source: (it.provider_id && m.settings?.mappings?.[it.provider_id]?.page_source) || m.settings?.mapping?.page_source || null,
            // CF-247 s2311: and its closing-date layouts (settings.closing_rows, keyed by provider; absent: read as before)
            ...(it.provider_id && m.settings?.closing_rows?.[it.provider_id] ? { closing_rows: m.settings.closing_rows[it.provider_id] } : {}), capture: b64 }) });
      } else if (m.route === "page_meta_v1" || m.route === "description_v1") {
        // s1592 (D26, D21): page-meta-v1 takes the item's university mapping (patterns.codes); description-v1 its description block and the
        // course or provider context the job snapshot carries (settings.ctx_by_evidence)
        const um = (it.provider_id && m.settings?.mappings?.[it.provider_id]) || m.settings?.mapping || {};
        const body = m.route === "page_meta_v1" ? { mapping: um, url: it.page_url || null, capture: b64 }
          : { mapping: um?.description || m.settings?.description || {}, ctx: m.settings?.ctx_by_evidence?.[it.evidence_id] || {}, page_source: um?.page_source || null, capture: b64 };  // s2233
        r = await port.fetch(`http://reader/${m.route === "page_meta_v1" ? "page-meta-v1" : "description-v1"}`, { method: "POST",
          headers: { "content-type": "application/json", "x-ss-request-id": it.evidence_id, "x-ss-source-sha256": it.sha256 }, body: JSON.stringify(body) });
      } else if (m.route === "entry_tables_v1") {
        // s1590 (AER pilot, integrated in s1588): one stored provider entry page; the mapping is keyed by the item's evidence id
        // (settings.mappings_by_evidence), the reference lists and parse options are the job's settings snapshot
        const ev = m.settings?.mappings_by_evidence?.[it.evidence_id] || null;
        r = await port.fetch("http://reader/entry-tables-v1", { method: "POST", headers: { "content-type": "application/json", "x-ss-request-id": it.evidence_id, "x-ss-source-sha256": it.sha256 },
          body: JSON.stringify({ mapping: ev?.mapping || null, mapping_version: ev?.version || null, url: it.page_url || null, provider_country: ev?.provider_country || null,
                                 refs: m.settings?.refs || [], quals: m.settings?.quals || [], aliases: m.settings?.aliases || {}, opts: m.settings?.opts || {},
                                 minimum_patterns: m.settings?.minimum_patterns || [], grade_scale_patterns: m.settings?.grade_scale_patterns || [],
                                 // s2276: the page scope patterns of the job's university (absent: the container reads as before)
                                 ...(m.settings?.page_scope_patterns?.length ? { page_scope_patterns: m.settings.page_scope_patterns } : {}),
                                 // s2241 Reader-EntryGridOnDemand: the job's aligned grid switch and governed heading list (absent: the container reads as before)
                                 ...(m.settings?.grid ? { grid: m.settings.grid } : {}), capture: b64 }) });  // gold1-fix item 10
      } else {
      const path = m.route === "calendar_v1" ? "/calendar-v1" : "/fields-v1";  // fields_v1, crawl_page and reparse read through fields-v1
      r = await port.fetch("http://reader" + path, { method: "POST", headers: { "content-type": "application/json", "x-ss-request-id": it.evidence_id, "x-ss-source-sha256": it.sha256 },
        // s1577 (DR-1): a job may carry one mapping per university (settings.mappings, keyed by the item's provider_id)
        body: JSON.stringify({ mapping: (it.provider_id && m.settings?.mappings?.[it.provider_id]) || m.settings?.mapping || {}, fee_year: m.settings?.fee_year, campuses: m.settings?.campuses || [], url: it.page_url || null,
          // PR J: the job's D74 proof snapshot for the item's university (settings.proof, keyed by provider), and the page-text options it is proved on
          ...(m.route === "fields_v1" && it.provider_id && m.settings?.proof?.[it.provider_id] ? { proof: m.settings.proof[it.provider_id], page_text: m.settings?.proof_page_text || {} } : {}),
          // CF-247 s1936 (Engine-OnePreparedPage, plan item E3): every fields_v1 item also returns its prepared page text, made with the same options as
          // page_text_v1 (settings.proof_page_text), so qualification and D74 proof check quotes against the text of this same read
          ...(m.route === "fields_v1" ? { prepared: true, page_text: m.settings?.proof_page_text || {} } : {}),
          // CF-247 s2277: the own-code label rule of the item's university (settings.own_code_labels, keyed by provider; absent: read as before)
          ...(m.route === "fields_v1" && it.provider_id && m.settings?.own_code_labels?.[it.provider_id] ? { own_code_labels: m.settings.own_code_labels[it.provider_id] } : {}),
          // CF-247 s2288: the own code and registry code pair rule of the item's university (settings.own_code_pairs, keyed by provider; absent: read as before)
          ...(m.route === "fields_v1" && it.provider_id && m.settings?.own_code_pairs?.[it.provider_id] ? { own_code_pairs: m.settings.own_code_pairs[it.provider_id] } : {}),
          // CF-247 s2311: the closing-date layouts of the item's university (settings.closing_rows, keyed by provider; absent: read as before)
          ...(m.route === "fields_v1" && it.provider_id && m.settings?.closing_rows?.[it.provider_id] ? { closing_rows: m.settings.closing_rows[it.provider_id] } : {}),
          // Engine-V74-ReaderNormalisation: a job that carries typed settings for the item's university gets typed records beside the reading; what the gateway
          // knows itself (the evidence, the university, the running build) is never taken from the settings
          ...(m.route === "fields_v1" && it.provider_id && m.settings?.typed?.[it.provider_id] ? { typed: { rules: m.settings.typed[it.provider_id].rules || {},
            context: { ...(m.settings.typed[it.provider_id].context || {}), provider_id: it.provider_id, evidence_id: it.evidence_id, reader_build: this.containerIdent(it).reader_build } } } : {}),
          capture: b64 }) });
      }
    }
    const o: any = await r.json().catch(() => ({ ok: false, error: "BAD_JSON" }));
    return { evidence_id: it.evidence_id, status: r.ok && o.ok ? "ok" : (r.status === 400 || r.status === 415 ? "refused" : "failed"), output: r.ok ? o : undefined, error: r.ok ? undefined : String(o?.error || r.status), wall_ms: Date.now() - t0, ...this.containerIdent(it) };
  }

  async alarm(): Promise<void> {
    const j: any = this.ctx.storage.sql.exec("select id, manifest, active_ms from jobs where state = 'running' limit 1").toArray()[0];
    if (!j) return;
    const m = JSON.parse(j.manifest), t0 = Date.now(), chunk = Number(this.env.JOB_CHUNK_MS || 25000);
    // s2008: after a deploy a resumed job is stopped before any item is read; the platform sees BUILD_MISMATCH and re-dispatches what is left
    if (!resumeAllowed(m, String(this.env.READER_BUILD || ""))) {
      this.ctx.storage.sql.exec("update jobs set state = 'stopped' where id = ?", j.id);
      await this.callback("finish", j.id, { ok: false, wall_ms: j.active_ms, physical_stopped: true, error: "BUILD_MISMATCH" }, claimOf(m.claim)).catch(() => null);
      return;
    }
    try {
      const hb = await this.callback("heartbeat", j.id, {}, claimOf(m.claim));
      if (hb?.stop) { this.ctx.storage.sql.exec("update jobs set state = 'stopped' where id = ?", j.id); await this.callback("finish", j.id, { ok: false, wall_ms: j.active_ms, physical_stopped: true }, claimOf(m.claim)).catch(() => null); return }
      // s1618 (C43): the heartbeat names the job's current claim; it is kept with the job so a restart resumes with it
      const cur = claimOf(hb?.current);
      if (cur && (cur.claim_id !== m.claim?.claim_id || cur.generation !== Number(m.claim?.generation))) {
        m.claim = cur;
        this.ctx.storage.sql.exec("update jobs set manifest = ? where id = ?", JSON.stringify(m), j.id);
      }
      let claim = claimOf(m.claim);
      const due = this.ctx.storage.sql.exec("select idx, tries from items where job = ? and state = 'due' order by idx", j.id).toArray() as any[];
      // s1640: the claim is kept alive while the items run (a heartbeat every 30 s); a renewed claim is adopted before the next result
      const ka = startKeepAlive(() => this.callback("heartbeat", j.id, {}, claim), (a) => {
        const c = claimOf(a?.current);
        if (c && (c.claim_id !== claim?.claim_id || c.generation !== claim?.generation)) {
          claim = c; m.claim = c;
          this.ctx.storage.sql.exec("update jobs set manifest = ? where id = ?", JSON.stringify(m), j.id);
        }
      });
      try {
      for (const d of due) {
        if (Date.now() - t0 > chunk) break;
        if (ka.stopRequested()) break;  // s1640: the platform asked for a stop; the job stops after the item in hand
        const it = m.items[d.idx];
        const res = cleanText(await this.readItem(m, it).catch((e) => ({ evidence_id: it.evidence_id, status: "failed", error: String((e as Error).message || e).slice(0, 120), wall_ms: 0, ...this.ident(it) })));
        // s1586: durable acknowledgement. The item is checkpointed only when the platform's answer names it as held; a refused or lost callback
        // leaves it due and the chunk is retried 5 s later (the platform records a resent item once). A job the platform no longer runs stops here.
        let ack = await this.callback("results", j.id, { results: [res] }, claim).catch(() => null);
        // s1592 (WP1.4): a planned lost callback. An S1 fault-test job (settings.test_fault.drop_first_acks, at most 5, set only by the platform for
        // a pilot tag starting "s1-fault") discards the platform's first answer for its first items, as if the reply were lost on the way back
        if (d.tries === 0 && d.idx < Math.min(5, Number(m.settings?.test_fault?.drop_first_acks || 0))) ack = null;
        if (ack?.stop) { this.ctx.storage.sql.exec("update jobs set state = 'stopped' where id = ?", j.id); return }
        if (ack?.ok === true && Array.isArray(ack.acked) && ack.acked.includes(it.evidence_id)) {
          this.ctx.storage.sql.exec("update items set state = 'done' where job = ? and idx = ?", j.id, d.idx);  // checkpoint after every acknowledged item
        } else {
          this.ctx.storage.sql.exec("update items set tries = tries + 1, state = case when tries + 1 >= ? then 'lost' else 'due' end where job = ? and idx = ?", DELIVERY_TRIES, j.id, d.idx);
          // s1600: a lost item is reported as failed (DELIVERY_LOST, no output), so the job's failed count shows it; best effort
          if (d.tries + 1 >= DELIVERY_TRIES) await this.callback("results", j.id, { results: [{ evidence_id: it.evidence_id, status: "failed", error: "DELIVERY_LOST", wall_ms: 0, ...this.ident(it) }] }, claim).catch(() => null);
          throw new Error("DELIVERY_RETRY");  // to the retry below: the next chunk starts in 5 s
        }
      }
      } finally { await ka.end() }
      if (ka.stopRequested()) {  // s1640: a stop asked for by a heartbeat during the items
        this.ctx.storage.sql.exec("update jobs set state = 'stopped' where id = ?", j.id);
        await this.callback("finish", j.id, { ok: false, wall_ms: j.active_ms, physical_stopped: true }, claim).catch(() => null);
        return;
      }
      this.ctx.storage.sql.exec("update jobs set active_ms = active_ms + ? where id = ?", Date.now() - t0, j.id);
      const left = (this.ctx.storage.sql.exec("select count(*) n from items where job = ? and state = 'due'", j.id).toArray()[0] as any).n;
      if (left > 0) { await this.ctx.storage.setAlarm(Date.now() + 100); return }
      const active = (this.ctx.storage.sql.exec("select active_ms from jobs where id = ?", j.id).toArray()[0] as any).active_ms;
      await this.callback("finish", j.id, { ok: true, wall_ms: active, physical_stopped: true }, claim);
      this.ctx.storage.sql.exec("update jobs set state = 'done' where id = ?", j.id);
    } catch {
      await this.ctx.storage.setAlarm(Date.now() + 5000);  // fixed: retry a failed chunk after 5 s; items already done are never repeated
    }
  }
}
