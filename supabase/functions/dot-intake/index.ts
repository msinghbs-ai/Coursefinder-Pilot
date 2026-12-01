// CF-247 s1344 (S1-Build; SS-Programme-Control 28 Nov 2026 PC-20261128-DOT-STORAGE-APPROVED): DOT's direct drop-off into the private data-intake
// bucket (never BOOST). The caller signs in as the DOT user; the database decides first whether the switch (data_intake.on) is on and the caller
// holds an active, unexpired dot_submitter assignment (public.svc_data_intake_v1 gate), before anything is read or stored.
//   action=upload   one original (PDF, HTML, JSON, JSONL or text): size from data_intake.max_bytes, the SHA-256 the caller states must equal the
//                   server's, the MIME must match the extension; stored once at <producer>/<country>/<provider>/<package>/files/<sha256>.<ext>
//                   (no overwrite) and recorded. A finalised package takes no more files.
//   action=finalise the READY manifest, written last ({files:[{sha256}], items:[structured intake candidates]}): stored at
//                   .../manifest-<sha256>.json; every listed original must already be recorded and every candidate must name the package's
//                   provider, else HELD:MANIFEST_INCOMPLETE; then the existing structured intake writer takes the candidates and its receipt is
//                   returned. Replaying a finalised package returns the same receipt and writes nothing.
//   action=status   the package's state, receipt and (s1386) each candidate's proof and admission outcome.
// Every database check (identity with a bounded expiry, package open, provider in country, derived path, complete manifest, the same manifest on
// replay) runs before anything is stored, so a refused call stores nothing; one writer per package at a time (database lock).
// The caller can only write new objects under its own package paths through this function; it has no storage, table or listing access of its own.
// No canonical row, evidence or activation is written here: proof on stored copies, the course binding and the admission rules decide.
// s1351 (PC-20261128-DOT-DROPBOX-POC): a drop-off capability may stand in for the signed-in user: ?cap=<token> on the URL or the header
// x-intake-capability. The database checks it (unexpired, not revoked) and its scope replaces the caller's country, provider and package.
// Besides multipart, a raw body is accepted: the action and fields in the query (action, sha256, ext, source_url), the bytes (upload) or the
// manifest JSON (finalise, preview) as the body; status needs no body.
// s1386 (Platform Admin 29 Nov 2026 21:59 AEDT, PC-20261129-GOVERNED-INTAKE-CONNECTOR): the governed intake connector for every authorised data
// producer. The capability now names its producer, domains and claimed courses, and may cover many packages (<prefix>.<name>) until it expires;
// the database enforces that scope on every call. action=preview runs every finalise check and the structured intake writer in a rolled-back
// sub-transaction (nothing stored). The same four steps are MCP tools (JSON-RPC 2.0: initialize, tools/list, tools/call, ping), so a producer's
// assistant connects with its capability URL and no GitHub dispatch: preview_package, upload_original, submit_package, package_status.
// Quotes are returned raw (the stored evidence) with quote_text beside them: HTML entities decoded to plain text, never markup.
// s1388 (PC-20261129-GDAM-FULL-FIELD-EXPANSION): a capability may cover several providers of one country (each call names provider_id), and its
// holder rotates it before it expires (action=rotate, MCP tool rotate_access): the new token is returned once to that holder only, the old one
// overlaps for a short time, and revoking any capability of the chain stops the chain. Domains: every domain with a writer (the database says which).
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const VERSION = "dot-intake-v0.6.0";
const PROTOCOL = "2025-06-18";
const BUCKET = "data-intake";
const MIME: Record<string, string[]> = { pdf: ["application/pdf"], html: ["text/html"], json: ["application/json"], jsonl: ["application/x-ndjson", "application/jsonl", "application/json"], txt: ["text/plain"] };
const json = (status: number, body: Record<string, unknown>) => new Response(JSON.stringify({ ...body, version: VERSION }), { status, headers: { "content-type": "application/json" } });
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const sha256Hex = async (b: Uint8Array) => hex(await crypto.subtle.digest("SHA-256", b));
const noSession = { persistSession: false, autoRefreshToken: false };
const SHA = /^[0-9a-f]{64}$/, PKG = /^[a-z0-9][a-z0-9._-]{2,80}$/, UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/, PRODUCER = /^[a-z0-9][a-z0-9_-]{1,40}$/;
const fixedError = (e: any) => { const m = String(e?.message || ""); return m.startsWith("INVALID_INPUT:") ? { status: 422, body: { error: "refused", reason: m.slice(0, 300) } } : { status: 500, body: { error: "request_failed" } } };
const heldStatus = (h: string) => h === "HELD:SWITCHED_OFF" ? 503 : /^HELD:CAPABILITY_(INVALID|EXPIRED|REVOKED)$/.test(h) ? 401 : h === "HELD:MANIFEST_INCOMPLETE" ? 409 : h === "HELD:UNSUPPORTED_DOMAIN" ? 422 : 403;

