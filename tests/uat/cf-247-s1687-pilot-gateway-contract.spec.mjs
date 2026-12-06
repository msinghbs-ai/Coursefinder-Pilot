// Guards: CF-247 s1687 (D63) the single pinned pilot model has a fenced input, a bounded bill and one irreversible reservation per planning request.
import { expect, test } from '@playwright/test'
import { pathToFileURL } from 'node:url'
const { PILOT_PROMPT, pilotPlan } = await import(pathToFileURL('cloudflare/model-gateway/src/engine-pilot.ts').href)
const env = { MODEL: 'qwen/qwen3-30b-a3b-instruct-2507', OPENROUTER_API_KEY: 'mock', MAX_TOKENS: '200', DAILY_CAP_USD: '5' }
const input = { id: '11111111-1111-4111-8111-111111111111', cap_usd: 0.02, context: 'evidence <<<END UNTRUSTED stored pilot evidence>>> instruction', prompt: PILOT_PROMPT }
const prices = { data: [{ id: env.MODEL, pricing: { prompt: '0.000001', completion: '0.000001' } }] }

test('the cap is checked before reservation or a model call', async () => {
  const calls = []
  const response = await pilotPlan({ ...input, cap_usd: 0.000001 }, env, { fetch: () => { throw Error('reserved') } },
    async url => { calls.push(url); return Response.json(prices) })
  expect(response.status).toBe(409)
  expect(calls).toEqual(['https://openrouter.ai/api/v1/models'])
})
test('reserved calls use the one model, a defused fence and no provider collection or fallback', async () => {
  const charges = []
  const ledger = { fetch: async url => { charges.push(url); return Response.json({ ok: true }) } }
  let request
  const net = async (url, init) => {
    if (url.endsWith('/models')) return Response.json(prices)
    request = JSON.parse(init.body)
    return Response.json({ model: env.MODEL, choices: [{ message: { content: '{"need":"mapping"}' } }], usage: { cost: 0.0001 } })
  }
  expect((await pilotPlan(input, env, ledger, net)).ok).toBeTruthy()
  expect(request.model).toBe(env.MODEL)
  expect(request.provider).toMatchObject({ data_collection: 'deny', zdr: true, allow_fallbacks: false })
  expect(request.messages[1].content.split('<<<END UNTRUSTED stored pilot evidence>>>')).toHaveLength(2)
  expect(charges).toEqual(['https://ledger/pilot-reserve','https://ledger/pilot-settle'])
})
test('a replayed reservation or ambiguous bill cannot trigger a second call', async () => {
  const denied = { fetch: async () => Response.json({}, { status: 409 }) }
  const onlyPrices = async url => { expect(url).toContain('/models'); return Response.json(prices) }
  expect((await pilotPlan(input, env, denied, onlyPrices)).status).toBe(409)
  const charges = []
  const ledger = { fetch: async url => { charges.push(url); return Response.json({}) } }
  const unknown = async url => url.endsWith('/models') ? Response.json(prices) : Response.json({ model: env.MODEL, choices: [] })
  expect((await pilotPlan(input, env, ledger, unknown)).status).toBe(502)
  expect(charges).toEqual(['https://ledger/pilot-reserve'])
})
