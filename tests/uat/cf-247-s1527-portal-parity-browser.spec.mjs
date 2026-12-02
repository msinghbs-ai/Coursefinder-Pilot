// Guards: CF-247 s1527 (S1 consolidated prompt 2 Dec 2026, Step 1; Platform Admin 05:2x: logos from the logo store with the monogram fallback,
// match % = relevance + student country fit): real provider logos (two-letter tile when none or on error), the round match % pill on cards and
// list rows, the compact sticky search bar with the floating Student Profile, the Shortlisted / Comparison dock, keyboard shortcuts, and the
// proposal sheet frames that repeat the brand bar and footer on every printed page (Templates A and B).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const read = p => fs.readFileSync(p, 'utf8')

test('match %: relevance bands, the country fit nudges it, and it stays between 1 and 99', async () => {
  const { matchPercent, matchTitle } = await import('../../portal/src/lib/match.js')
  expect(matchPercent({}, false)).toBe(90)
  expect(matchPercent({ topic_score: 0.95 }, false)).toBe(97)
  expect(matchPercent({ topic_score: 0.95 }, false, 'minimum_published')).toBe(99)
  expect(matchPercent({ unmet: ['fee'] }, true)).toBe(66)
  expect(matchPercent({ unmet: ['fee'] }, true, 'contact_provider')).toBe(60)
  expect(matchPercent({ unmet: ['a', 'b', 'c', 'd'] }, true)).toBe(40)
  expect(matchTitle(98, 'minimum_published', 'India')).toMatch(/not an eligibility assessment/)
})

test('logos come from the logo store through provider-asset-access, with the initials as the fallback, on every provider tile', () => {
  const logos = read('portal/src/lib/logos.js')
  expect(logos).toContain("supabase.functions.invoke('provider-asset-access', { body: { course_ids, provider_ids } })")
  const tile = read('portal/src/components/ProviderLogo.jsx')
  expect(tile).toContain('onError={() => setFailed(true)}')
  expect(tile).toContain('{initials(name)}')
  for (const f of ['screens/Courses.jsx', 'screens/Saved.jsx', 'screens/Dashboard.jsx', 'screens/Providers.jsx', 'screens/Proposals.jsx', 'screens/ProposalEditor.jsx', 'screens/ProposalSheet.jsx', 'components/DetailDrawer.jsx'])
    expect(read(`portal/src/${f}`), f).toContain('<ProviderLogo ')
  const edge = read('supabase/functions/provider-asset-access/index.ts')
  expect(edge).toContain('svc_provider_asset_access_by_ids_v1')
  const sql = read('supabase/migrations/20261211000000_cf247_s1527_portal_logos_match_signals.sql')
  expect(sql).toContain("revoke all on function public.svc_provider_asset_access_by_ids_v1(uuid[], uuid[]) from public, anon, authenticated;")
  expect(sql).toContain("security.entry_resolve_v1(c.id, v_cc)")
  expect(sql).toContain("('portal', 'match_pill',")
})

const SUPA = 'https://example.supabase.co'
const PNG = 'data:image/svg+xml;utf8,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="80" height="40"><rect width="80" height="40" fill="#0b3d91"/><text x="8" y="26" fill="#fff" font-size="16">UNI</text></svg>')
const card = (id, title, extra = {}) => ({ course_id: id, title, provider_name: 'Example Institute (synthetic)', level: 'Bachelor', city: 'SYDNEY', state_code: 'NSW',
  duration_value: 3, duration_unit: 'years', fee: { amount: 38500, currency: 'AUD', basis: 'annual', year: 2027, source: 'provider' }, regulator: { scheme: 'cricos', label: 'CRICOS', code: '000000A' },
  intakes: [{ label: 'Mar 2027', start_date: '2027-03-01' }], course_url: 'https://example.test/course', ...extra })
const V2 = { understood: [{ key: 'programme', label: 'Bachelor of Nursing', kind: 'constraint', removable: true }], unresolved: [],
  exact: [card('11111111-1111-4111-8111-111111111111', 'Bachelor of Nursing', { topic_score: 0.95 }), card('22222222-2222-4222-8222-222222222222', 'Bachelor of Nursing (Graduate Entry)')], exact_total: 2,
  alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '2 Bachelor of Nursing courses.', sort: 'best', sorts: ['best'], ranking: 'meaning', removed_kinds: [], total: 2 }
