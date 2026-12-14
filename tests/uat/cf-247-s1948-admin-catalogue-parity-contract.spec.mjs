// Guards: UI-AdminCatalogueOperationsParity (Platform Admin approval by name, 14 Dec 2026, PC-V73-20261214-03): every destination of the new Admin with no screen of its own gives role-checked interim access to its exact matching screen of the current Admin (or says plainly that none exists), never a placeholder, never a privileged control; the current Admin is untouched.
// CF-247 s1948. admin/src/lib/pilotAdmin.js, admin/src/screens/InterimAccess.jsx, admin/src/screens/Shell.jsx
import { expect, test } from '@playwright/test'
import fs from 'node:fs'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'

const read = (p) => fs.readFileSync(p, 'utf8')
const root = fileURLToPath(new URL('../../admin/', import.meta.url))
// s1948 step 2: Courses, Providers and Scholarships are native on C6; the other 16 keep interim access
const UNBUILT = ['contacts', 'entry', 'rankings', 'destination', 'reference',
  'sources', 'routes', 'countries', 'evidence', 'human-edits', 'consumers', 'ai', 'owners', 'settings', 'go-live', 'guides']
const NO_MATCH = ['routes', 'countries', 'owners']

test('the register: 16 destinations without a screen, each mapped to an exact current-Admin route or plainly to none; never a lower role than there', async () => {
  const { SCREENS } = await import('../../admin/src/lib/screens.js')
  const { PILOT_ROUTES, pilotHref, pilotAdminBase } = await import('../../admin/src/lib/pilotAdmin.js')
  const shell = read('admin/src/screens/Shell.jsx')
  const block = shell.slice(shell.indexOf('const BUILT = {'), shell.indexOf('}', shell.indexOf('const BUILT = {')))
  const built = new Set([...block.matchAll(/'?([a-z0-9-]+)'?:\s*[A-Z]\w*/g)].map((m) => m[1]))
  const unbuilt = SCREENS.filter((s) => !built.has(s.id)).map((s) => s.id)
  expect(unbuilt).toEqual(UNBUILT)
  expect(SCREENS.length - unbuilt.length).toBe(23)
  expect(pilotAdminBase).toBe('https://coursefinder-pilot.techm.workers.dev')
  // the routes are the current Admin's own (its generated UI map), checked here against that map
  const map = read('docs/UI-MAP.md')
  for (const id of UNBUILT) {
    const p = PILOT_ROUTES[id]
    if (NO_MATCH.includes(id)) { expect(p, id).toBeNull(); expect(pilotHref(id), id).toBeNull(); continue }
    expect(map, `${id}: #${p.route} is a route of the current Admin`).toContain('`#' + p.route + '`')
    expect(pilotHref(id)).toBe(`${pilotAdminBase}/#${p.route}`)
    const s = SCREENS.find((x) => x.id === id)
    expect(s.minRank, `${id}: never opens to a lower role than the current Admin`).toBeGreaterThanOrEqual(p.minRank)
  }
  expect(pilotHref('nope')).toBeNull()
  // the counterparts recorded for native screens (the parity matrix) are real routes of the current Admin too
  for (const [id, p] of Object.entries(PILOT_ROUTES)) if (p) expect(map, `${id}: #${p.route}`).toContain('`#' + p.route + '`')
  for (const id of Object.keys(PILOT_ROUTES)) expect(SCREENS.map((s) => s.id), id).toContain(id)
})