// s1386: HTML entities decoded to plain text for display; the raw quote is kept beside it. The result is text, never markup.
const NAMED: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", ndash: "–", mdash: "—", lsquo: "‘", rsquo: "’",
  ldquo: "“", rdquo: "”", hellip: "…", bull: "•", middot: "·", copy: "©", reg: "®", trade: "™", deg: "°", euro: "€",
  pound: "£", cent: "¢", yen: "¥", sect: "§", para: "¶", laquo: "«", raquo: "»", times: "×", divide: "÷", frac12: "½",
  frac14: "¼", frac34: "¾", sup2: "²", plusmn: "±", szlig: "ß", aelig: "æ", AElig: "Æ", oelig: "œ", OElig: "Œ", ccedil: "ç", Ccedil: "Ç",
  ntilde: "ñ", Ntilde: "Ñ", oslash: "ø", Oslash: "Ø", aring: "å", Aring: "Å", eth: "ð", thorn: "þ" };
const ACCENT: Record<string, string> = { acute: "́", grave: "̀", circ: "̂", uml: "̈", tilde: "̃", ring: "̊", cedil: "̧" };
export function decodeEntities(s: string): string {
  return String(s ?? "").replace(/&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[A-Za-z][A-Za-z0-9]{1,10});/g, (m, e: string) => {
    if (e[0] === "#") { const n = e[1] === "x" || e[1] === "X" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10); return n > 0 && n <= 0x10ffff && !(n >= 0xd800 && n <= 0xdfff) ? String.fromCodePoint(n) : m }
    if (Object.prototype.hasOwnProperty.call(NAMED, e)) return NAMED[e];
    const a = /^([A-Za-z])(acute|grave|circ|uml|tilde|ring|cedil)$/.exec(e);
    return a ? (a[1] + ACCENT[a[2]]).normalize("NFC") : m;  // unknown names stay as written
  });
}
const withText = (out: any) => {
  for (const c of Array.isArray(out?.candidates) ? out.candidates : []) if (Array.isArray(c?.quotes)) c.quote_text = c.quotes.map((q: string) => decodeEntities(q));
  return out;
};

const IDENT = { package: { type: "string", description: "Package name. With a many-package capability it starts with the capability's package_prefix (for example s3-aer.au-20261130-b01)." },
  provider_id: { type: "string", description: "The provider (UUID) the package is for. Required when the capability covers several providers (scope.provider_ids); ignored otherwise." } };