const SAVED = { items: [{ course_id: '11111111-1111-4111-8111-111111111111', title: 'Bachelor of Nursing', provider_name: 'Example Institute (synthetic)' }, { course_id: '22222222-2222-4222-8222-222222222222', title: 'Bachelor of Nursing (Graduate Entry)', provider_name: 'Example Institute (synthetic)' }], saved_max: 50, compare_max: 4 }
const DETAIL = { course_id: '11111111-1111-4111-8111-111111111111', title: 'Bachelor of Nursing', provider: { name: 'Example Institute (synthetic)' }, level: { name: 'Bachelor' }, campuses: [], fees: [], intakes: [], entry_requirements: [], english_requirements: [], entry_matrix: [], entry_matrix_total: 0 }
const course = (id, n, closed) => ({ course_id: id, position: n, why: '', snapshot: { title: `Bachelor of Course ${n}`, provider_name: 'Example Institute (synthetic)', fee: { per_year: 30000 + n, currency: 'AUD' }, duration_value: 3, duration_unit: 'years', next_intake: { label: 'Feb 2027', start_date: '2027-02-08', status: closed ? 'closed' : 'open' }, entry: { text: 'Year 12 or equivalent' } } })
const PROPOSAL = tpl => ({ id: '99999999-9999-4999-8999-999999999999', version: 3, status: 'ready', title: 'Study options', pdf_template: tpl, pdf_templates: ['a', 'b'],
  student: { ref: 'SS-000009', given_name: '', family_initial: '' }, courses: Array.from({ length: 9 }, (_, i) => course(`c${i}`, i + 1, i === 0)),
  steps: [{ title: 'Submit applications', owner: 'counsellor', included: true }], documents: ['Passport'], message_to_student: '', internal_note: 'never printed', details_checked_at: '2026-12-01T01:00:00Z' })

