// studysearch-model-gateway (CF-247 s1605, S1-Build, 4 Dec 2026; Platform Admin 4 Dec 16:02 P0, the narrow first version of PA-012).
// The only place a model key is held for the reader platform. The reader container never holds a credential (DR-1); the reader gateway Worker
// (studysearch-reader-burst) reaches this Worker only through a service binding: this Worker has no public route (workers_dev false, no routes).
// It allows ONE model and ONE prompt (the released course description prompt, by its sha-256) and nothing else:
//   - model qwen/qwen3-30b-a3b-instruct-2507, no fallback model ("models" is refused; the provider may not fall back to another model);
//   - provider: data_collection "deny", zdr true, require_parameters true (ISM-2103, s811); temperature 0;
//   - a daily spend cap (DAILY_CAP_USD, US$5): the day's cost is kept in a Durable Object; a call that would start over the cap is refused.
// Errors carry fixed codes only.
// CF-247 PR B (approved by name 10 Dec 2026 10:42): a second lane, /v1/scholarship-award (scholarship-award.ts), serves the same pinned MODEL with
// the governed scholarship prompt the signed job settings carry, accepted only when its SHA-256 matches; deny, zdr and the reservation as above.
// CF-247 PR I (approved by name 10 Dec 2026 15:27): a third lane, /v1/unifinder-author (unifinder.ts), the same pinned MODEL with the governed UniFinder
// prompt the signed job settings carry (SHA-256 checked); it returns a proposal only; deny, zdr and the reservation as above.
// Release 229 §2 (fix inside PR I): that lane runs the governed route's approved cascade, each model its own pinned request (never a "models"
// array) with its own quote and reservation, moving on only after a 404, 429 or 5xx with no bill; the other lanes keep the one pinned MODEL.
import { COURSE_FIELDS, COURSE_PROMPT_VERSION } from "./course-fields.ts"
import { pilotPlan, readProviderQuotes, readCourseFields } from "./engine-pilot.ts"
import { readScholarshipAward } from "./scholarship-award.ts"  // PR B: the scholarship award lane (model and prompt from the signed job settings)
import { authorUnifinder } from "./unifinder.ts"  // PR I: the UniFinder authoring lane (model and prompt from the signed job settings)

export interface Env {
  OPENROUTER_API_KEY: string
  MODEL: string
  UNIFINDER_MODELS?: string  // release 229 §2: the UniFinder lane's ordered route models, given by the deploy from security.unifinder_lane_v1() (unifinder.ts)
  PROMPT_SHA256: string
  DAILY_CAP_USD: string
  MAX_TOKENS: string
  SPEND: DurableObjectNamespace
}

const j = (b: unknown, status = 200) => Response.json(b, { status })
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("")
const day = () => new Date().toISOString().slice(0, 10)  // fixed: the cap is per UTC day

// The request a caller may send, reduced to what the gateway allows; anything else is refused (null + reason)
export async function allowed(body: any, env: Pick<Env, "MODEL" | "PROMPT_SHA256" | "MAX_TOKENS">): Promise<{ req: any } | { refused: string }> {
  if (!body || typeof body !== "object") return { refused: "BAD_BODY" }
  if (body.model !== env.MODEL) return { refused: "MODEL_NOT_ALLOWED" }
  if ("models" in body) return { refused: "FALLBACK_NOT_ALLOWED" }
  const msgs = Array.isArray(body.messages) ? body.messages : []
  if (msgs.length !== 2 || msgs[0]?.role !== "system" || msgs[1]?.role !== "user" || typeof msgs[1]?.content !== "string") return { refused: "BAD_MESSAGES" }
  const sha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(String(msgs[0].content))))
  if (sha !== env.PROMPT_SHA256) return { refused: "PROMPT_NOT_ALLOWED" }
  const maxTokens = Math.min(Number(body.max_tokens) || 0, Number(env.MAX_TOKENS) || 1500) || Number(env.MAX_TOKENS) || 1500
  return { req: {
    model: env.MODEL, messages: msgs, temperature: 0, max_tokens: maxTokens,
    provider: { data_collection: "deny", zdr: true, require_parameters: true, allow_fallbacks: false },
    ...(body.response_format ? { response_format: body.response_format } : {}),
    usage: { include: true },
  } }
}

