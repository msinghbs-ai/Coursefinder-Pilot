// CF-247 PR B "Scholarship award read on the reader container" (approved by name by the Platform Admin, 10 Dec 2026 10:42 AEDT, RULE 0).
// Route scholarship_award_v1: one stored scholarship page text read for its award through the model gateway (service binding MODEL_GATEWAY).
// No page bytes are read and no container is started: the stored page text, the model and the prompt all come in the job's signed settings,
// which the database built (public.svc_scholarship_award_submit_v1) from the stored page_text_v1 reading, the governed route and the prompt
// registry. Nothing is written or admitted here; the database checks the answer against its reader rules and records it through the governed path.
// Pure apart from the gateway call it is given.

export const AWARD_TIMEOUT_MS = 100000;  // fixed: an API time-out, above the gateway's own 90 s upstream time-out

export type AwardSettings = { model: string; prompt: string; prompt_sha256: string; prompt_version: string; max_tokens: number; cap_usd: number };
export type AwardItem = { provider?: string; country?: string | null; currency?: string | null; scholarship?: string | null;
  parts?: { id: "page" | "linked"; url: string; title?: string; h1?: string; text: string }[]; refused?: string };

export type GatewayCall = (body: unknown) => Promise<Response>;

// one item: refused by the database's own reason, or the gateway's answer as the item's output (no answer is invented)
export async function readAward(settings: AwardSettings | undefined, item: AwardItem | undefined, call: GatewayCall, id: string = crypto.randomUUID()):
    Promise<{ ok: true; output: unknown } | { ok: false; reason: string; output?: unknown }> {
  if (!settings || typeof settings.prompt !== "string" || !/^[0-9a-f]{64}$/.test(String(settings.prompt_sha256 || "")) || !settings.model) return { ok: false, reason: "AWARD_SETTINGS_MISSING" };
  if (!item) return { ok: false, reason: "AWARD_ITEM_MISSING" };
  if (item.refused) return { ok: false, reason: String(item.refused).slice(0, 80) };
  if (!Array.isArray(item.parts) || !item.parts.length) return { ok: false, reason: "AWARD_PAGE_TEXT_MISSING" };
  const body = { id, cap_usd: Number(settings.cap_usd), model: settings.model, prompt: settings.prompt, prompt_sha256: settings.prompt_sha256,
    prompt_version: settings.prompt_version, max_tokens: Number(settings.max_tokens),
    bundle: { provider: item.provider || "", country: item.country ?? null, currency: item.currency ?? null, scholarship: item.scholarship ?? null, parts: item.parts } };
  const r = await call(body).catch((e) => new Response(JSON.stringify({ error: (e as Error)?.name === "TimeoutError" ? "TIMEOUT" : "UNREACHABLE" }), { status: 504 }));
  const o: any = await r.json().catch(() => ({ error: "BAD_JSON" }));
  if (!r.ok || !o || typeof o.answer !== "object") return { ok: false, reason: String(o?.error || `GATEWAY_HTTP_${r.status}`).slice(0, 80), ...(Number.isFinite(o?.cost) ? { output: { cost: o.cost } } : {}) };
  return { ok: true, output: { lane: o.lane, model: o.model, prompt_version: o.prompt_version, prompt_sha256: o.prompt_sha256, answer: o.answer, cost: o.cost,
    reserved: o.reserved, tokens_in: o.tokens_in ?? null, tokens_out: o.tokens_out ?? null } };
}
