// D63. A server-to-server bridge for the private model gateway. Every valid request consumes a short-lived database ticket.
const claimUrl = 'https://fxcwkweaxjtknorudmwp.supabase.co/rest/v1/rpc/engine_pilot_gateway_claim_v1'
type Env = { MODEL_GATEWAY: { fetch: (url: string, init: RequestInit) => Promise<Response> } }
export async function bridge(req: Request, env: Env, readClaim = fetch) {
  const path = new URL(req.url).pathname
  if (req.method === 'GET' && path === '/provider-quote-health') {
    return env.MODEL_GATEWAY.fetch('https://model-gateway/v1/provider-quote-health', {method:'GET'});
  }
  const quoteRead = path === '/provider-quotes'
  if (req.method !== 'POST' || (path !== '/plan' && !quoteRead)) return new Response(null, { status: 404 })
  const key = req.headers.get('apikey') || ''
  const size = Number(req.headers.get('content-length'))
  if (!key || !Number.isSafeInteger(size) || size <= 0 || size > 256) return new Response(null, { status: 403 })
  const body = await req.json().catch(() => null) as any
  if (![body?.p_ticket, body?.p_request].every(v => typeof v === 'string' && /^[a-f0-9-]{36}$/.test(v))) return new Response(null, { status: 403 })
  const url = quoteRead ? claimUrl.replace("engine_pilot_gateway_claim_v1", "small_provider_gateway_claim_v1") : claimUrl
  const claim = await readClaim(url, { method: 'POST', headers: { apikey: key, authorization: 'Bearer ' + key, 'content-type': 'application/json' },
    body: JSON.stringify({ p_request: body.p_request, p_ticket: body.p_ticket }), signal: AbortSignal.timeout(12000) })
  if (!claim.ok) return new Response(null, { status: 403 })
  const input: any = await claim.json()
  if (!input || input.id !== body.p_request || !input.cap_usd) return new Response(null, { status: 403 })
  return env.MODEL_GATEWAY.fetch(quoteRead ? 'https://model-gateway/v1/provider-quotes' : 'https://model-gateway/v1/engine-pilot', { method: 'POST', body: JSON.stringify(input) })
}
export default { fetch: (req: Request, env: Env) => bridge(req, env) }
