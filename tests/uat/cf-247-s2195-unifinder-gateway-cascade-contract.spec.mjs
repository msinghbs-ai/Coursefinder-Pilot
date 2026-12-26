// Guards: CF-247 s2195, COORD-S1 release 229 §2 (fix inside PR I "UniFinder runner in the reader container", approved by name by the Platform Admin 10 Dec 2026 15:27; cascade approved 22 Dec 06:18): the gateway's UniFinder lane runs the governed route's ordered models, each as its own pinned request with its own quote and reservation, moving on only after an upstream 404, 429 or 5xx with no bill; an answered reply never moves on; the answer names its model; every model refusing names each status; never a "models" array; deny and zdr kept; the list comes from the route at deploy, no model in code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { build } from 'esbuild'

const GW = fs.readFileSync('cloudflare/model-gateway/src/unifinder.ts', 'utf8')
const DEPLOY = fs.readFileSync('.github/workflows/cloudflare-model-gateway-deploy.yml', 'utf8')
const WRANGLER = fs.readFileSync('cloudflare/model-gateway/wrangler.jsonc', 'utf8')
let U
test.beforeAll(async () => {
  const out = await build({ entryPoints: ['cloudflare/model-gateway/src/unifinder.ts'], bundle: true, format: 'esm', platform: 'neutral', write: false, logLevel: 'silent' })
  U = await import('data:text/javascript;base64,' + Buffer.from(out.outputFiles[0].text).toString('base64'))
})

// invented route and request (no real model, university or page): three models in the route's order
const M = ['vendor-a/model-one', 'vendor-b/model-two', 'vendor-c/model-three']
const PROMPT = 'Propose rule values with evidence ids and exact quotes. Answer in JSON.'
const sha = async (t) => Buffer.from(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(t))).toString('hex')
const env = (extra = {}) => ({ MODEL: M[0], OPENROUTER_API_KEY: 'test-key', DAILY_CAP_USD: '5', UNIFINDER_MODELS: M.join(','), ...extra })
async function input(extra = {}) {
  return { id: '00000000-0000-4000-8000-000000000001', cap_usd: 0.05, model: M[0], prompt: PROMPT, prompt_sha256: await sha(PROMPT), prompt_version: 'unifinder_prompts:9',
    max_tokens: 500, bundle: { provider: 'Example Institute', country: 'XX', field: 'entry', parts: [{ evidence_id: '00000000-0000-4000-8000-0000000000e1', url: 'https://example.invalid/a', text: 'Entry: example text.' }] }, ...extra }
}
const prices = { data: M.map((id) => ({ id, pricing: { prompt: '0.0000001', completion: '0.0000002' } })) }
// a stand-in OpenRouter: each model answers as the script says; every chat request is kept
function upstream(script) {
  const sent = []
  const request = async (url, init) => {
    if (String(url).endsWith('/models')) return Response.json(prices)
    const body = JSON.parse(init.body); sent.push(body)
    const s = script[body.model] ?? { status: 404 }
    if (s.status === 200) return Response.json({ model: s.model ?? body.model, usage: { cost: 0.0001, prompt_tokens: 10, completion_tokens: 5 }, choices: [{ message: { content: s.content ?? '{"proposals": []}' } }] })
    return Response.json({ error: { code: s.status, message: 'provider text that must never be passed on' }, ...(s.cost !== undefined ? { usage: { cost: s.cost } } : {}) }, { status: s.status })
  }
  return { request, sent }
}
function ledger() {
  const calls = []
  return { calls, fetch: async (url, init) => { const b = JSON.parse(init.body); calls.push([url.split('/').pop(), b.id, b.usd]); return Response.json({ ok: true }) } }
}

test('the first model answers: one request, that model named, no next model asked', async () => {
  const u = upstream({ [M[0]]: { status: 200 } }), l = ledger()
  const r = await U.authorUnifinder(await input(), env(), l, u.request)
  const o = await r.json()
  expect(r.status).toBe(200)
  expect(o.model).toBe(M[0])
  expect(o.refusals).toBeUndefined()
  expect(u.sent.map((b) => b.model)).toEqual([M[0]])
})

test('a 404 then a 429 with no bill asks the next model each time, each with its own reservation; the answer names the third model', async () => {
  const u = upstream({ [M[0]]: { status: 404 }, [M[1]]: { status: 429 }, [M[2]]: { status: 200 } }), l = ledger()
  const o = await (await U.authorUnifinder(await input(), env(), l, u.request)).json()
  expect(o.model).toBe(M[2])
  expect(o.refusals).toEqual([{ model: M[0], upstream_status: 404, upstream_code: 404 }, { model: M[1], upstream_status: 429, upstream_code: 429 }])
  expect(u.sent.map((b) => b.model)).toEqual(M)
  for (const b of u.sent) {
    expect('models' in b).toBe(false)  // never a models array: each request names one model
    expect(b.provider).toMatchObject({ data_collection: 'deny', zdr: true, require_parameters: true, allow_fallbacks: false })
  }
  const reserves = l.calls.filter((c) => c[0] === 'pilot-reserve')
  expect(reserves.length).toBe(3)
  expect(reserves[0][1]).toBe('00000000-0000-4000-8000-000000000001')
  expect(new Set(reserves.map((c) => c[1])).size).toBe(3)  // its own reservation per model
  expect(JSON.stringify(o)).not.toContain('provider text')
})