let server, base
test.describe('mocked browser: s1527 Portal parity', () => {
  test.beforeAll(async () => {
    test.setTimeout(120_000)
    fs.mkdirSync('uat-artifacts', { recursive: true })
    process.env.VITE_SUPABASE_URL = SUPA
    process.env.VITE_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_synthetic_test_key'
    const { createServer } = await import('vite')
    server = await createServer({ root: path.resolve('portal'), configFile: path.join(path.resolve('portal'), 'vite.config.js'), logLevel: 'error', server: { host: '127.0.0.1', port: 0, strictPort: false } })
    await server.listen()
    base = `http://127.0.0.1:${server.httpServer.address().port}`
  })
  test.afterAll(async () => { await server?.close() })

  async function portal(page, { tpl = 'b', match = true } = {}) {
    await page.addInitScript(([key]) => {
      const now = Math.floor(Date.now() / 1000)
      localStorage.setItem(key, JSON.stringify({ access_token: 'synthetic', refresh_token: 'synthetic', token_type: 'bearer', expires_in: 3600, expires_at: now + 3600,
        user: { id: '00000000-0000-4000-8000-000000000001', email: 'counsellor@example.test', aud: 'authenticated', role: 'authenticated', user_metadata: { full_name: 'Synthetic Counsellor' } } }))
    }, ['sb-example-auth-token'])
    await page.route(`${SUPA}/**`, async (route) => {
      const url = new URL(route.request().url())
      if (url.pathname.endsWith('/functions/v1/provider-asset-access')) {
        const b = JSON.parse(route.request().postData() || '{}')
        const items = (b.course_ids || []).map((id, i) => ({ course_id: id, provider_id: 'p1', url: i % 2 === 0 ? PNG : null }))
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ items, expires_in: 1800 }) })
      }
      const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(url.pathname)
      const reply = {
        admin_read: { authenticated: true, role_rank: 2, role: 'counsellor', email: 'counsellor@example.test' },
        portal_settings_v1: { priority_source_countries: ['IN', 'NP'], search_function_version: 'v2', match_pill: match, match_signals_max: 60, pdf_templates: ['a', 'b'] },
        portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }], markets: [{ code: 'IN', name: 'India' }, { code: 'NP', name: 'Nepal' }] },
        portal_saved_list_v1: SAVED,
        portal_course_search_v2: V2,
        portal_course_detail_v1: DETAIL,
        portal_entry_matrix_v1: { rows: [], country_rows: 0, provider_has_matrix: true },
        portal_match_signals_v1: { country: 'IN', items: [{ course_id: '11111111-1111-4111-8111-111111111111', outcome: 'minimum_published' }] },
        portal_proposal_get_v1: { proposal: PROPOSAL(tpl), limits: {}, counsellor: { name: 'Synthetic Counsellor', email: 'counsellor@example.test', phone: '+61 3 0000 0000', footer_phone: '+61 3 9069 6175', footer_phone_source: 'branch', branch_name: 'Study Square Melbourne' } },
      }[m ? m[1] : '']
      await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
    })
  }
  const noOverflow = page => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)

  test('desktop: logos with the fallback, match pills, sticky bar, floating profile, dock and keys', async ({ page }) => {
    await portal(page)
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing')}`)
    await expect(page.locator('p.statement')).toHaveText('2 Bachelor of Nursing courses.', { timeout: 30_000 })
    const cards = page.locator('article.card.course')
    await expect(cards.first().locator('.logo-tile.has-img img')).toHaveCount(1)          // a logo held
    await expect(cards.nth(1).locator('.logo-tile:not(.has-img)')).toHaveText('EI')         // none held: the initials
    await expect(cards.first().locator('.match-pill')).toHaveText('97%')
    await expect(cards.nth(1).locator('.match-pill')).toHaveText('90%')
    await page.locator('button.sp-chip').click()
    await page.getByRole('dialog', { name: 'Student profile' }).getByRole('button', { name: 'India', exact: true }).click()
    await page.keyboard.press('Escape')
    await expect(page.locator('button.sp-chip')).toHaveText(/Student: India/)
    await expect(cards.first().locator('.match-pill')).toHaveText('97%')                    // s1534: search relevance only
    await expect(cards.first().locator('.match-cap')).toHaveText('Search relevance')
    await expect(cards.first().locator('[data-entry-badge="ok"]')).toHaveText('Entry rule published · India')  // the entry evidence is its own badge
    await expect(page.locator('.filter-sticky')).toHaveCSS('position', 'sticky')
    // the comparison dock from a shortlisted course's Compare tick
    await cards.first().getByLabel('Compare').check()
    const dock = page.getByRole('region', { name: 'Shortlisted and comparison' })
    await expect(dock).toContainText('Shortlisted 2')
    await expect(dock).toContainText('Comparison 1')
    await page.screenshot({ path: 'uat-artifacts/s1527-desktop-courses.png', fullPage: false })
    // keys: / focuses the search, Down moves to the first result, Enter opens details, Esc closes them
    await page.locator('body').click({ position: { x: 5, y: 5 } })
    await page.keyboard.press('/')
    await expect(page.getByLabel('Describe the course you want')).toBeFocused()
    await page.locator('body').click({ position: { x: 5, y: 5 } })
    await page.keyboard.press('ArrowDown')
    await expect(cards.first()).toBeFocused()
    await page.keyboard.press('Enter')
    await expect(page.getByRole('dialog', { name: 'Bachelor of Nursing' })).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(page.getByRole('dialog', { name: 'Bachelor of Nursing' })).toHaveCount(0)
    expect(await noOverflow(page)).toBe(true)
  })

  test('the pill can be switched off by the Portal setting', async ({ page }) => {
    await portal(page, { match: false })
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing')}`)
    await expect(page.locator('p.statement')).toBeVisible({ timeout: 30_000 })
    await expect(page.locator('.match-pill')).toHaveCount(0)
  })

  for (const tpl of ['a', 'b']) {
    test(`sheet, Template ${tpl.toUpperCase()}: frames repeat the brand bar and footer, the closed intake stops Print until acknowledged`, async ({ page }) => {
      await portal(page, { tpl })
      await page.goto(`${base}/#/proposals/99999999-9999-4999-8999-999999999999/sheet`)
      const print = page.getByRole('button', { name: 'Save as PDF / Print' })
      await expect(print).toBeDisabled({ timeout: 30_000 })
      await expect(page.locator('.before-export')).toContainText('Bachelor of Course 1')
      await page.getByLabel('Show it as it is').check()
      await expect(print).toBeEnabled()
      await expect(page.locator('table.sheet-frame')).toHaveCount(2)
      await expect(page.locator('table.sheet-frame tfoot').first()).toContainText('not an assessment of any student')
      await expect(page.locator('table.sheet-frame tfoot').first()).toContainText('+61 3 9069 6175')
      await expect(page.locator('.sheet')).toHaveClass(new RegExp(tpl === 'a' ? 'land' : 'port'))
      await expect(page.locator('.sheet h1').first()).toHaveText('Study options')
      await expect(page.locator('.sheet')).not.toContainText('never printed')
      await page.emulateMedia({ media: 'print' })
      await expect(page.locator('table.sheet-frame > tfoot').first()).toHaveCSS('display', 'table-footer-group')
      await page.screenshot({ path: `uat-artifacts/s1527-sheet-${tpl}-print.png`, fullPage: true })
      const pdf = await page.pdf({ format: 'A4', landscape: tpl === 'a', printBackground: true }).catch(() => null)
      if (pdf) fs.writeFileSync(`uat-artifacts/s1527-sheet-${tpl}.pdf`, pdf)
    })
  }
})

