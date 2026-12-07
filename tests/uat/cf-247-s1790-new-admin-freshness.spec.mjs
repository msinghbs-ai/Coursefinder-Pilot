// Guards: CF-247 s1790 (Platform Admin 7 Dec 2026 15:26, COORD-20261207-374; plan claude/s1-currency-validator-plan-2026-12-07.md section 3; s121 phone use): the new Admin Maintenance & freshness screen shows, per university, the courses checked, the open currency notes by code, the trend since yesterday and the engine step each note has queued; a count opens the courses behind it with each note and its evidence, the international view first; it is read only, says plainly when its read (C16) is not live yet, and is usable at phone width.
import { expect, test } from '@playwright/test'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'
import { evidenceLinks, selectionFrom, sortUniversities, trend } from '../../admin/src/lib/freshnessView.js'

const root = fileURLToPath(new URL('../../admin/', import.meta.url))
const unsw = '00000000-0000-0000-0000-0000000000b1'
const ecu = '00000000-0000-0000-0000-0000000000b2'
const anu = '00000000-0000-0000-0000-0000000000b3'
const summary = {
  observed_at: '2026-12-07T05:00:00Z', last_run_at: '2026-12-07T04:50:00Z', reporting_year: 2027,
  codes: [{ code: 'LINK_MISSING', label: 'Link missing', step: 'relink' }],
  totals: { courses: 1490, open: 1004, by_code: { LINK_MISSING: 216, LINK_OLD_YEAR: 68, FEE_PREVIOUS_YEAR: 442, INTAKE_MISSING: 278 } },
  universities: [
    { provider_id: anu, name: 'Australian National University', courses: 377, open: {}, open_total: 0, yesterday: { LINK_MISSING: 0 }, queued: {}, engine_not_updating: false },
    { provider_id: ecu, name: 'Edith Cowan University', courses: 172, open: { LINK_MISSING: 17, FEE_PREVIOUS_YEAR: 144, INTAKE_MISSING: 23 }, open_total: 184,
      yesterday: null, queued: { relink: 17, read_fees: 144 }, engine_not_updating: true, last_admission_at: '2026-11-20T00:00:00Z' },
    { provider_id: unsw, name: 'UNSW Sydney', courses: 667, open: { LINK_MISSING: 199, LINK_OLD_YEAR: 68, FEE_PREVIOUS_YEAR: 298, INTAKE_MISSING: 255 }, open_total: 820,
      yesterday: { LINK_MISSING: 230, LINK_OLD_YEAR: 70, FEE_PREVIOUS_YEAR: 298, INTAKE_MISSING: 255 }, queued: { relink: 267, read_fees: 298, read_intakes: 255 }, engine_not_updating: false },
  ],
}
const coursePage = page => ({
  provider: { id: unsw, name: 'UNSW Sydney' }, page, page_size: 1, total: 2,
  courses: [{ course_id: `00000000-0000-0000-0000-00000000c00${page}`, title: page === 1 ? 'Bachelor of Example Studies' : 'Master of Example Studies', code: '012345A',
    notes: [{ code: 'LINK_OLD_YEAR', message: 'The course link opens the 2026 page. Check the 2027 page on the university website.', year: 2026,
      opened_at: '2026-12-07T04:50:00Z', step: 'relink', step_state: 'queued',
      evidence: { url: 'https://example.edu/2026/bes', international_url: 'https://example.edu/2026/bes?student=international',
        page_url: 'https://example.edu/2026/bes', captured_at: '2026-12-01T00:00:00Z', content_hash: 'b'.repeat(64) } }] }],
})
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
    if (name === 'admin_read') return route.fulfill({ json: { authenticated: true, role_rank: rank, role: rank >= 6 ? 'platform_admin' : 'curator' } })
    const body = route.request().postDataJSON()
    calls.push({ name, body })
    if (typeof responses[name] === 'function') return route.fulfill({ json: responses[name](body) })
    if (Object.hasOwn(responses, name)) return route.fulfill({ json: responses[name] })
    return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Could not find the function' } })
  })
  return calls
}

const reader = body => (body?.p_provider ? coursePage(body.p_page ?? 1) : summary)