test('a 5xx moves on; a 400, a refusal with a bill, or an answered but invalid reply does not', async () => {
  let u = upstream({ [M[0]]: { status: 503 }, [M[1]]: { status: 200 } })
  expect((await (await U.authorUnifinder(await input(), env(), ledger(), u.request)).json()).model).toBe(M[1])
  u = upstream({ [M[0]]: { status: 400 }, [M[1]]: { status: 200 } })
  let r = await U.authorUnifinder(await input(), env(), ledger(), u.request)
  expect((await r.json()).error).toBe('UNIFINDER_UPSTREAM_HTTP_400')
  expect(u.sent.length).toBe(1)
  u = upstream({ [M[0]]: { status: 502, cost: 0.002 }, [M[1]]: { status: 200 } })
  r = await U.authorUnifinder(await input(), env(), ledger(), u.request)
  expect(await r.json()).toMatchObject({ error: 'UNIFINDER_UPSTREAM_HTTP_502', cost: 0.002 })
  expect(u.sent.length).toBe(1)
  u = upstream({ [M[0]]: { status: 200, content: 'not json' }, [M[1]]: { status: 200 } })
  r = await U.authorUnifinder(await input(), env(), ledger(), u.request)
  expect((await r.json()).error).toBe('INVALID_UNIFINDER_ANSWER')
  expect(u.sent.length).toBe(1)
  // an answer that names another model than the one asked is not accepted
  u = upstream({ [M[0]]: { status: 200, model: M[1] } })
  expect((await (await U.authorUnifinder(await input(), env(), ledger(), u.request)).json()).error).toBe('UNIFINDER_MODEL_UNVERIFIED')
})

test('every model refuses: the code names each status in order', async () => {
  const u = upstream({ [M[0]]: { status: 404 }, [M[1]]: { status: 404 }, [M[2]]: { status: 429 } })
  const r = await U.authorUnifinder(await input(), env(), ledger(), u.request)
  const o = await r.json()
  expect(r.status).toBe(502)
  expect(o.error).toBe('UNIFINDER_ALL_REFUSED_404_404_429')
  expect(o.refusals.map((x) => [x.model, x.upstream_status])).toEqual([[M[0], 404], [M[1], 404], [M[2], 429]])
})

test('the request must name the route\'s first model; with no route list the pinned MODEL alone serves, as before; a models array is refused', async () => {
  expect(await U.unifinderRequest(await input({ model: M[1] }), env())).toEqual({ refused: 'MODEL_NOT_ALLOWED' })
  expect(await U.unifinderRequest(await input({ models: M }), env())).toEqual({ refused: 'FALLBACK_NOT_ALLOWED' })
  expect(U.laneModels(env())).toEqual(M)
  expect(U.laneModels(env({ UNIFINDER_MODELS: '' }))).toEqual([M[0]])
  expect(U.laneModels(env({ UNIFINDER_MODELS: `${M[0]},${M[0]}` }))).toEqual([M[0]])  // a repeated model is no list
  const u = upstream({ [M[0]]: { status: 404 }, [M[1]]: { status: 200 } })
  const o = await (await U.authorUnifinder(await input(), env({ UNIFINDER_MODELS: '' }), ledger(), u.request)).json()
  expect(o.error).toBe('UNIFINDER_UPSTREAM_HTTP_404')
  expect(u.sent.map((b) => b.model)).toEqual([M[0]])
})

test('no model in code: the list is read from the governed route at deploy; the daily cap is not raised here', () => {
  expect(GW).not.toMatch(/qwen|mistral|mimo|claude|gpt-|openai\//i)
  expect(DEPLOY).toContain('security.unifinder_lane_v1()')
  // s2197: no read_only flag (its role cannot execute security functions); the query is a plain select and a failed read is named with its status
  expect(DEPLOY).not.toContain('read_only: true')
  expect(DEPLOY).toContain('UniFinder route read: HTTP $code')
  // s2198 (release 239 §4): a failed read prints only the numeric status and a fixed reason word, never response text
  expect(DEPLOY).toContain('UniFinder route read: HTTP $code route_read_failed"')
  expect(DEPLOY).not.toMatch(/head -c \d+ "\$RUNNER_TEMP\/r\.json"/)
  expect(DEPLOY).toContain('case "$code" in \'\'|*[!0-9]*) code=000 ;; esac')
  expect((DEPLOY.match(/database\/query/g) || []).length).toBe(1)
  expect(DEPLOY).toContain('${UNIFINDER_MODELS:+--var "UNIFINDER_MODELS:$UNIFINDER_MODELS"}')
  expect(WRANGLER).not.toContain('UNIFINDER_MODELS')
  expect(WRANGLER).toContain('"DAILY_CAP_USD": "5"')
})
