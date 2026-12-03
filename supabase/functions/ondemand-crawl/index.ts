// ondemand-crawl (CF-247 s1572, S1-Build, 3 Dec 2026; Platform Admin direction 13:15 AEDT, Stage 4e; admin ONDEMAND-ENGINE-DESIGN v0.3).
// Whole-site discovery for one mapped university, behind pipeline setting ondemand.crawl_on (off): security.ondemand_crawl_start_v1 refuses while it is
// off, reserves the whole page limit first (C10, L39) and only then calls this function.
// 1. Platform call (POST with a one-time x-cf-run-nonce from pipeline.svc_pilot_submit_nonce): {"action": "start", crawl_id, url, include_paths, limit}
//    starts one Firecrawl crawl (POST /v2/crawl) with this function as its webhook and records the job (svc_ondemand_crawl_started_v1).
// 2. Firecrawl webhook (POST with X-Firecrawl-Signature): the signature is checked first (HMAC-SHA256 of the raw body with FIRECRAWL_WEBHOOK_SECRET,
//    constant-time); a missing or wrong signature is refused with 401 and nothing is read. Each delivered page is stored once in evidence
//    (layer2/AU/ondemand-crawl/<provider>/<crawl>/<sha256>.html.gz, the markdown beside it as .md.gz) and only then recorded
//    (svc_ondemand_crawl_page_v1); a refused storage write is not recorded (C31). Results expire on Firecrawl after 24 hours, so nothing is read later.
//    crawl.completed or crawl.failed settles the reservation at the credits reported (svc_ondemand_crawl_finish_v1).
// Parsing happens from storage in the reader container (domain ondemand). Errors to callers carry fixed codes only.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const VERSION = "ondemand-crawl-v1.0.0";
const FC = "https://api.firecrawl.dev/v2";
const FC_TIMEOUT_MS = 20000;  // fixed: Firecrawl API time-out

const j = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "content-type": "application/json" } });
const svc = () => createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");

export function safeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
export async function signatureOk(raw: Uint8Array, header: string | null, secret: string | undefined) {
  if (!secret || !header) return false;
  const [alg, sig] = header.trim().split("=", 2);
  if (alg !== "sha256" || !/^[0-9a-f]{64}$/i.test(sig || "")) return false;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return safeEqual(hex(await crypto.subtle.sign("HMAC", key, raw)), sig.toLowerCase());
}
async function gzip(s: string) {
  const cs = new CompressionStream("gzip"); const w = cs.writable.getWriter(); w.write(new TextEncoder().encode(s)); w.close();
  return new Uint8Array(await new Response(cs.readable).arrayBuffer());
}

Deno.serve(async (req) => { console.log(JSON.stringify({ run_id: req.headers.get("x-run-id"), fn: "ondemand-crawl" }));  // s1579 (DR-1): x-run-id first, so a runtime kill (546) joins to its run
  if (req.method !== "POST") return j({ error: "POST_REQUIRED", workerVersion: VERSION }, 405);
  const c = svc();
  const raw = new Uint8Array(await req.arrayBuffer());
  const nonce = (req.headers.get("x-cf-run-nonce") || "").trim();
  try {
    if (nonce) {
      const { data: ok } = await c.rpc("svc_pilot_consume_nonce", { p_function: "ondemand-crawl", p_nonce: nonce });
      if (!ok) return j({ error: "UNAUTHORISED", workerVersion: VERSION }, 401);
      const b = JSON.parse(new TextDecoder().decode(raw) || "{}");
      if (b.action !== "start") return j({ error: "UNKNOWN_ACTION", workerVersion: VERSION }, 400);
      const self = `${Deno.env.get("SUPABASE_URL")}/functions/v1/ondemand-crawl`;
      const { data: fc } = await c.rpc("svc_coverage_firecrawl", {});  // the platform's Firecrawl key, as every lane reads it
      if (!fc?.secret) return j({ error: "NO_KEY", workerVersion: VERSION }, 503);
      const r = await fetch(`${FC}/crawl`, {
        method: "POST", signal: AbortSignal.timeout(FC_TIMEOUT_MS),
        headers: { authorization: `Bearer ${fc.secret}`, "content-type": "application/json" },
        body: JSON.stringify({ url: String(b.url), includePaths: (b.include_paths || []).map(String), limit: Number(b.limit),
                               scrapeOptions: { formats: ["rawHtml", "markdown"], onlyMainContent: false },
                               webhook: { url: self, events: ["page", "completed", "failed"], metadata: { crawl_id: String(b.crawl_id), provider_id: String(b.provider_id) } } }),
      });
      const d = await r.json().catch(() => ({}));
      const job = r.ok && d?.id ? String(d.id) : null;
      await c.rpc("svc_ondemand_crawl_started_v1", { p_crawl: String(b.crawl_id), p_job: job, p_error: job ? null : `HTTP ${r.status}` });
      return j({ ok: !!job, workerVersion: VERSION }, job ? 200 : 502);
    }
    if (!(await signatureOk(raw, req.headers.get("x-firecrawl-signature"), Deno.env.get("FIRECRAWL_WEBHOOK_SECRET")))) return j({ error: "UNAUTHORISED" }, 401);
    const ev = JSON.parse(new TextDecoder().decode(raw) || "{}");
    const type = String(ev.type || ""), job = String(ev.id || ev.jobId || "");
    if (type === "crawl.page") {
      let refused = 0;
      for (const p of Array.isArray(ev.data) ? ev.data : []) {
        const html = String(p.rawHtml || p.html || ""), url = String(p?.metadata?.sourceURL || p?.metadata?.url || "");
        if (!html || !url) continue;
        const sha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(html)));
        const provider = String(ev?.metadata?.provider_id || "unknown"), crawl = String(ev?.metadata?.crawl_id || job);
        const path = `layer2/AU/ondemand-crawl/${provider}/${crawl}/${sha}.html.gz`;
        const up = await c.storage.from("evidence").upload(path, await gzip(html), { contentType: "application/gzip", upsert: true });
        const upMd = p.markdown ? await c.storage.from("evidence").upload(path.replace(/\.html\.gz$/, ".md.gz"), await gzip(String(p.markdown)), { contentType: "application/gzip", upsert: true }) : { error: null };
        if (up.error || upMd.error) { refused++; continue }  // C31: a refused storage write is not recorded
        await c.rpc("svc_ondemand_crawl_page_v1", { p_job: job, p_url: url, p_storage_path: path, p_sha256: sha });
      }
      return j({ ok: true, refused });
    }
    if (type === "crawl.completed" || type === "crawl.failed") {
      const credits = Number.isFinite(Number(ev?.creditsUsed)) ? Number(ev.creditsUsed) : null;  // unknown stays reserved
      await c.rpc("svc_ondemand_crawl_finish_v1", { p_job: job, p_ok: type === "crawl.completed", p_credits: credits, p_refused: 0 });
      return j({ ok: true });
    }
    return j({ ok: true, ignored: type });
  } catch {
    return j({ error: "FAILED", workerVersion: VERSION }, 500);
  }
});
