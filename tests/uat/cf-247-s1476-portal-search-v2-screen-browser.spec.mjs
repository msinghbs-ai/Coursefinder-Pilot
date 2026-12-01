// Guards: CF-247 s1476, s1477, s1479 FB-4A.11 and s1480 Mockup v2 G13 (PC-20261130-WEEKEND-24X7-DELIVERY; S1-Portal-UX-Search design §4.5 and §18.3, D-PUX-5 and D-PUX-6; S1-Portal-Admin-Config §24.7 S6c and §24.8 S7c): in a real browser, with the Portal's own source served locally and every Supabase call answered by synthetic data (mocked browser, no network, no live data), the Courses screen calls portal_course_search_v2 only when the Portal setting says v2, otherwise v1 (rollback); shows the statement, the sort, the spelling correction, the S6c line, and the collapsed, grouped "Not exact matches" with "Does not meet" lines; and fits 1440 px and 412 px with no horizontal overflow. s1477: v2 exact matches are paged by the server (offset) with Show more, and an unclear word is offered as the database's candidate choices that rewrite only that word.
import { test, expect } from '@playwright/test'
import path from 'node:path'
import fs from 'node:fs'

const SUPA = 'https://example.supabase.co'
const ROOT = path.resolve('portal')
let server, base

const card = (id, title, extra = {}) => ({ course_id: id, title, provider_name: 'Example Institute (synthetic)', level: 'Bachelor', city: 'Sydney', state_code: 'NSW',
  duration_value: 3, duration_unit: 'years', fee: { amount: 38500, currency: 'AUD', basis: 'annual', year: 2027, source: 'provider' }, regulator: { code: 'CRICOS', value: '000000A' },
  intakes: [{ label: 'Jul 2027', start_date: '2027-07-05' }], course_url: 'https://example.test/course', ...extra })

const V2 = {
  understood: [
    { key: 'programme', label: 'Bachelor of Nursing', kind: 'constraint', removable: true },
    { key: 'city', label: 'Sydney', from: 'Sydne', corrected: true, kind: 'constraint', removable: true },
    { key: 'budget', label: 'Under A$40,000 a year', kind: 'constraint', removable: true },
    { key: 'topic', label: 'Ranks by: practical', kind: 'ranking', removable: true }],
  unresolved: [],
  exact: [card('e1', 'Bachelor of Nursing', { met: ['programme', 'city', 'budget'] }), card('e2', 'Bachelor of Nursing (Pre-registration)')],
  exact_total: 2,
  alternatives: [
    { course: card('a1', 'Bachelor of Nursing (Graduate Entry)'), unmet: [{ key: 'budget', text: 'A$42,500 a year, over A$40,000' }], group: 'budget' },
    { course: card('a2', 'Bachelor of Nursing', { city: 'Wollongong' }), unmet: [{ key: 'city', text: 'Wollongong, not Sydney' }], group: 'city' }],
  alternatives_total: 2,
  alternative_groups: [{ key: 'budget', label: 'Over budget', count: 1 }, { key: 'city', label: 'Another city', count: 1 }],
  statement: '2 Bachelor of Nursing courses in Sydney under A$40,000 a year.',
  sort: 'best', sorts: ['best', 'level_fee', 'fee_asc', 'fee_desc', 'next_intake'], ranking: 'meaning',
  removed_kinds: ['email', 'phone'],
  near_misses: [], relaxations: [], total: 2,
}
const V1 = { understood: [{ key: 'budget', label: 'Under A$40,000 a year', removable: true }], exact: [card('e1', 'Bachelor of Nursing')], near_misses: [{ course: card('n1', 'Bachelor of Midwifery'), misses: 'budget' }], relaxations: [], total: 1 }

test.beforeAll(async () => {
  fs.mkdirSync('uat-artifacts', { recursive: true })
  process.env.VITE_SUPABASE_URL = SUPA
  process.env.VITE_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_synthetic_test_key'
  const { createServer } = await import('vite')
  server = await createServer({ root: ROOT, configFile: path.join(ROOT, 'vite.config.js'), logLevel: 'error', server: { host: '127.0.0.1', port: 0, strictPort: false } })
  await server.listen()
  const addr = server.httpServer.address()
  base = `http://127.0.0.1:${addr.port}`
})
test.afterAll(async () => { await server?.close() })