export class SpendLedger {
  constructor(private ctx: DurableObjectState) {
    ctx.storage.sql.exec("create table if not exists spend (day text primary key, usd real not null, calls integer not null)")
    ctx.storage.sql.exec("create table if not exists pilot_reservations (id text primary key, day text not null, usd real not null, settled integer not null default 0)")
  }
  async fetch(req: Request): Promise<Response> {
    const u = new URL(req.url), d = day()
    const row = () => this.ctx.storage.sql.exec("select usd, calls from spend where day = ?", d).toArray()[0] as any
    if (u.pathname === "/pilot-reserve" || u.pathname === "/pilot-settle") {
      const op = await req.json() as { id: string; usd: number; daily?: number }
      if (req.method !== "POST" || !/^[0-9a-f-]{36}$/.test(op.id) || !Number.isFinite(op.usd) || op.usd < 0) return j({ error: "INVALID" }, 400)
      return this.ctx.storage.transactionSync(() => {
        const sql = this.ctx.storage.sql
        const existing = sql.exec("select day,usd,settled from pilot_reservations where id=?", op.id).toArray()[0] as any
        if (u.pathname === "/pilot-reserve") {
          if (existing || !Number.isFinite(op.daily) || Number(row()?.usd || 0) + op.usd > Number(op.daily)) return j({ error: "REFUSED" }, 409)
          sql.exec("insert into pilot_reservations(id,day,usd) values(?,?,?)", op.id, d, op.usd)
          sql.exec("insert into spend(day,usd,calls) values(?,?,1) on conflict(day) do update set usd=usd+excluded.usd,calls=calls+1", d, op.usd)
        } else {
          if (!existing || existing.settled) return j({ error: "REFUSED" }, 409)
          sql.exec("update spend set usd=usd+? where day=?", op.usd - Number(existing.usd), existing.day)
          sql.exec("update pilot_reservations set settled=1,usd=? where id=?", op.usd, op.id)
        }
        return j({ ok: true })
      })
    }
    if (u.pathname === "/add") {
      const usd = Math.max(0, Number(u.searchParams.get("usd")) || 0)
      this.ctx.storage.sql.exec("insert into spend (day, usd, calls) values (?, ?, 1) on conflict (day) do update set usd = usd + excluded.usd, calls = calls + 1", d, usd)
    }
    const r = row()
    return j({ day: d, usd: Number(r?.usd || 0), calls: Number(r?.calls || 0) })
  }
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const u = new URL(req.url)
    const ledger = env.SPEND.get(env.SPEND.idFromName("daily"))
    if (req.method === "POST" && u.pathname === "/v1/engine-pilot") return pilotPlan(await req.json().catch(() => null), env, ledger)
    if (req.method === "POST" && u.pathname === "/v1/field_extract_ai_v1") return readCourseFields(await req.json().catch(() => null), env, ledger)
    if (req.method === "GET" && u.pathname === "/v1/field-extract-health") {
      return Response.json({ version: COURSE_PROMPT_VERSION, model: env.MODEL, fields: COURSE_FIELDS });
    }
    if (req.method === "GET" && u.pathname === "/v1/provider-quote-health") return Response.json({ version: "provider-small-quotes-v1" });
    if (req.method === "POST" && u.pathname === "/v1/provider-quotes") return readProviderQuotes(await req.json().catch(() => null), env, ledger)
    if (req.method === "POST" && u.pathname === "/v1/scholarship-award") return readScholarshipAward(await req.json().catch(() => null), env, ledger)
    if (req.method === "POST" && u.pathname === "/v1/unifinder-author") return authorUnifinder(await req.json().catch(() => null), env, ledger)  // PR I
    if (req.method === "GET" && u.pathname === "/v1/spend") return ledger.fetch("https://ledger/get")
    if (req.method !== "POST" || u.pathname !== "/v1/chat") return j({ error: "NOT_FOUND" }, 404)
    if (!env.OPENROUTER_API_KEY) return j({ error: "NOT_CONFIGURED" }, 503)
    const a = await allowed(await req.json().catch(() => null), env)
    if ("refused" in a) return j({ error: a.refused }, 403)
    const spent = await (await ledger.fetch("https://ledger/get")).json() as any
    if (Number(spent.usd) >= Number(env.DAILY_CAP_USD)) return j({ error: "DAILY_CAP_REACHED", day: spent.day, usd: spent.usd }, 429)
    const r = await fetch("https://openrouter.ai/api/v1/chat/completions", { method: "POST", body: JSON.stringify(a.req),
      headers: { "content-type": "application/json", authorization: `Bearer ${env.OPENROUTER_API_KEY}`, "x-title": "StudySearch model gateway" } })
    const d = await r.json().catch(() => null) as any
    const cost = Math.max(0, Number(d?.usage?.cost) || 0)
    await ledger.fetch(`https://ledger/add?usd=${cost}`)
    if (!r.ok || !d) return j({ error: "MODEL_HTTP_" + r.status }, 502)
    return j({ model: d.model || env.MODEL, choices: d.choices, usage: d.usage || null, cost })
  },
}
