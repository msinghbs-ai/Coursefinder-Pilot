// CF-247 s2080 Engine-OnDemandRunAPI (named by the Platform Admin, 20 Dec 2026 12:48 AEDT; COORD-S1 releases 65 and 66; design
// 2026-12-20/V743-ONDEMAND-RUN-DESIGN-AMENDMENT.md, Amendment A). A thin route for chats to start and read on-demand runs without a browser.
//   POST { "action": "run",     "universities": ["<provider id>", ...], "steps": ["read", "admit", "validate", "publish"] }   -> the request id
//   POST { "action": "preview", "universities": [...], "steps": [...] }                                                       -> what a run would do
//   POST { "action": "status",  "request": "<request id>" }                                    -> state and the per-field result per university
//   POST { "action": "admit_now", "universities": ["<provider id or code>", ...] | "all", "fields": ["links", "fees", "intakes"] }  -> the request id
//   POST { "action": "admit_now", "courses": ["<course id or code>", ...], "fields": [...] }    -> the request id (CF-247 Admit now,
//        the on-demand admission tool: links, fees and intakes through the existing writers, chunked on the server; status answers it in the Admit now shape)
//   POST { "action": "golden_recheck", "universities": ["<provider id>", ...], "module": "fees" }  -> the recheck opened for each held golden specimen
//        of the module (CF-247 s2129 / s2136; module defaults to fees on the server; a hold clears only when its canary run passes)
// Signing in: the lane's own key (s935: one key per consumer and version; platform ondemand, version v1) as "Authorization: Bearer <key>" or
// "x-api-key: <key>". The key acts as the actor it names (a Pipeline Operator account), so only stored-only steps run, through the same server
// functions as the Run now screen (public.ondemand_api_v1). Every call is logged with its key (public.api_request_log_v1). Errors carry fixed codes
// only, the request id and the platform's own INVALID_INPUT text; never a raw database message.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

type Json = Record<string, unknown>;
const API_VERSION = "ondemand-v1";
const ACTIONS = ["run", "preview", "status", "admit_now", "golden_recheck"];
const MESSAGES: Record<string, string> = {
  INVALID_JSON: "Malformed JSON request",
  INVALID_ACTION: "Unsupported action (run, preview, status, admit_now or golden_recheck)",
  INVALID_INPUT: "Invalid request input",
  AUTHENTICATION_REQUIRED: "Authentication required",
  FORBIDDEN: "Not allowed for this key",
  SERVICE_UNAVAILABLE: "Service unavailable",
  METHOD_NOT_ALLOWED: "Use POST",
};
const headers = (requestId: string) => ({ "content-type": "application/json", "cache-control": "no-store", "x-request-id": requestId });

function token(req: Request) {
  const bearer = (req.headers.get("authorization") || "").match(/^Bearer\s+(.+)$/i)?.[1]?.trim() || "";
  return bearer || (req.headers.get("x-api-key") || "").trim();
}
async function sha256Hex(value: string) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req: Request) => {
  const requestId = crypto.randomUUID();
  const started = performance.now();
  const url = Deno.env.get("SUPABASE_URL"); const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const svc = url && service ? createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } }) : null;
  let keyName: string | null = null; let action: string | null = null;

  // every answer goes through here, so every call is logged with its key
  const finish = async (status: number, body: Json) => {
    const text = JSON.stringify(body);
    const code = (body.error && typeof body.error === "object") ? String((body.error as Json).code || "") : null;
    const items = Array.isArray(body.universities) ? (body.universities as unknown[]).length : 0;
    if (svc) {
      try {
        await svc.rpc("api_request_log_v1", { p_platform: "ondemand", p_version: "v1", p_key_name: keyName, p_action: action, p_status: status,
          p_elapsed_ms: Math.round(performance.now() - started), p_items: items, p_bytes: text.length, p_error_code: code || null, p_request_id: requestId });
      } catch { /* logging never fails a request */ }
    }
    return new Response(text, { status, headers: headers(requestId) });
  };
  const fail = (status: number, code: string, detail?: string) =>
    finish(status, { api_version: API_VERSION, error: { code, message: MESSAGES[code] || "Request failed", ...(detail ? { detail } : {}) }, request_id: requestId });

  if (req.method !== "POST") return fail(405, "METHOD_NOT_ALLOWED");
  if (!svc) return fail(503, "SERVICE_UNAVAILABLE");
  let body: Json;
  try { body = await req.json(); } catch { return fail(400, "INVALID_JSON"); }
  if (!body || typeof body !== "object" || Array.isArray(body)) return fail(400, "INVALID_JSON");

  const supplied = token(req);
  if (!supplied || supplied.length > 512) return fail(401, "AUTHENTICATION_REQUIRED");
  const { data: who, error: authError } = await svc.rpc("api_key_auth_v1", { p_platform: "ondemand", p_version: "v1", p_token_sha256: await sha256Hex(supplied) });
  if (authError) return fail(503, "SERVICE_UNAVAILABLE");
  if (!who || typeof who !== "object") return fail(401, "AUTHENTICATION_REQUIRED");
  const id = who as Json;
  keyName = String(id.key_name) + (id.previous === true ? "#previous" : "");

  action = typeof body.action === "string" ? body.action.trim() : null;
  if (!action || !ACTIONS.includes(action)) return fail(400, "INVALID_ACTION");
  // the request schema is fixed: universities and steps for run and preview, request for status; for admit_now universities or courses, and fields;
  // for golden_recheck universities and module (CF-247 s2136)
  const pick = (keys: string[]) => Object.fromEntries(keys.filter((k) => body[k] !== undefined).map((k) => [k, body[k]]));
  const args: Json = action === "status" ? { request: body.request }
    : action === "admit_now" ? pick(["universities", "courses", "fields"])
    : action === "golden_recheck" ? pick(["universities", "module"])
    : { universities: body.universities, ...(body.steps !== undefined ? { steps: body.steps } : {}) };

  const { data, error } = await svc.rpc("ondemand_api_v1", { p_key_name: String(id.key_name), p_action: action, p_body: args });
  if (error) {
    const msg = String((error as Json).message || "");
    if (msg.startsWith("INVALID_INPUT:")) return fail(400, "INVALID_INPUT", msg.slice("INVALID_INPUT:".length).trim());
    if ((error as Json).code === "42501") return fail(403, "FORBIDDEN");
    console.error(JSON.stringify({ at: "ondemand_api_v1", request_id: requestId, code: (error as Json).code ?? null }));
    return fail(503, "SERVICE_UNAVAILABLE");
  }
  return finish(200, { api_version: API_VERSION, request_id: requestId, ...(data as Json) });
});