const TOOLS = [
  { name: "rotate_access", description: "Rotate this capability before it expires (allowed from scope.rotate_from). Returns a new capability token once, with the same scope; keep it as a secret and use it from now on. The current token keeps working for a short overlap. Never paste a token into a document, chat or log.",
    inputSchema: { type: "object", additionalProperties: false, properties: {} } },
  { name: "preview_package", description: "Check a READY manifest without storing or writing anything: scope (producer, provider, domain, claimed courses), files, the structured intake writer's verdict per candidate (received, duplicate or refused), manual locks, active rows and the bound page.",
    inputSchema: { type: "object", additionalProperties: false, required: ["package", "manifest"], properties: { ...IDENT, manifest: { type: "object", description: "{files: [{sha256}], items: [structured intake candidates]}" } } } },
  { name: "upload_original", description: "Upload one original source file (PDF, HTML, JSON, JSONL or text) into the package. The server checks the SHA-256, type and size, stores it once (never overwritten) and records it. Upload every original before submitting.",
    inputSchema: { type: "object", additionalProperties: false, required: ["package", "mime_type", "content_base64", "sha256"], properties: { ...IDENT,
      mime_type: { type: "string", enum: ["application/pdf", "text/html", "application/json", "application/x-ndjson", "text/plain"] },
      content_base64: { type: "string", description: "The file's exact bytes, base64-encoded." },
      sha256: { type: "string", description: "SHA-256 of the exact bytes (64 lower-case hex characters); must equal the server's." },
      source_url: { type: "string", description: "The https address the original was read from." } } } },
  { name: "submit_package", description: "Submit the package with its READY manifest, last. Returns the receipt: each candidate received, a duplicate or refused. A receipt is not acceptance: every quote is then proved on the platform's stored copies and the existing rules decide (see package_status). Re-submitting the same manifest returns the same receipt.",
    inputSchema: { type: "object", additionalProperties: false, required: ["package"], properties: { ...IDENT, manifest: { type: "object" }, manifest_json: { type: "string", description: "Or the manifest as exact JSON text (to replay byte for byte)." } } } },
  { name: "package_status", description: "Read the package's state, receipt and each candidate's proof and admission outcome (proposed, compared, held, rejected), with its Layer 4 item and rows.",
    inputSchema: { type: "object", additionalProperties: false, required: ["package"], properties: { ...IDENT } } },
];

