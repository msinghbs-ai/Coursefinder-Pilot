// Guards: CF-247 s1782 (COORD-20261207-313 U-5 and U-6; next-wave plan W2-5, W3-2, W3-4): Home shows admitted rows that are not served by university, the cost per admitted row by university with Tier 1 and Tier 2 and the credits spent where nothing was admitted, pages through the cost table, and says the accuracy audit is not measured instead of showing a figure.
import { expect, test } from '@playwright/test'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../../admin/', import.meta.url))
const page1 = {
  observed_at: '2026-12-07T09:00:00Z',
  accuracy: { measured: false, reason: 'No independent re-read sample exists yet (next-wave plan W3-2, S2-Build B-8).' },
  served: {
    totals: { admitted: 120, showing: 100, not_published: 15, not_found: 5, not_checked: 0, universities: 2, unplaced: 0 },
    universities: [
      { provider_id: 'p1', provider: 'Example University', admitted: 60, showing: 40, not_published: 15, not_found: 5, not_checked: 0,
        fields: [{ field: 'aer', admitted: 30, not_served: 20 }, { field: 'fees', admitted: 30, not_served: 0 }] },
      { provider_id: 'p2', provider: 'Fully Served University', admitted: 60, showing: 60, not_published: 0, not_found: 0, not_checked: 0, fields: [] },
    ],
  },
  cost: {
    window_days: 7, usd_per_credit: 0.00099, page: 1, page_size: 2,
    totals: { credits: 3000, firecrawl_usd: 2.97, ai_usd: 0.5, rows_admitted: 120, usd_per_row: 0.0289, universities: 3, universities_with_rows: 2,
      universities_spending: 2, credits_without_rows: 2000, universities_spending_without_rows: 1, rows_tier1_only: 60, unplaced_credits: 0 },
    universities: [
      { provider_id: 'p3', provider: 'Crawled Not Admitted College', credits: 2000, firecrawl_usd: 1.98, rows: 0, usd_per_row: null, tier: 'tier2' },
      { provider_id: 'p1', provider: 'Example University', credits: 1000, firecrawl_usd: 0.99, rows: 60, usd_per_row: 0.0165, tier: 'tier2' },
    ],
  },
}
const page2 = { ...page1, cost: { ...page1.cost, page: 2, universities: [
  { provider_id: 'p2', provider: 'Fully Served University', credits: 0, firecrawl_usd: 0, rows: 60, usd_per_row: 0, tier: 'tier1' }] } }
let server
let base

test.beforeAll(async () => {
  server = await createServer({
    root, logLevel: 'silent',
    define: {
      'import.meta.env.VITE_SUPABASE_URL': JSON.stringify('https://example.supabase.co'),
      'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY': JSON.stringify('sb_publishable_coursefinder_test'),
    },
    server: { host: '127.0.0.1', port: 0, hmr: false },
  })
  await server.listen()
  base = `http://127.0.0.1:${server.httpServer.address().port}`
})

test.afterAll(async () => { await server?.close() })

async function signIn(page, rank, responses) {
  const user = { id: '00000000-0000-0000-0000-000000000010', email: 'admin@example.test', aud: 'authenticated',
    role: 'authenticated', app_metadata: {}, user_metadata: {} }
  const session = { user, access_token: 'mock-token', refresh_token: 'mock-refresh', token_type: 'bearer',
    expires_in: 360000, expires_at: Math.floor(Date.now() / 1000) + 360000 }
  const calls = []
  await page.addInitScript(value => localStorage.setItem('studysearch-admin-auth', JSON.stringify(value)), session)
  await page.route('https://example.supabase.co/**', route => {
    const path = new URL(route.request().url()).pathname
    if (path.startsWith('/auth/v1/')) return route.fulfill({ json: user })
    const name = path.split('/').at(-1)
    if (name === 'admin_read') return route.fulfill({ json: { authenticated: true, role_rank: rank, role: rank >= 6 ? 'platform_admin' : rank === 4 ? 'pipeline_operator' : 'curator' } })
    calls.push({ name, body: route.request().postDataJSON() })
    if (typeof responses[name] === 'function') return route.fulfill({ json: responses[name](route.request().postDataJSON()) })
    if (Object.hasOwn(responses, name)) return route.fulfill({ json: responses[name] })
    return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Could not find the function' } })
  })
  return calls
}


test('Home shows admitted but not served, cost per admitted row by university and an unmeasured accuracy audit', async ({ page }) => {
  const calls = await signIn(page, 6, {
    admin_brain_overview_v1: { classes: 13, active_playbooks: 1, queued: 2, solved: 5, exceptions: 1 },
    admin_brain_streams_v1: {},
    admin_served_and_cost_v1: body => (body?.p_page === 2 ? page2 : page1),
  })
  await page.goto(`${base}/#/`)
  const served = page.locator('section.card', { has: page.getByRole('heading', { name: 'Admitted but not served' }) })
  await expect(served.getByText('15 not published · 5 not found · 0 not checked')).toBeVisible()
  await expect(served.getByRole('cell', { name: 'Example University' })).toBeVisible()
  await expect(served.getByRole('cell', { name: 'Fully Served University' })).toHaveCount(0)
  await expect(served.getByRole('cell', { name: 'Aer 20' })).toBeVisible()

  const cost = page.locator('section.card', { has: page.getByRole('heading', { name: 'Cost per admitted row' }) })
  await expect(cost.getByText('2,000 credits went to 1 universities and providers that admitted no row in these 7 days.')).toBeVisible()
  await expect(cost.getByRole('cell', { name: 'No row admitted' })).toBeVisible()
  await expect(cost.getByText('60 at universities that spent no credits (Tier 1)')).toBeVisible()
  await cost.getByRole('button', { name: 'Next' }).click()
  await expect(cost.getByRole('cell', { name: 'Tier 1 ($0)' })).toBeVisible()
  expect(calls.filter(call => call.name === 'admin_served_and_cost_v1').map(call => call.body)).toEqual([{ p_page: 1 }, { p_page: 2 }])

  await expect(page.getByText('Not measured yet. No independent re-read sample exists yet (next-wave plan W3-2, S2-Build B-8).')).toBeVisible()
})