test.describe('mocked browser: s1527 at phone width @responsive', () => {
  test('412 px: the profile opens as a bottom sheet, pills show, nothing overflows', async ({ page }) => {
    expect(page.viewportSize().width).toBe(412)
    test.setTimeout(120_000)
    process.env.VITE_SUPABASE_URL = SUPA
    process.env.VITE_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_synthetic_test_key'
    const { createServer } = await import('vite')
    const srv = await createServer({ root: path.resolve('portal'), configFile: path.join(path.resolve('portal'), 'vite.config.js'), logLevel: 'error', server: { host: '127.0.0.1', port: 0, strictPort: false } })
    await srv.listen()
    try {
      const b = `http://127.0.0.1:${srv.httpServer.address().port}`
      await page.addInitScript(([key]) => {
        const now = Math.floor(Date.now() / 1000)
        localStorage.setItem(key, JSON.stringify({ access_token: 'synthetic', refresh_token: 'synthetic', token_type: 'bearer', expires_in: 3600, expires_at: now + 3600,
          user: { id: '00000000-0000-4000-8000-000000000001', email: 'counsellor@example.test', aud: 'authenticated', role: 'authenticated', user_metadata: { full_name: 'Synthetic Counsellor' } } }))
      }, ['sb-example-auth-token'])
      await page.route(`${SUPA}/**`, async (route) => {
        const url = new URL(route.request().url())
        if (url.pathname.endsWith('/functions/v1/provider-asset-access')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ items: [] }) })
        const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(url.pathname)
        const reply = { admin_read: { authenticated: true, role_rank: 2, role: 'counsellor' }, portal_settings_v1: { priority_source_countries: ['IN', 'NP'], search_function_version: 'v2' },
          portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }], markets: [{ code: 'IN', name: 'India' }, { code: 'NP', name: 'Nepal' }] },
          portal_saved_list_v1: SAVED, portal_course_search_v2: V2 }[m ? m[1] : '']
        await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
      })
      await page.goto(`${b}/#/courses?q=${encodeURIComponent('Bachelor of Nursing')}`)
      await expect(page.locator('p.statement')).toBeVisible({ timeout: 30_000 })
      await expect(page.locator('article.card.course .match-pill').first()).toBeVisible()
      // s1534: at 412 px the pill and its "Search relevance" label never overlap the course title
      const overlap = await page.evaluate(() => [...document.querySelectorAll('article.card.course')].some(card => {
        const p = card.querySelector('.match-wrap')?.getBoundingClientRect(), t = card.querySelector('.course-title')?.getBoundingClientRect()
        return p && t && p.left < t.right && t.left < p.right && p.top < t.bottom && t.top < p.bottom
      }))
      expect(overlap).toBe(false)
      await page.locator('button.sp-chip').click()
      const panel = page.getByRole('dialog', { name: 'Student profile' })
      const box = await panel.boundingBox()
      expect(Math.round(box.y + box.height)).toBeGreaterThanOrEqual(page.viewportSize().height - 2)
      await expect(panel.locator('.qc-chip').first()).toHaveText('India')
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
      await page.screenshot({ path: 'uat-artifacts/s1527-phone.png', fullPage: false })
    } finally { await srv.close() }
  })
})
