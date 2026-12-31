// Untether-Cutover (s2197 step 2; COORD-S1 release 260 §1, moved from ondemand-reader-callback when the stop (b) test mode was removed): the trusted caller's check of a signed /ops-v1 answer, with no imports so the Playwright spec
// runs it beside the container's own contract (cloudflare/reader-burst/container/ops/op-contract.ts) and proves both give the same digest, fingerprint
// and verdict. Same canonical JSON, same signature domain, same request binding (operation, version, field, evidence, rule digest, input, job, item).
// It holds no catalogue value and no list: format checks only.
export type ProbeRequest = { job_id: string; item_id: string; op: string; op_version: number;
  evidence: { evidence_id: string; sha256: string; content_type: string; bytes_b64?: string };
  rules: { field: string; keys: Record<string, unknown> }; rule_digest: string; input?: Record<string, unknown> };

export function canonicalJson(v: unknown): string {
  if (Array.isArray(v)) return "[" + v.map(canonicalJson).join(",") + "]";
  if (v && typeof v === "object") return "{" + Object.keys(v as object).sort().filter((k) => (v as Record<string, unknown>)[k] !== undefined)
    .map((k) => JSON.stringify(k) + ":" + canonicalJson((v as Record<string, unknown>)[k])).join(",") + "}";
  return JSON.stringify(v ?? null);
}
const hex = (b: ArrayBuffer) => Array.from(new Uint8Array(b), (x) => x.toString(16).padStart(2, "0")).join("");
export async function sha256Hex(data: string | Uint8Array): Promise<string> {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  return hex(await crypto.subtle.digest("SHA-256", bytes as BufferSource));
}
export async function hmacHex(key: string, msg: string): Promise<string> {
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(msg)));
}
export const ruleDigest = (rules: ProbeRequest["rules"]) => sha256Hex(canonicalJson(rules));
const DOMAIN = "ss-reader-op-result-v1\n";  // fixed: the container contract's signature domain
/** The request fingerprint, exactly as the container contract's requestSemantics and requestFingerprint (the bytes are bound by their SHA-256). */
export function requestFingerprint(req: ProbeRequest): Promise<string> {
  return sha256Hex(canonicalJson({ op: String(req?.op ?? ""), op_version: Number(req?.op_version ?? 0), field: String(req?.rules?.field ?? ""),
    evidence: { evidence_id: String(req?.evidence?.evidence_id ?? ""), sha256: String(req?.evidence?.sha256 ?? ""), content_type: String(req?.evidence?.content_type ?? "") },
    rule_digest: String(req?.rule_digest ?? ""), input: req?.input ?? {}, job_id: String(req?.job_id ?? ""), item_id: String(req?.item_id ?? "") }));
}
/**
 * CF-247 OpsAnswer-BuildIdentity (COORD-S1 release 502): the container signs its own image code hash (16 hex characters) as the answer's build; the platform confirms a reader build
 * (12 characters). They are two names of one thing, so an answer is the confirmed build's when it names that build, or the image code recorded on that build's own confirmation.
 * With no code recorded, or any other value, it is not (fail closed).
 */
export function answerOfBuild(answerBuild: unknown, build: string, imageCode: unknown): boolean {
  if (typeof answerBuild !== "string" || build.length !== 12) return false;  // fixed: the two forms (the database holds each to its characters)
  return answerBuild === build || (typeof imageCode === "string" && imageCode.length === 16 && answerBuild === imageCode);
}
/** True only when the signature is the gateway's HMAC of the answer and the answer names exactly this request (the contract's verifyFor). */
export async function verifyAnswer(answer: Record<string, unknown> | null, req: ProbeRequest, key: string): Promise<{ ok: boolean; reason: string | null }> {
  if (!answer || typeof answer.signature !== "string") return { ok: false, reason: "UNSIGNED" };
  const { signature, ...rest } = answer;
  if (signature !== await hmacHex(key, DOMAIN + canonicalJson(rest))) return { ok: false, reason: "SIGNATURE" };
  const r = (answer.request ?? {}) as Record<string, unknown>;
  if (r.fingerprint !== await requestFingerprint(req)) return { ok: false, reason: "REQUEST_MISMATCH" };
  if (r.job_id !== req.job_id || r.item_id !== req.item_id) return { ok: false, reason: "ITEM_MISMATCH" };
  if (answer.evidence_sha256 !== req.evidence.sha256 || answer.rule_digest !== req.rule_digest || answer.op !== req.op) return { ok: false, reason: "BINDING_MISMATCH" };
  return { ok: true, reason: null };
}