async function portal(page, settings, calls, replies = {}) {
  await page.addInitScript(([key]) => {
    const now = Math.floor(Date.now() / 1000)
    localStorage.setItem(key, JSON.stringify({ access_token: 'synthetic', refresh_token: 'synthetic', token_type: 'bearer', expires_in: 3600, expires_at: now + 3600,
      user: { id: '00000000-0000-4000-8000-000000000001', email: 'counsellor@example.test', aud: 'authenticated', role: 'authenticated', user_metadata: { full_name: 'Synthetic Counsellor' } } }))
  }, ['sb-example-auth-token'])
  await page.route(`${SUPA}/**`, async (route) => {
    const url = new URL(route.request().url())
    const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(url.pathname)
    const name = m ? m[1] : url.pathname
    let body = route.request().postData() || ''
    try { body = JSON.parse(body) } catch { /* not JSON */ }
    calls.push({ name, body })
    const reply = {
      admin_read: { authenticated: true, role_rank: 2, role: 'counsellor', email: 'counsellor@example.test' },
      portal_settings_v1: { recent_searches_shown: 5, priority_source_countries: ['IN', 'NP'], ...settings },
      portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }], markets: [{ code: 'IN', name: 'India' }, { code: 'NP', name: 'Nepal' }] },
      portal_context_v1: { display: { timezone: 'Asia/Kathmandu', timezone_source: 'user' }, quick_select: { student_countries: ['NP', 'IN'], pinned_student_countries: ['NP'], max: 8 } },
      portal_saved_list_v1: { items: [], saved_max: 50, compare_max: 4 },
      portal_course_search_v2: typeof replies.v2 === 'function' ? replies.v2(body) : (replies.v2 || V2),
      portal_course_search_v1: V1,
    }[name]
    await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
  })
}

const noOverflow = page => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)

test.describe('mocked browser: Portal search v2 screen (synthetic data)', () => {
  test('setting v2: calls v2 with the sort, shows the statement, correction, S6c line and the collapsed, grouped alternatives', async ({ page }) => {
    const calls = []
    await portal(page, { search_function_version: 'v2' }, calls)
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing Sydne under 40k')}&sort=fee_asc`)
    await expect(page.locator('p.statement')).toHaveText('2 Bachelor of Nursing courses in Sydney under A$40,000 a year.', { timeout: 30_000 })
    const search = calls.filter((c) => c.name.startsWith('portal_course_search'))
    expect(search.map((c) => c.name)).toEqual(['portal_course_search_v2'])
    expect(search[0].body.p_args.sort).toBe('fee_asc')
    await expect(page.getByText('Sydney (you typed Sydne)')).toBeVisible()
    // s1479 (FB-4A.11): an exact card says which filters it meets, in the chips' words; s1480 (Mockup v2 G13): one green line each, in a list named "Matches"
    await expect(page.locator('article.card.course').first().getByRole('list', { name: 'Matches' }).locator('li')).toHaveText(['Bachelor of Nursing', 'Sydney', 'Under A$40,000 a year'])
    // the helper line on the dark search panel is readable (contrast at least 4.5:1 against the panel)
    const ratio = await page.locator('section.hero p.search-help').evaluate((el) => {
      const rgb = (c) => (c.match(/[\d.]+/g) || []).map(Number)
      const lum = ([r, g, b]) => { const f = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4 }; return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b) }
      const fg = rgb(getComputedStyle(el).color); let n = el; let bg = [255, 255, 255, 0]
      while (n && (bg.length > 3 && bg[3] === 0 || bg.length < 3)) { bg = rgb(getComputedStyle(n).backgroundColor); n = n.parentElement }
      const a = fg[3] ?? 1, mix = fg.slice(0, 3).map((v, i) => v * a + bg[i] * (1 - a))
      const [l1, l2] = [lum(mix), lum(bg)].sort((x, y) => y - x)
      return (l1 + 0.05) / (l2 + 0.05)
    })
    expect(ratio, `helper line contrast ${ratio.toFixed(2)}:1`).toBeGreaterThanOrEqual(4.5)
    await expect(page.getByText('We left out something that looked like personal details.')).toBeVisible()
    await expect(page.getByText('email')).toHaveCount(0)  // the kinds are never echoed
    await expect(page.locator('select[aria-label="Sort"]')).toHaveValue('fee_asc')
    const alt = page.locator('details.altbox')
    await expect(alt).toBeVisible()
    await expect(alt).not.toHaveAttribute('open', '')   // D-PUX-6: collapsed
    await expect(alt.locator('summary')).toContainText('Not exact matches: 2 courses miss one of your filters')
    await alt.locator('summary').click()
    await expect(alt.locator('.alt-group > h3')).toHaveText(['Over budget (1)', 'Another city (1)'])
    await expect(alt.getByText('Does not meet: A$42,500 a year, over A$40,000')).toBeVisible()
    await expect(alt.getByText('Misses: A$42,500 a year, over A$40,000')).toHaveCount(0)   // one line per unmet filter, not a pill as well
    await expect(alt.locator('summary .when-open')).toBeVisible()                           // Show becomes Hide when open
    await expect(page.locator('p.count').first()).toContainText('2 courses match every filter, ranked by meaning')
    expect(await noOverflow(page)).toBe(true)
    await page.screenshot({ path: 'uat-artifacts/s1476-desktop-v2.png', fullPage: true })
  })

  test('no setting (rollback): calls v1 without a sort and still keeps near misses apart', async ({ page }) => {
    const calls = []
    await portal(page, {}, calls)
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing under 40k')}&sort=fee_asc`)
    await expect(page.locator('details.altbox summary')).toContainText('Not exact matches: 1 course misses one of your filters', { timeout: 30_000 })
    const search = calls.filter((c) => c.name.startsWith('portal_course_search'))
    expect(search.map((c) => c.name)).toEqual(['portal_course_search_v1'])
    expect(search[0].body.p_args.sort).toBeUndefined()
    await expect(page.locator('p.statement')).toHaveCount(0)
    await expect(page.locator('select[aria-label="Sort"]')).toHaveCount(0)
  })
})

