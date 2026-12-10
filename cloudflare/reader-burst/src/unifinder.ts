// CF-247 PR I "UniFinder runner in the reader container" (approved by name by the Platform Admin, 10 Dec 2026 15:27 AEDT, RULE 0).
// Route unifinder_v1: one UniFinder authoring call for one university and field through the model gateway (service binding MODEL_GATEWAY).
// No page bytes are read and no container is started: the stored page texts, the current configuration, the registered rule keys, the model and
// the prompt all come in the job's signed settings, which the database built from stored own-site copies (sample rules of 10 Dec 15:29), the
// governed route and the governed UniFinder prompt. Nothing is written or admitted here; the database checks the proposal and saves at most a draft.
// Pure apart from the gateway call it is given.

export const UNIFINDER_TIMEOUT_MS = 100000;  // fixed: an API time-out, above the gateway's own 90 s upstream time-out

export type UnifinderSettings = { model: string; prompt: string; prompt_sha256: string; prompt_version: string; max_tokens: number; cap_usd: number };
export type UnifinderItem = { provider?: string; country?: string | null; field?: string; current?: unknown; rule_keys?: unknown[];
  parts?: { evidence_id: string; url: string; title?: string; text: string }[]; refused?: string };
export type GatewayCall = (body: unknown) => Promise<Response>;

// one item: refused by the database's own reason, or the gateway's answer as the item's output (no answer is invented)
export async function authorItem(settings: UnifinderSettings | undefined, item: UnifinderItem | undefined, call: GatewayCall, id: string = crypto.randomUUID()):
    Promise<{ ok: true; output: unknown } | { ok: false; reason: string; output?: unknown }> {
  if (!settings || typeof settings.prompt !== "string" || !/^[0-9a-f]{64}$/.test(String(settings.prompt_sha256 || "")) || !settings.model) return { ok: false, reason: "UNIFINDER_SETTINGS_MISSING" };
  if (!item) return { ok: false, reason: "UNIFINDER_ITEM_MISSING" };
  if (item.refused) return { ok: false, reason: String(item.refused).slice(0, 80) };
  if (!Array.isArray(item.parts) || !item.parts.length) return { ok: false, reason: "UNIFINDER_PAGE_TEXT_MISSING" };
  const body = { id, cap_usd: Number(settings.cap_usd), model: settings.model, prompt: settings.prompt, prompt_sha256: settings.prompt_sha256,
    prompt_version: settings.prompt_version, max_tokens: Number(settings.max_tokens),
    bundle: { provider: item.provider || "", country: item.country ?? null, field: item.field, current: item.current ?? null, rule_keys: item.rule_keys ?? [], parts: item.parts } };
  const r = await call(body).catch((e) => new Response(JSON.stringify({ error: (e as Error)?.name === "TimeoutError" ? "TIMEOUT" : "UNREACHABLE" }), { status: 504 }));
  const o: any = await r.json().catch(() => ({ error: "BAD_JSON" }));
  if (!r.ok || !o || typeof o.answer !== "object") return { ok: false, reason: String(o?.error || `GATEWAY_HTTP_${r.status}`).slice(0, 80), ...(Number.isFinite(o?.cost) ? { output: { cost: o.cost } } : {}) };
  return { ok: true, output: { lane: o.lane, model: o.model, prompt_version: o.prompt_version, prompt_sha256: o.prompt_sha256, answer: o.answer, cost: o.cost,
    reserved: o.reserved, tokens_in: o.tokens_in ?? null, tokens_out: o.tokens_out ?? null } };
}
