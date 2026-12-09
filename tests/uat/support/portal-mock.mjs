// v7.2 PR-D (9 Dec 2026): the Portal in a mocked browser, as s1529 runs it. Starts the Portal's own Vite server on a free port, signs in a
// synthetic counsellor and answers every database read from `replies` (rpc name → reply, or a function of the posted arguments). Synthetic
// data only; nothing reaches a real database.
import path from 'node:path'

export const SUPA = 'https://example.supabase.co'

export async function withPortal(page, replies, fn) {
  process.env.VITE_SUPABASE_URL = SUPA
  process.env.VITE_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_synthetic_test_key'
  const { createServer } = await import('vite')
  const root = path.resolve('portal')
  const srv = await createServer({ root, configFile: path.join(root, 'vite.config.js'), logLevel: 'error', server: { host: '127.0.0.1', port: 0, strictPort: false } })
  await srv.listen()
  const calls = []
  try {
    const base = `http://127.0.0.1:${srv.httpServer.address().port}`
    await page.addInitScript(([key]) => {
      const now = Math.floor(Date.now() / 1000)
      localStorage.setItem(key, JSON.stringify({ access_token: 'synthetic', refresh_token: 'synthetic', token_type: 'bearer', expires_in: 3600, expires_at: now + 3600,
        user: { id: '00000000-0000-4000-8000-000000000001', email: 'counsellor@example.test', aud: 'authenticated', role: 'authenticated', user_metadata: { full_name: 'Synthetic Counsellor' } } }))
    }, ['sb-example-auth-token'])
    const defaults = {
      admin_read: { authenticated: true, role_rank: 2, role: 'counsellor' },
      portal_settings_v1: { search_function_version: 'v2', priority_source_countries: ['IN', 'NP'] },
      portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }], markets: [{ code: 'IN', name: 'India' }] },
      portal_saved_list_v1: { items: [], saved_max: 50, compare_max: 4 },
      portal_search_index_v1: { on: false },
      portal_search_index_version_v1: { on: false },
    }
    await page.route(`${SUPA}/**`, async (route) => {
      const url = new URL(route.request().url())
      if (url.pathname.includes('/functions/v1/')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ items: [] }) })
      const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(url.pathname)
      const name = m ? m[1] : ''
      let body = {}
      try { body = route.request().postDataJSON() || {} } catch { body = {} }
      calls.push({ name, body })
      const r = Object.hasOwn(replies, name) ? replies[name] : defaults[name]
      const reply = typeof r === 'function' ? r(body) : r
      await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
    })
    await fn(base, calls)
  } finally { await srv.close() }
}