test.describe('mocked browser: Portal search v2 screen at phone width @responsive', () => {
  test('412 px: the v2 results and the opened alternatives fit with no horizontal overflow', async ({ page }) => {
    expect(page.viewportSize().width).toBe(412)
    const calls = []
    await portal(page, { search_function_version: 'v2' }, calls)
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing Sydne under 40k')}`)
    await expect(page.locator('p.statement')).toBeVisible({ timeout: 30_000 })
    await page.locator('details.altbox summary').click()
    await expect(page.locator('.alt-group > h3').first()).toBeVisible()
    expect(await noOverflow(page), 'no horizontal overflow at 412 px').toBe(true)
    await page.screenshot({ path: 'uat-artifacts/s1476-phone-v2.png', fullPage: true })
  })
})

test.describe('mocked browser: s1477 paging and unclear words (synthetic data)', () => {
  test('Show more asks v2 for the next page by offset and appends it', async ({ page }) => {
    const calls = []
    const page1 = { ...V2, exact: [card('e1', 'Bachelor of Nursing'), card('e2', 'Bachelor of Nursing (Pre-registration)')], exact_total: 3, alternatives: [], alternatives_total: 0, alternative_groups: [], removed_kinds: [] }
    const page2 = { ...page1, exact: [card('e3', 'Bachelor of Nursing (Rural)')] }
    await portal(page, { search_function_version: 'v2' }, calls, { v2: (body) => (Number(body?.p_args?.offset) > 0 ? page2 : page1) })
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing Sydney')}`)
    const btn = page.getByRole('button', { name: 'Show more (2 of 3 shown)' })
    await expect(btn).toBeVisible({ timeout: 30_000 })
    await btn.click()
    await expect(page.locator('article.card.course h3', { hasText: 'Bachelor of Nursing (Rural)' })).toBeVisible()
    await expect(page.getByRole('button', { name: /Show more/ })).toHaveCount(0)
    const search = calls.filter((c) => c.name === 'portal_course_search_v2')
    expect(search.map((c) => c.body.p_args.offset)).toEqual([undefined, 2])
  })

  test('an unclear place: the database candidates are offered; choosing one rewrites only that word and searches again', async ({ page }) => {
    const calls = []
    const unclear = { ...V2, understood: [{ key: 'programme', label: 'Bachelor of Nursing', kind: 'constraint', removable: true }], unresolved: [{ word: 'sydnee', candidates: [{ key: 'city', value: 'sydney' }, { key: 'city', value: 'sydenham' }] }],
      exact: [], exact_total: 0, alternatives: [], alternatives_total: 0, alternative_groups: [], removed_kinds: [], statement: 'Choose what you meant by "sydnee" to see exact matches.' }
    await portal(page, { search_function_version: 'v2' }, calls, { v2: (body) => (/sydnee/i.test(body?.p_args?.q || '') ? unclear : V2) })
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing in sydnee')}`)
    await expect(page.getByText('We could not tell what “sydnee” means: did you mean Sydney or Sydenham?')).toBeVisible({ timeout: 30_000 })
    await page.getByRole('button', { name: 'Sydney', exact: true }).click()
    await expect(page.locator('p.statement')).toHaveText('2 Bachelor of Nursing courses in Sydney under A$40,000 a year.')
    const qs = calls.filter((c) => c.name === 'portal_course_search_v2').map((c) => c.body.p_args.q)
    expect(qs).toEqual(['Bachelor of Nursing in sydnee', 'Bachelor of Nursing in Sydney'])
    expect(page.url()).toContain('q=Bachelor+of+Nursing+in+Sydney')
  })
})
