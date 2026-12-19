// Untether-Core C1 (UNTETHER-01 phase 3; COORD-S1 UI-6 B, release 56 decision 4: S2-Build builds C1, S1-Build integrates and deploys).
// The shared contract of every container read operation (C1 spec draft §0, admin 2026-12-20/s2-build/C1-OPERATION-SPECS-DRAFT.md):
//   - an operation is chosen and parameterised only by reader rule keys (pipeline.reader_rule_keys); it refuses an unknown or missing key;
//   - it reads only the evidence bytes it is handed, checked against their SHA-256, and the rules, checked against their digest;
//   - it returns a typed result whose every value points to a span of the evidence, and the whole answer is signed (HMAC-SHA256 over the canonical
//     JSON without the signature) with the key the container is started with;
//   - it fetches nothing, writes nothing and holds no catalogue value (no provider, host, course code, word list, pattern, amount or date).
// No imports: the same module runs in the container (Deno) and in the Playwright specs (Node).

export const REFUSALS = ["EVIDENCE_HASH_MISMATCH", "RULE_DIGEST_MISMATCH", "RULE_KEY_UNKNOWN", "RULE_KEY_MISSING", "RULE_VALUE_INVALID",
  "CONTENT_TYPE_UNSUPPORTED", "TOO_LARGE", "NO_MATCH", "AMBIGUOUS", "SIGNING_KEY_MISSING"] as const;
export type Refusal = typeof REFUSALS[number];

export type Span = { id: string; kind: "line" | "cell" | "char"; stream?: "rows" | "headings" | "lines"; row: number; col?: number | null; start?: number | null; end?: number | null; text: string };
export type OpRequest = { job_id?: string; op: string; op_version: number;
  evidence: { evidence_id?: string; sha256: string; content_type: string; text?: string; bytes_b64?: string };
  rules: { field: string; keys: Record<string, unknown> }; rule_digest: string; input?: Record<string, unknown> };

/** Canonical JSON: object keys sorted, arrays in order, no spaces. The digest and the signature are taken over this form. */
export function canonicalJson(v: unknown): string {
  if (Array.isArray(v)) return "[" + v.map(canonicalJson).join(",") + "]";
  if (v && typeof v === "object") return "{" + Object.keys(v as object).sort().filter((k) => (v as Record<string, unknown>)[k] !== undefined)
    .map((k) => JSON.stringify(k) + ":" + canonicalJson((v as Record<string, unknown>)[k])).join(",") + "}";
  return JSON.stringify(v ?? null);
}
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
export async function sha256Hex(data: string | Uint8Array): Promise<string> {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  return hex(await crypto.subtle.digest("SHA-256", bytes));
}
export async function ruleDigest(rules: OpRequest["rules"]): Promise<string> { return sha256Hex(canonicalJson(rules)); }
async function hmac(key: string, msg: string): Promise<string> {
  const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(msg)));
}
// the signed message is domain-separated from the gateway's request signatures (method, path, id, time, slot and body hash, joined by new lines)
const DOMAIN = "ss-reader-op-result-v1\n";  // fixed: signature domain
/** Signs an answer: HMAC-SHA256 over the domain line and its canonical JSON without the signature field. */
export async function sign<T extends Record<string, unknown>>(answer: T, key: string): Promise<T & { signature: string }> {
  const { signature: _drop, ...rest } = answer as T & { signature?: string };
  return { ...(rest as T), signature: await hmac(key, DOMAIN + canonicalJson(rest)) };
}
/** True when the answer's signature is the HMAC of its own canonical JSON (a changed byte anywhere fails). */
export async function verify(answer: Record<string, unknown>, key: string): Promise<boolean> {
  const { signature, ...rest } = answer as Record<string, unknown> & { signature?: string };
  return typeof signature === "string" && signature === await hmac(key, DOMAIN + canonicalJson(rest));
}

/** The rule keys an operation reads: each key is required or optional and has the value kind of pipeline.reader_rule_keys. */
export type KeySpec = { key: string; kind: "regex_list" | "text_list" | "pattern_list" | "number_pair" | "enum" | "enum_list"; required: boolean };
export function checkKeys(keys: Record<string, unknown>, spec: KeySpec[]): { ok: true } | { ok: false; reason: Refusal; key: string } {
  const known = new Set(spec.map((s) => s.key));
  for (const k of Object.keys(keys || {})) if (!known.has(k)) return { ok: false, reason: "RULE_KEY_UNKNOWN", key: k };
  for (const s of spec) {
    const v = (keys || {})[s.key];
    if (v === undefined || v === null) { if (s.required) return { ok: false, reason: "RULE_KEY_MISSING", key: s.key }; continue; }
    if (s.kind === "number_pair") { if (!Array.isArray(v) || v.length !== 2 || !v.every((x) => Number.isFinite(Number(x)))) return { ok: false, reason: "RULE_VALUE_INVALID", key: s.key }; continue; }
    if (!Array.isArray(v) || !v.every((x) => typeof x === "string")) return { ok: false, reason: "RULE_VALUE_INVALID", key: s.key };
    if (s.kind === "regex_list" || s.kind === "pattern_list") for (const x of v as string[]) { try { new RegExp(x) } catch { return { ok: false, reason: "RULE_VALUE_INVALID", key: s.key } } }
  }
  return { ok: true };
}

/** The checks every operation makes before it reads: the size, the evidence hash, the rule digest and the key set. */
export async function admitBytes(req: OpRequest, spec: KeySpec[], bytes: Uint8Array, maxBytes: number): Promise<{ ok: true } | { ok: false; reason: Refusal; key?: string }> {
  if (bytes.length > maxBytes) return { ok: false, reason: "TOO_LARGE" };
  if (await sha256Hex(bytes) !== String(req.evidence?.sha256 || "")) return { ok: false, reason: "EVIDENCE_HASH_MISMATCH" };
  if (await ruleDigest(req.rules) !== String(req.rule_digest || "")) return { ok: false, reason: "RULE_DIGEST_MISMATCH" };
  return checkKeys(req.rules?.keys || {}, spec);
}