type Out = { status: number; body: Record<string, unknown> };

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const url = Deno.env.get("SUPABASE_URL"), anon = Deno.env.get("SUPABASE_ANON_KEY"), service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return json(500, { error: "service_configuration_error" });
  const q = new URL(req.url).searchParams;
  const cap = (q.get("cap") || req.headers.get("x-intake-capability") || "").trim();
  const svc = createClient(url, service, { auth: noSession });
  const ctype = (req.headers.get("content-type") || "").toLowerCase();
  // s1386: an MCP client (JSON-RPC 2.0) always uses a capability; the body is read once here and reused
  let rpcBody: any = null;
  if (ctype.startsWith("application/json") && !q.get("action")) {
    try { rpcBody = await req.clone().json() } catch { rpcBody = null }
    if (rpcBody?.jsonrpc !== "2.0") rpcBody = null;
  }
  let who: Record<string, unknown>;
  if (cap) {
    if (!/^dic_[0-9a-f]{64}$/.test(cap)) return json(401, { error: "invalid_capability" });
    who = { capability_sha256: hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(cap))) };
  } else if (rpcBody) {
    return json(401, { error: "capability_required" });
  } else {
    const auth = req.headers.get("authorization") || "";
    if (!auth.toLowerCase().startsWith("bearer ")) return json(401, { error: "authentication_required" });
    const { data: u, error: uErr } = await createClient(url, anon, { global: { headers: { Authorization: auth } }, auth: noSession }).auth.getUser();
    if (uErr || !u?.user?.id) return json(401, { error: "authentication_required" });
    who = { user_id: u.user.id };
  }
  const rpc = (p_action: string, extra: Record<string, unknown>) => svc.rpc("svc_data_intake_v1", { p_action, p_args: { ...who, ...extra } });
  // the database decides first: the switch, and an active, unexpired dot_submitter assignment or capability
  const { data: gate, error: gateErr } = await rpc("gate", {});
  if (gateErr) return json(500, { error: "gate_failed" });
  if (!gate?.ok) return json(heldStatus(String(gate?.held || "")), { error: "refused", held: gate?.held ?? "HELD:GATE" });
  const scope = (gate.scope || {}) as Record<string, string>;
  const producer = String(gate.producer || "dot");
  if (!PRODUCER.test(producer)) return json(500, { error: "request_failed" });

  // the package identity: a capability's scope wins over anything the caller states; the path is derived, never taken from the caller
  const identity = (pkgIn: string, countryIn: string, providerIn: string) => {
    const pkg = String(scope.package || pkgIn || "").trim();
    const country = String(scope.country || countryIn || "").trim().toUpperCase(), provider = String(scope.provider_id || providerIn || "").trim().toLowerCase();
    if (!PKG.test(pkg) || !/^[A-Z]{2}$/.test(country) || !UUID.test(provider)) return null;
    const root = `${producer}/${country}/${provider}/${pkg}/`;
    return { ident: { package: pkg, country, provider_id: provider }, root };
  };
  const store = async (path: string, bytes: Uint8Array, type: string) => {
    const up = await svc.storage.from(BUCKET).upload(path, bytes, { contentType: type, upsert: false });  // never overwrite
    if (up.error && !/exists|duplicate|409/i.test(String((up.error as any).statusCode ?? "") + " " + up.error.message)) throw new Error("storage_failed");
    return !!up.error;
  };
  const doRotate = async (): Promise<Out> => {
    if (!cap) return { status: 401, body: { error: "capability_required" } };
    const { data, error } = await rpc("rotate", {});
    if (error) return fixedError(error);
    if (data?.ok === false) return { status: heldStatus(String(data.held || "")), body: { error: "refused", ...data } };
    return { status: 200, body: data };
  };
  const doStatus = async (ident: Record<string, string>): Promise<Out> => {
    const { data, error } = await rpc("status", ident);
    if (error) return fixedError(error);
    if (data?.ok === false) return { status: heldStatus(String(data.held || "")), body: { error: "refused", ...data } };
    return { status: 200, body: withText(data) };
  };
  const doUpload = async (ident: Record<string, string>, root: string, bytes: Uint8Array, stated: string, ext: string, type: string, sourceUrl: string): Promise<Out> => {
    if (!SHA.test(stated)) return { status: 400, body: { error: "invalid_sha256" } };
    if (!bytes.length) return { status: 400, body: { error: "file_required" } };
    if (bytes.length > Number(gate.max_bytes || 0)) return { status: 413, body: { error: "file_too_large", max_bytes: gate.max_bytes } };
    const sha = await sha256Hex(bytes);
    if (sha !== stated) return { status: 422, body: { error: "sha256_mismatch", stated, computed: sha } };  // nothing stored, nothing recorded
    if (!MIME[ext] || !MIME[ext].includes(type)) return { status: 415, body: { error: "unsupported_type", ext, mime: type } };
    if (ext === "pdf" && new TextDecoder().decode(bytes.slice(0, 5)) !== "%PDF-") return { status: 415, body: { error: "not_a_pdf" } };
    if (sourceUrl && !/^https:\/\/[^\s]{4,500}$/.test(sourceUrl)) return { status: 400, body: { error: "invalid_source_url" } };
    const path = `${root}files/${sha}.${ext}`;
    const args = { ...ident, sha256: sha, ext, bytes: bytes.length, mime: type, path, source_url: sourceUrl };
    // every database check runs before the bytes are stored (identity, scope, package open, provider in country, derived path)
    const pre = await rpc("precheck_upload", args);
    if (pre.error) { const f = fixedError(pre.error); return { status: f.status === 422 && /finalised/.test(String(pre.error.message)) ? 409 : f.status, body: f.body } }
    if (!pre.data?.ok) return { status: heldStatus(String(pre.data?.held || "")), body: { error: "refused", ...pre.data } };
    // a retry after a stored-but-unrecorded upload finds the same object (same path for the same bytes) and records it
    try { await store(path, bytes, MIME[ext][0]) } catch { return { status: 500, body: { error: "storage_failed" } } }
    const { data, error } = await rpc("upload", args);
    if (error) { const f = fixedError(error); return { status: f.status, body: { ...f.body, stored: path } } }
    return { status: 200, body: data };
  };
  const parseManifest = (bytes: Uint8Array) => {
    let manifest: any;
    try { manifest = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes)) } catch { return null }
    return manifest && Array.isArray(manifest.files) && Array.isArray(manifest.items) ? manifest : null;
  };
  const doPreview = async (ident: Record<string, string>, manifest: any): Promise<Out> => {
    if (!manifest || !Array.isArray(manifest.files) || !Array.isArray(manifest.items)) return { status: 415, body: { error: "manifest_files_and_items_required" } };
    const { data, error } = await rpc("preview", { ...ident, manifest });
    if (error) return fixedError(error);
    if (data?.held) return { status: heldStatus(String(data.held)), body: { error: "held", ...data } };
    for (const c of Array.isArray(data?.candidates) ? data.candidates : []) {
      const item = manifest.items.find((x: any) => (x?.provisional_key || x?.candidate_key) === c.key);
      if (item && Array.isArray(item.proof)) c.quotes = item.proof.map((p: any) => String(p?.quote ?? ""));
    }
    return { status: 200, body: withText(data) };
  };
  const doFinalise = async (ident: Record<string, string>, root: string, bytes: Uint8Array): Promise<Out> => {
    const sha = await sha256Hex(bytes);
    const manifest = parseManifest(bytes);
    if (!manifest) return { status: 415, body: { error: "manifest_files_and_items_required" } };
    const mpath = `${root}manifest-${sha}.json`, margs = { ...ident, manifest_sha256: sha, manifest_path: mpath, manifest };
    // validated before it is stored: an incomplete manifest, another provider's candidate, an out-of-scope candidate or a changed manifest stores nothing
    const pre = await rpc("precheck_finalise", margs);
    if (pre.error) { const f = fixedError(pre.error); return { status: f.status === 422 ? 409 : f.status, body: f.body } }
    if (!pre.data?.ok) return { status: heldStatus(String(pre.data?.held || "")), body: { error: "held", ...pre.data } };
    if (pre.data?.replay) return { status: 200, body: pre.data };  // the same manifest again: the same receipt, nothing written
    try { await store(mpath, bytes, "application/json") } catch { return { status: 500, body: { error: "storage_failed" } } }
    const { data, error } = await rpc("finalise", margs);
    if (error) { const f = fixedError(error); return { status: f.status, body: { ...f.body, stored: mpath } } }
    return { status: data?.ok ? 200 : 409, body: { ...data, stored: mpath } };
  };

  // s1386: MCP tool calls (a capability holder's assistant)
  if (rpcBody) {
    const reply = (result: unknown) => new Response(JSON.stringify({ jsonrpc: "2.0", id: rpcBody.id, result }), { status: 200, headers: { "content-type": "application/json" } });
    const rpcError = (code: number, message: string) => new Response(JSON.stringify({ jsonrpc: "2.0", id: rpcBody.id, error: { code, message } }), { status: 200, headers: { "content-type": "application/json" } });
    if (rpcBody.id === undefined || rpcBody.id === null) return new Response(null, { status: 202 });  // a notification
    if (rpcBody.method === "initialize") return reply({ protocolVersion: String(rpcBody.params?.protocolVersion || PROTOCOL), capabilities: { tools: { listChanged: false } },
      serverInfo: { name: "studysearch-governed-intake", version: VERSION },
      instructions: `StudySearch governed intake for producer ${producer}. Scope: ${JSON.stringify(scope)}. preview_package first, then upload_original for every original, then submit_package, then package_status. A receipt is not acceptance: proof on stored copies and the existing admission rules decide.` });
    if (rpcBody.method === "ping") return reply({});
    if (rpcBody.method === "tools/list") return reply({ tools: TOOLS });
    if (rpcBody.method !== "tools/call") return rpcError(-32601, "method not found");
    const tool = String(rpcBody.params?.name || ""), args = rpcBody.params?.arguments || {};
    const id = identity(String(args.package || ""), "", String(args.provider_id || ""));
    let out: Out;
    if (!TOOLS.some((t) => t.name === tool)) out = { status: 400, body: { error: "unknown_tool" } };
    else if (tool === "rotate_access") out = await doRotate();
    else if (!id) out = { status: 400, body: { error: "invalid_package_identity" } };
    else if (tool === "package_status") out = await doStatus(id.ident);
    else if (tool === "preview_package") out = await doPreview(id.ident, args.manifest);
    else if (tool === "upload_original") {
      const mime = String(args.mime_type || ""), ext = Object.keys(MIME).find((k) => MIME[k][0] === mime) || "";
      let bytes: Uint8Array | null = null;
      try { bytes = Uint8Array.from(atob(String(args.content_base64 || "")), (c) => c.charCodeAt(0)) } catch { bytes = null }
      out = bytes ? await doUpload(id.ident, id.root, bytes, String(args.sha256 || "").toLowerCase(), ext, mime, String(args.source_url || "").trim()) : { status: 400, body: { error: "content_base64_invalid" } };
    } else {
      const text = typeof args.manifest_json === "string" ? args.manifest_json : args.manifest ? JSON.stringify(args.manifest) : "";
      out = text ? await doFinalise(id.ident, id.root, new TextEncoder().encode(text)) : { status: 400, body: { error: "manifest_required" } };
    }
    const result = { status: out.status, ...out.body, version: VERSION };
    return reply({ content: [{ type: "text", text: JSON.stringify(result) }], structuredContent: result, isError: out.status >= 400 });
  }

  // multipart (fields and file) or raw (fields in the query, bytes or manifest as the body)
  const field = new Map<string, string>(); let file: File | null = null;
  if (ctype.startsWith("multipart/form-data")) {
    let form: FormData;
    try { form = await req.formData() } catch { return json(400, { error: "multipart_form_required" }) }
    for (const [k, v] of form.entries()) { if (v instanceof File) { if (k === "file") file = v } else field.set(k, String(v)) }
  } else {
    for (const [k, v] of q.entries()) if (k !== "cap") field.set(k, v);
    const raw = new Uint8Array(await req.arrayBuffer());
    if (raw.length) file = new File([raw], `body.${field.get("ext") || "bin"}`, { type: ctype.split(";")[0].trim() || "application/octet-stream" });
  }
  const action = String(field.get("action") || "");
  if (!["upload", "finalise", "preview", "status", "rotate"].includes(action)) return json(400, { error: "invalid_action" });
  if (action === "rotate") { const o = await doRotate(); return json(o.status, o.body) }
  const id = identity(String(field.get("package") || ""), String(field.get("country") || ""), String(field.get("provider_id") || ""));
  if (!id) return json(400, { error: "invalid_package_identity" });
  const send = (o: Out) => json(o.status, o.body);
  if (action === "status") return send(await doStatus(id.ident));
  const bytes = file ? new Uint8Array(await file.arrayBuffer()) : new Uint8Array();
  if (action === "preview") { const m = parseManifest(bytes); return m ? send(await doPreview(id.ident, m)) : json(415, { error: "manifest_json_required" }) }
  const stated = String(field.get("sha256") || "").trim().toLowerCase();
  if (!SHA.test(stated)) return json(400, { error: "invalid_sha256" });
  if (!file || file.size === 0) return json(400, { error: "file_required" });
  if (action === "upload") {
    const ext = String(field.get("ext") || (file.name.split(".").pop() || "")).toLowerCase(), type = (file.type || "").split(";")[0].trim().toLowerCase();
    return send(await doUpload(id.ident, id.root, bytes, stated, ext, type, String(field.get("source_url") || "").trim()));
  }
  // finalise: the READY manifest, last; its stated SHA-256 must be the server's
  const sha = await sha256Hex(bytes);
  if (sha !== stated) return json(422, { error: "sha256_mismatch", stated, computed: sha });
  return send(await doFinalise(id.ident, id.root, bytes));
});
