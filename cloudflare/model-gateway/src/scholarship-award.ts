// CF-247 PR B "Scholarship award read on the reader container" (approved by name by the Platform Admin, 10 Dec 2026 10:42 AEDT, RULE 0).
// The second lane of the gateway: one scholarship award read of one stored page text. The model and the prompt are not written here: they come
// with the request from the job's signed settings, which the submitter built from the governed route ai_route_v1('scholarship_extraction') and
// the prompt registry (pipeline.prompt_templates, service scholarship_award). The gateway accepts them only when the prompt's SHA-256 equals the
// registry hash the request names and the model is the gateway's own pinned MODEL (one model, no fallback). Provider data collection is denied
// (s811), page text is untrusted and fenced (fenceSourceText after stripHiddenContent), the bill is reserved before the call and settled after it,
// and the daily cap of the shared ledger applies. Errors carry fixed codes only.
import { scholarshipExtractRequest, type BundlePart } from "../../../supabase/functions/coverage-sweep/sch-extract.ts"
import { fenceSourceText, stripHiddenContent } from "../../../supabase/functions/coverage-sweep/untrusted.ts"
import { descriptionCostQuote } from "../../../supabase/functions/coverage-sweep/description.ts"

export const AWARD_LANE = "scholarship-award-v1"
const json = (body: unknown, status = 200) => Response.json(body, { status })
const MAX_PART_CHARS = 60000  // fixed: a safety ceiling above the setting scholarship.award_page_chars, which the submitter applies
const MAX_TOKENS_CEILING = 6000  // fixed: a safety ceiling above the setting scholarship.award_max_tokens
type Ledger = { fetch: (url: string, init?: RequestInit) => Promise<Response> }
type GatewayEnv = { MODEL: string; OPENROUTER_API_KEY: string; DAILY_CAP_USD: string }

const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("")
export async function sha256Hex(s: string) { return hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s))) }

// the request a caller may send, reduced to what this lane allows; anything else is refused with a fixed code
export async function awardRequest(input: any, env: Pick<GatewayEnv, "MODEL">): Promise<{ req: any; parts: BundlePart[] } | { refused: string }> {
  if (!input || typeof input !== "object") return { refused: "BAD_BODY" }
  if (!/^[0-9a-f-]{36}$/.test(String(input.id || "")) || !Number.isFinite(input.cap_usd) || input.cap_usd <= 0) return { refused: "INVALID_AWARD_REQUEST" }
  if ("models" in input) return { refused: "FALLBACK_NOT_ALLOWED" }
  if (input.model !== env.MODEL) return { refused: "MODEL_NOT_ALLOWED" }
  if (typeof input.prompt !== "string" || !input.prompt || !/^[0-9a-f]{64}$/.test(String(input.prompt_sha256 || ""))) return { refused: "PROMPT_NOT_ALLOWED" }
  if ((await sha256Hex(input.prompt)) !== input.prompt_sha256) return { refused: "PROMPT_NOT_ALLOWED" }
  if (typeof input.prompt_version !== "string" || !input.prompt_version) return { refused: "PROMPT_NOT_ALLOWED" }
  const b = input.bundle
  const raw = Array.isArray(b?.parts) ? b.parts : []
  if (raw.length < 1 || raw.length > 2 || raw.some((p: any) => !p || !["page", "linked"].includes(p.id) || typeof p.text !== "string" || !p.text.trim()
      || p.text.length > MAX_PART_CHARS || typeof p.url !== "string")) return { refused: "INVALID_AWARD_BUNDLE" }
  // the page text is untrusted: hidden markup out, then fenced so it can never close or forge its fence
  const parts: BundlePart[] = raw.map((p: any) => ({ id: p.id, url: p.url, title: p.title ? String(p.title).slice(0, 300) : undefined,
    h1: p.h1 ? String(p.h1).slice(0, 300) : undefined, text: fenceSourceText(stripHiddenContent(p.text)) }))
  const maxTokens = Math.min(Math.max(1, Number(input.max_tokens) || 0), MAX_TOKENS_CEILING)
  const req: any = scholarshipExtractRequest(env.MODEL, input.prompt, { provider: String(b.provider || ""), country: b.country ?? null, currency: b.currency ?? null,
    scholarship: b.scholarship ?? null, parts }, maxTokens)
  // one model, no fallback, no provider data collection or retention (s811, ISM-2103)
  req.model = env.MODEL; req.temperature = 0
  req.provider = { data_collection: "deny", zdr: true, require_parameters: true, allow_fallbacks: false }
  delete req.models
  return { req, parts: raw }
}

export async function readScholarshipAward(input: any, env: GatewayEnv, ledger: Ledger, request: typeof fetch = fetch): Promise<Response> {
  if (!env.OPENROUTER_API_KEY || !env.MODEL) return json({ error: "PIN_UNAVAILABLE" }, 503)
  const a = await awardRequest(input, env)
  if ("refused" in a) return json({ error: a.refused }, a.refused === "BAD_BODY" || a.refused.startsWith("INVALID") ? 400 : 403)
  const prices = await request("https://openrouter.ai/api/v1/models", { signal: AbortSignal.timeout(15000) })  // fixed: API time-out
  if (!prices.ok) return json({ error: "PRICING_UNAVAILABLE" }, 503)
  const quote = descriptionCostQuote(a.req, await prices.json())
  if (!quote.ok || quote.max_cost_usd > input.cap_usd) return json({ error: "AWARD_CAP_OR_PRICING" }, 409)
  const send = (path: string, fields: object) => ledger.fetch("https://ledger/" + path, { method: "POST", body: JSON.stringify({ id: input.id, ...fields }) })
  const reservation = await send("pilot-reserve", { usd: quote.max_cost_usd, daily: Number(env.DAILY_CAP_USD) })
  if (!reservation.ok) return json({ error: "AWARD_RESERVED_OR_DAILY_CAP" }, 409)
  // after the reservation, a time-out or an absent bill keeps the whole ceiling; the reservation id cannot start a second call
  const upstream = await request("https://openrouter.ai/api/v1/chat/completions", { method: "POST",
    headers: { "content-type": "application/json", authorization: "Bearer " + env.OPENROUTER_API_KEY, "x-title": "StudySearch scholarship award read" },
    body: JSON.stringify({ ...a.req, provider: { ...a.req.provider, max_price: quote.provider_max_price } }), signal: AbortSignal.timeout(90000) })  // fixed: API time-out
  const data: any = await upstream.json().catch(() => null)
  const cost = data?.usage?.cost
  if (typeof cost === "number" && Number.isFinite(cost) && cost >= 0) await send("pilot-settle", { usd: cost })
  if (!upstream.ok || data?.model !== env.MODEL || typeof cost !== "number" || !Number.isFinite(cost) || cost < 0 || cost > quote.max_cost_usd)
    return json({ error: "AWARD_MODEL_OR_BILL_UNVERIFIED", ...(Number.isFinite(cost) && cost >= 0 ? { cost } : {}) }, 502)
  let answer: any
  try { answer = JSON.parse(data.choices[0].message.content) } catch { return json({ error: "INVALID_AWARD_ANSWER", cost }, 422) }
  if (!answer || typeof answer !== "object" || Array.isArray(answer)) return json({ error: "INVALID_AWARD_ANSWER", cost }, 422)
  return json({ id: input.id, lane: AWARD_LANE, model: env.MODEL, prompt_version: input.prompt_version, prompt_sha256: input.prompt_sha256, answer, cost,
    reserved: quote.max_cost_usd, tokens_in: data?.usage?.prompt_tokens ?? null, tokens_out: data?.usage?.completion_tokens ?? null })
}
