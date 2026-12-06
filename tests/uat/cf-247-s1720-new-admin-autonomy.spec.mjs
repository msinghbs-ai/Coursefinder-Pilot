// Guards: D68, amended D70 (COORD-275 and COORD-278), s1699 and s121. The new Admin uses the signed Brain reads for Autonomy, Australian course coverage and Onboarding, with Home and Exceptions usable at phone width.
import { expect, test } from '@playwright/test'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../../admin/', import.meta.url))
const sampleOver = { classes: 13, active_playbooks: 1, queued: 2, solved: 5, exceptions: 1 }
const sampleException = {
  gap_id: 134, class_key: 'qualification_dispatch_blocked', version: 1, state: 'exception',
  opened_at: '2026-12-06T06:30:00Z', scope_kind: 'module', module: 'fees', reason_code: 'qualification_dispatch_blocked',
}
const reads = {
  admin_brain_overview_v1: sampleOver,
  admin_brain_exceptions_v1: [sampleException],
  admin_brain_roadblocks_v1: [sampleException],
  admin_brain_playbooks_v1: [
    { class_key: 'stall', label: 'Workflow stalled', version: 1, active: true, position: 1, action_kind: 'observe_dispatcher', enabled: true, attempts: 4, solved: 3 },
  ],
  admin_brain_learning_v1: {
    rankings: [{ class_key: 'stall', version: 1, position: 1, recommended_position: 2, week_start: '2026-11-30T00:00:00Z',
      sample_count: 4, solved_count: 3, median_usd: 0, median_ms: 1200 }],
    candidates: [{ class_key: 'stall', field: 'fees', fix_action: 'retry_with_source', resolved_holds: 3 }],
  },
  admin_brain_digest_v1: [{ hour: '2026-12-06T07:00:00Z', opened: 2, solved: 1, exceptions: 0, actual_usd: 3.12 }],
}
const observedAt = '2026-12-06T07:00:00Z'
const streams = {
  country: 'AU', hour: observedAt, observed_at: observedAt, reporting_year: 2027,
  provider_types: [{ provider_type: 'university', providers: 4, courses: 40,
    fields: { fees: 17, intakes: 0, entry: 13, links: 31, english: 19, description: 4 } }],
}
const onboarding = {
  observed_at: observedAt,
  workflows: [{ template_key: 'university.standard', version: 2, label: 'University onboarding', due: 3, held: 1, done_24h: 0 }],
  providers: [{ country_code: 'AU', status: 'find_website', total: 7 }],
  source_inductions: [{ country_code: 'NZ', status: 'review', total: 2 }],
}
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

async function signIn(page, rank = 6, responses = reads) {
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
    if (name === 'admin_read') return route.fulfill({ json: { authenticated: true, role_rank: rank, role: rank === 6 ? 'platform_admin' : 'curator' } })
    calls.push(name)
    if (Object.hasOwn(responses, name)) return route.fulfill({ json: responses[name] })
    return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Could not find the function' } })
  })
  return calls
}

test('Home reads engine activity and opens exceptions by Sydney day', async ({ page }) => {
  await signIn(page)
  await page.goto(base)
  await expect(page.getByRole('heading', { name: 'Home' })).toBeVisible()
  await expect(page.getByText('Roadblocks solved')).toBeVisible()
  await expect(page.getByText('Spend today')).toBeVisible()
  await page.getByRole('link', { name: 'View exceptions' }).click()
  await expect(page.getByRole('heading', { name: '6 December 2026' })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Qualification dispatch blocked' })).toBeVisible()
  await expect(page.getByText('Version 1')).toBeVisible()
  await expect(page.getByRole('button', { name: /resolve|approve|reject/i })).toHaveCount(0)
})

test('a Curator opens Home without reading Brain data and cannot open Exceptions', async ({ page }) => {
  const calls = await signIn(page, 3)
  await page.goto(base)
  await expect(page.getByText('Autonomy figures are available to Platform Admins.')).toBeVisible()
  await page.goto(`${base}/#/exceptions`)
  await expect(page.getByRole('alert')).toHaveText('This screen needs a higher role than yours.')
  expect(calls.filter(name => name.startsWith('admin_brain_'))).toEqual([])
})

test('each live screen uses its own read and missing Onboarding has a plain status', async ({ page }) => {
  await signIn(page)
  for (const [path, value] of [
    ['roadblocks', 'Needs a person'], ['playbooks', 'Step 1 → 2'], ['learning', 'Retry with source'], ['digest', 'US$3.12'],
    ['onboarding', 'Not available yet'],
  ]) {
    await page.goto(`${base}/#/${path}`)
    await expect(page.getByText(value, { exact: true })).toBeVisible()
  }
})

test('Home shows the reporting year, admitted counts and remaining gaps from the coverage snapshot', async ({ page }) => {
  const calls = await signIn(page, 6, { ...reads, admin_brain_streams_v1: streams })
  await page.goto(base)
  const coverage = page.getByRole('region', { name: 'Australian course coverage' })
  await expect(coverage.getByText('17 of 40', { exact: false })).toBeVisible()
  await expect(coverage.getByText('23 missing', { exact: true })).toBeVisible()
  await expect(coverage.getByText('0 of 40', { exact: false })).toBeVisible()
  await expect(coverage.getByText('40 missing', { exact: true })).toBeVisible()
  await expect(coverage.getByText(/Fees and dated intakes are for 2027/)).toBeVisible()
  const overviewReads = calls.filter(name => name === 'admin_brain_overview_v1').length
  const coverageReads = calls.filter(name => name === 'admin_brain_streams_v1').length
  await page.getByRole('button', { name: 'Refresh' }).click()
  await expect.poll(() => calls.filter(name => name === 'admin_brain_overview_v1').length).toBeGreaterThan(overviewReads)
  await expect.poll(() => calls.filter(name => name === 'admin_brain_streams_v1').length).toBeGreaterThan(coverageReads)
})

test('Onboarding keeps workflow, provider and register source counts separate', async ({ page }) => {
  await signIn(page, 6, { ...reads, admin_brain_onboarding_v1: onboarding })
  await page.goto(`${base}/#/onboarding`)
  await expect(page.getByText('University onboarding', { exact: true })).toBeVisible()
  await expect(page.getByText('Finished in 24 hours', { exact: true })).toBeVisible()
  await expect(page.getByText('Find website', { exact: true })).toBeVisible()
  await expect(page.getByText('Australia', { exact: true })).toBeVisible()
  await expect(page.getByText('New Zealand', { exact: true })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Register sources' })).toBeVisible()
})

test('Home and Exceptions fit at phone width @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThanOrEqual(480)
  await signIn(page, 6, { ...reads, admin_brain_streams_v1: streams })
  await page.goto(base)
  await expect(page.getByText('Open exceptions', { exact: true })).toBeVisible()
  await expect(page.getByText('23 missing', { exact: true })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0)
  const exceptions = page.getByRole('link', { name: 'View exceptions' })
  expect((await exceptions.boundingBox()).height).toBeGreaterThanOrEqual(44)
  await exceptions.click()
  await expect(page.getByRole('heading', { name: 'Qualification dispatch blocked' })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0)
})