test('the interim view reads nothing and holds no control but one link; the placeholder is gone; the current Admin is untouched', () => {
  const view = read('admin/src/screens/InterimAccess.jsx')
  expect(view).not.toMatch(/supabase|rpc\(|fetch\(|onClick|<button|<form|<input/)
  expect(view).toContain('target="_blank" rel="noopener noreferrer"')
  expect(view).toContain('Interim access')
  expect(fs.existsSync('admin/src/screens/Placeholder.jsx')).toBe(false)
  expect(read('admin/src/screens/Shell.jsx')).toContain(': <InterimAccess screen={screen} />}')
  expect(read('admin/src/lib/pilotAdmin.js')).toMatch(/fixed: the current Admin's public address/)
})

let server
let base
test.describe('browser', () => {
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

  async function signIn(page, rank) {
    const user = { id: '00000000-0000-0000-0000-000000000010', email: 'admin@example.test', aud: 'authenticated', role: 'authenticated', app_metadata: {}, user_metadata: {} }
    const session = { user, access_token: 'mock-token', refresh_token: 'mock-refresh', token_type: 'bearer', expires_in: 360000, expires_at: Math.floor(Date.now() / 1000) + 360000 }
    const calls = []
    await page.addInitScript((value) => localStorage.setItem('studysearch-admin-auth', JSON.stringify(value)), session)
    await page.route('https://example.supabase.co/**', (route) => {
      const path = new URL(route.request().url()).pathname
      if (path.startsWith('/auth/v1/')) return route.fulfill({ json: user })
      const name = path.split('/').at(-1)
      if (name === 'admin_read') return route.fulfill({ json: { authenticated: true, role_rank: rank, role: { 6: 'platform_admin', 4: 'pipeline_operator', 2: 'counsellor' }[rank] } })
      calls.push(name)
      return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Could not find the function' } })
    })
    return calls
  }

  test('Platform Admin at 1440 px: every destination without a screen opens its exact current-Admin screen in a new tab, or says none exists; nothing is read', async ({ page }) => {
    const { SCREENS } = await import('../../admin/src/lib/screens.js')
    const { PILOT_ROUTES } = await import('../../admin/src/lib/pilotAdmin.js')
    await page.setViewportSize({ width: 1440, height: 900 })
    const calls = await signIn(page, 6)
    for (const id of UNBUILT) {
      const s = SCREENS.find((x) => x.id === id)
      await page.goto(`${base}/#${s.path}`)
      const body = page.locator(`[data-interim-access="${id}"]`)
      await expect(body).toBeVisible()
      await expect(body.getByText('Interim access')).toBeVisible()
      if (NO_MATCH.includes(id)) {
        await expect(page.locator(`[data-interim-unavailable="${id}"]`)).toContainText('not available yet in either Admin')
        await expect(body.locator('a')).toHaveCount(0)
      } else {
        const link = page.locator(`[data-interim-link="${id}"]`)
        await expect(link).toHaveAttribute('href', `https://coursefinder-pilot.techm.workers.dev/#${PILOT_ROUTES[id].route}`)
        await expect(link).toHaveAttribute('target', '_blank')
        await expect(link).toHaveAttribute('rel', 'noopener noreferrer')
        await expect(body.locator('button, input, select, textarea')).toHaveCount(0)
      }
    }
    expect(calls.filter((name) => name !== 'admin_prefs_v1'), 'the interim view reads nothing; only the Shell loads the person\'s menu and theme').toEqual([])
  })

  test('Platform Admin at 412 px: the menu opens, an interim screen fits the width with no sideways scroll', async ({ page }) => {
    await page.setViewportSize({ width: 412, height: 839 })
    await signIn(page, 6)
    await page.goto(`${base}/#/provider-contacts`)
    await expect(page.locator('[data-interim-link="contacts"]')).toBeVisible()
    const box = await page.locator('[data-interim-link="contacts"]').boundingBox()
    expect(box.x + box.width).toBeLessThanOrEqual(412)
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(412)
    await page.getByRole('button', { name: 'Menu' }).click()
    await expect(page.locator('a[data-screen="contacts"]')).toBeVisible()
  })

  test('Pipeline Operator: a destination above the role shows the role notice and no link; one within the role shows its link; a Counsellor has no access', async ({ page, browser }) => {
    await page.setViewportSize({ width: 1440, height: 900 })
    await signIn(page, 4)
    await page.goto(`${base}/#/settings`)
    await expect(page.getByRole('alert')).toContainText('This screen needs a higher role than yours.')
    await expect(page.locator('[data-interim-link]')).toHaveCount(0)
    await page.goto(`${base}/#/consumers`)
    await expect(page.locator('[data-interim-link="consumers"]')).toHaveAttribute('href', 'https://coursefinder-pilot.techm.workers.dev/#environment?tab=api')
    await expect(page.locator('a[data-screen="settings"]')).toHaveCount(0)
    const other = await browser.newPage()
    await signIn(other, 2)
    await other.goto(`${base}/#/provider-contacts`)
    await expect(other.locator('[data-no-access]')).toBeVisible()
    await expect(other.locator('[data-interim-link]')).toHaveCount(0)
    await other.close()
  })

  test('browser: native Courses lists through C6, opens a read-only detail, pages, and links to the current Admin for what is not built', async ({ page }) => {
    await page.setViewportSize({ width: 1440, height: 900 })
    const asked = []
    await signIn(page, 6)
    await page.route('https://example.supabase.co/rest/v1/rpc/admin_catalogue_v1', (route) => {
      const b = JSON.parse(route.request().postData() || '{}'); asked.push(b)
      if (b.p_kind === 'courses_page') return route.fulfill({ json: { total: 30, items: Array.from({ length: 25 }, (_, i) => ({ id: `c${i + 1 + (b.p_args.offset || 0)}`, canonical_title: `Course ${i + 1 + (b.p_args.offset || 0)}`, course_code: '000000A', provider_name: 'Example University' })) } })
      if (b.p_kind === 'course_detail') return route.fulfill({ json: { id: b.p_args.id, canonical_title: 'Course 1', duration_weeks: 52 } })
      return route.fulfill({ status: 400, json: { code: '22023', message: 'INVALID_INPUT: unknown catalogue kind' } })
    })
    await page.goto(`${base}/#/courses`)
    await expect(page.locator('[data-catalogue="courses"] [data-catalogue-list] tr[data-row="c1"]')).toContainText('Course 1')
    await expect(page.locator('[data-interim-link="courses"]')).toHaveAttribute('href', 'https://coursefinder-pilot.techm.workers.dev/#courses')
    await page.locator('tr[data-row="c1"] button').click()
    await expect(page.locator('[data-catalogue-detail="c1"]')).toContainText('duration weeks')
    await page.getByRole('button', { name: 'Next' }).click()
    await expect(page.locator('tr[data-row="c26"]')).toBeVisible()
    expect(asked.filter((a) => a.p_kind === 'courses_page').map((a) => a.p_args.offset)).toEqual([0, 25])
    expect(asked.every((a) => ['courses_page', 'course_detail'].includes(a.p_kind))).toBe(true)
  })

})


test('C6: one read-only RPC that calls the current Admin\'s own page functions and admin_read details; rank 3 on the server; the browser never sends admin_read', () => {
  const m = read('supabase/migrations/20261217120000_cf247_s1948_c6_admin_catalogue_read.sql')
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing\./m)
  expect(m).toContain("when 'courses_page' then return security.admin_course_page_fast(v_args);")
  expect(m).toContain("when 'providers_page', 'scholarships_page' then return security.admin_catalogue_page(p_kind, v_args);")
  expect(m).toContain("return public.admin_read(p_kind, jsonb_build_object('id', v_args->>'id'));")
  expect(m).toContain("coalesce(security.current_role_rank(), 0) < 3")
  expect(m).toContain("'INVALID_INPUT: unknown catalogue kind'")
  expect(m).not.toMatch(/\b(insert into|update|delete from)\s+(catalogue|pipeline\.(?!component_register))/i)
  const ui = read('admin/src/screens/Catalogue.jsx')
  expect(ui).toContain("useRpc('admin_catalogue_v1'")
  expect(ui).not.toMatch(/admin_read/)
  expect(ui).not.toMatch(/onClick=\{[^}]*rpc\(/)  // no write call from the screen
  expect(ui).toContain('data-parity="partial"')
})