test('display rules: trend needs an earlier run, the international view is the link offered, the most notes come first', () => {
  expect(trend(820, 853)).toMatchObject({ delta: -33, tone: 'good', text: '33 fewer' })
  expect(trend(5, 2)).toMatchObject({ delta: 3, tone: 'bad' })
  expect(trend(5, null)).toMatchObject({ delta: null, text: 'No earlier run' })
  expect(evidenceLinks({ url: 'https://a.edu/x', international_url: 'https://a.edu/x?intl' }).map(l => l.href)).toEqual(['https://a.edu/x?intl'])
  expect(evidenceLinks({ url: 'https://a.edu/x' })[0].label).toBe('Course page (international view not proven)')
  expect(evidenceLinks({ url: 'javascript:alert(1)' })).toEqual([])
  expect(sortUniversities(summary.universities).map(u => u.name)).toEqual(['UNSW Sydney', 'Edith Cowan University', 'Australian National University'])
  expect(selectionFrom(new URLSearchParams('provider=p&code=NOT_A_CODE&page=-3'))).toEqual({ provider: 'p', code: '', page: 1 })
})

test('a Curator sees open notes by university and code, then the courses behind a count with their evidence', async ({ page }) => {
  const calls = await signIn(page, 3, { admin_currency_summary_v1: reader })
  await page.goto(`${base}/#/freshness`)
  await expect(page.getByRole('heading', { name: 'Maintenance & freshness' })).toBeVisible()
  await expect(page.getByText('Open notes', { exact: true }).first()).toBeVisible()
  const rows = page.locator('tbody tr')
  await expect(rows.first()).toContainText('UNSW Sydney')
  await expect(rows.first()).toContainText('33 fewer')
  await expect(rows.first()).toContainText('Relink the course page 267')
  await expect(rows.nth(1)).toContainText('Engine not updating')
  await expect(rows.nth(1)).toContainText('No earlier run')
  await expect(rows.nth(2)).toContainText('Current')

  await page.getByRole('button', { name: 'Old-year link: 68 at UNSW Sydney' }).click()
  await expect(page).toHaveURL(/#\/freshness\?provider=.*&code=LINK_OLD_YEAR/)
  await expect(page.getByRole('heading', { name: 'UNSW Sydney: Old-year link' })).toBeVisible()
  await expect(page.getByText('The course link opens the 2026 page. Check the 2027 page on the university website.')).toBeVisible()
  const link = page.getByRole('link', { name: 'Course page, international view' })
  await expect(link).toHaveAttribute('href', 'https://example.edu/2026/bes?student=international')
  await expect(link).toHaveAttribute('rel', 'noopener noreferrer')
  await expect(page.getByText('Queued', { exact: true })).toBeVisible()
  expect(calls.filter(c => c.name === 'admin_currency_summary_v1').at(-1).body).toEqual({ p_provider: unsw, p_code: 'LINK_OLD_YEAR', p_page: 1 })

  await page.getByRole('button', { name: 'Next page' }).click()
  await expect(page.getByRole('heading', { name: 'Master of Example Studies · 012345A' })).toBeVisible()
  expect(calls.filter(c => c.name === 'admin_currency_summary_v1').at(-1).body).toEqual({ p_provider: unsw, p_code: 'LINK_OLD_YEAR', p_page: 2 })
  await page.getByRole('button', { name: 'Every code' }).click()
  await expect(page.getByRole('heading', { name: 'UNSW Sydney: all open notes' })).toBeVisible()
  await page.getByRole('button', { name: 'Back to all universities' }).click()
  await expect(page.locator('[data-freshness-courses]')).toHaveCount(0)

  await page.getByLabel('Find a university').fill('edith')
  await expect(rows).toHaveCount(1)
  // read only: the screen calls nothing but its read (admin_prefs_v1 is the shell's personal settings, not this screen)
  expect(new Set(calls.map(c => c.name).filter(n => n !== 'admin_prefs_v1'))).toEqual(new Set(['admin_currency_summary_v1']))
})

test('before the validator read is released, the screen says so and shows no figures', async ({ page }) => {
  await signIn(page, 3, {})
  await page.goto(`${base}/#/freshness`)
  await expect(page.getByText('Not switched on yet.')).toBeVisible()
  await expect(page.getByText('contract C16')).toBeVisible()
  await expect(page.locator('table')).toHaveCount(0)
})

test('@responsive the freshness counts and the course notes work at phone width', async ({ page }) => {
  const width = page.viewportSize()?.width ?? 0
  expect(width).toBeLessThan(500)
  await signIn(page, 3, { admin_currency_summary_v1: reader })
  await page.goto(`${base}/#/freshness`)
  const count = page.getByRole('button', { name: 'Link missing: 199 at UNSW Sydney' })
  await expect(count).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
  await count.click()
  await expect(page.getByRole('link', { name: 'Course page, international view' })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
})
