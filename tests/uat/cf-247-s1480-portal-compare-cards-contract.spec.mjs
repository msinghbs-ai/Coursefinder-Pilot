// Guards: CF-247 s1480 (S2-Portal-UI, Platform Admin Portal UI separation 1 Dec 2026, PC-20261201-NO-CI-CHURN; FB-3.3-01 "compare selections not kept"; FB-3.5-01 residual): the saved courses ticked for comparison are kept in the browser tab across screens and reloads (never sent to the server), trimmed only once the saved list has loaded, and capped by the database's compare_courses_max (G2); the comparison is reachable from the shortlist, each course can be taken out of it, and it shows the national course code; the Course details campus list shows a city stored in capitals in title case, like the cards; the card buttons sit along the bottom of each card. Mockup v2 alignment (Platform Admin via Gemini Coordination 1 Dec 2026 21:20, MOCKUP v2 GAP AUDIT & PROFILE STRIP APPROVAL; admin docs/platform/portal-ux-search/2026-12-01-mockup-v2-gap-audit.md): G1 the approved student-country strip on Courses (general-search line or the active country; a drawer on a desktop and a bottom sheet on a phone; quick-select chips in the database order, then every country A to Z; country only, never a name or result), G4 one result band, G7/G16 initials tiles, G9 the international-availability tag, G10 city first, G11 every intake in date order, G13 one green line per met filter, G15 compact card actions, G17 quick-select chips in Course details, G21 published academic entry and English rows in the comparison from the existing detail read; and the Mockup v2 app shell (user, 1 Dec 2026 21:31: Mockup v2 "is what needs to be achieved and implemented as UI"): the Study Square logo in the menu and phone header, the colour themes offered by the portal setting "themes" (s1210; the first is the default, so Study Square once the setting lists "studysquare" first) behind one Theme control, the choice saved on the server through portal_prefs_save_v1 and no theme list written into the Portal, the v2 menu order with Course Comparison and its count, and the Dashboard task cards. Portal code only: no migration, RPC or setting changes.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const read = p => fs.readFileSync(p, 'utf8')
const memory = () => { const m = new Map(); return { getItem: k => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), m } }

test('compare store: reads what it wrote, survives a blocked or corrupt store, keeps only saved courses, never passes the limit', async () => {
  const { makeCompare } = await import('../../portal/src/lib/compare.js')
  const s = memory(), c = makeCompare(s)
  expect(c.read()).toEqual([])
  c.write(['a', 'b'])
  expect(makeCompare(s).read()).toEqual(['a', 'b'])                 // a new screen in the same tab sees the same ticks
  s.m.set('studysearch-portal-compare', '{not json')
  expect(c.read()).toEqual([])
  s.m.set('studysearch-portal-compare', JSON.stringify(['a', 7, '', null, 'b']))
  expect(c.read()).toEqual(['a', 'b'])
  const blocked = makeCompare({ getItem: () => { throw new Error('blocked') }, setItem: () => { throw new Error('blocked') } })
  expect(blocked.read()).toEqual([])
  expect(() => blocked.write(['a'])).not.toThrow()
  expect(c.keep(['a', 'gone', 'b', 'c'], new Set(['a', 'b', 'c']), 2)).toEqual(['a', 'b'])
  expect(c.keep(['a', 'b'], new Set(['a', 'b']), 0)).toEqual(['a', 'b'])   // limit not loaded yet: nothing trimmed for it
  expect(c.flip(['a'], 'b', 2)).toEqual(['a', 'b'])
  expect(c.flip(['a', 'b'], 'c', 2)).toEqual(['a', 'b'])              // at the limit, a new tick is refused
  expect(c.flip(['a', 'b'], 'a', 2)).toEqual(['b'])
})

test('Saved courses: ticks start from the tab store, are trimmed only after the list loads, and are written back', () => {
  const src = read('portal/src/screens/Saved.jsx')
  expect(src).toMatch(/useState\(\(\) => compareStore\.read\(\)\)/)
  expect(src).toMatch(/if \(!saved\.loading && !saved\.error\) setPicked\(p => compareStore\.keep\(p, saved\.ids, max\)\)/)
  expect(src).toMatch(/useEffect\(\(\) => \{ compareStore\.write\(picked\) \}, \[picked\]\)/)
  expect(src).toMatch(/const flip = id => setPicked\(p => compareStore\.flip\(p, id, max\)\)/)
  expect(src).toMatch(/const max = saved\.compareMax/)                // still the database limit (s1147)
  expect(read('portal/src/lib/compare.js')).not.toMatch(/rpc\(|supabase/)   // never sent to the server
})

test('Saved courses: the compare bar, See the comparison, Take out, Clear ticks and the course code row', () => {
  const src = read('portal/src/screens/Saved.jsx')
  expect(src).toMatch(/className="notice compare-bar" role="status"/)
  expect(src).toMatch(/See the comparison/)
  expect(src).toMatch(/Clear ticks/)
  expect(src).toMatch(/id="compare-table" tabIndex=\{-1\}/)
  expect(src).toMatch(/aria-label=\{`Take \$\{c\.title\} out of the comparison`\}/)
  expect(src).toMatch(/\['Course code', c => <strong>\{c\.regulator\?\.code \? `\$\{c\.regulator\.label\} \$\{c\.regulator\.code\}` : \(c\.course_code \|\| NOT_RECORDED\)\}<\/strong>\]/)
  expect(src).not.toMatch(/in the next release/)                       // no promise of future work on the screen
  // the hash router owns location.hash, so the jump is a scroll, never an in-page anchor link
  expect(src).not.toMatch(/href="#compare-table"/)
})

test('Course details: campus cities go through cityText; card buttons pinned to the card bottom; sticky comparison labels', () => {
  expect(read('portal/src/components/CourseDetails.jsx')).toMatch(/\[cityText\(k\.city\), stateShort\(k\.state_code\)\]/)
  const css = read('portal/src/styles.css')
  expect(css).toMatch(/\.card-grid > \.card\.course \{ display:flex; flex-direction:column; gap:\.8rem \} \.card-grid > \.card\.course > \.actions:last-child \{ margin-top:auto \}/)
  expect(css).toMatch(/\.compare tbody th, \.compare thead th\.corner \{ position:sticky; left:0/)
})

// s1527 (S1 consolidated prompt Step 1.2) replaced the strip and its drawer with the collapsible floating Student Profile; the G1 rules hold.
test('Mockup v2 G1: the student profile reads the shared student country, opens with the quick-select chips and the A to Z list, and keeps no personal details', () => {
  const src = read('portal/src/components/StudentStrip.jsx')
  expect(src).toMatch(/const \{ market, setMarket, markets, priority \} = usePortal\(\)/)
  expect(src).toMatch(/role="dialog" aria-modal="false" aria-labelledby="sp-title"/)
  expect(src).toMatch(/<QuickCountries markets=\{markets\} priority=\{priority\} value=\{market\} onPick=\{setMarket\}/)
  expect(src).toMatch(/<MarketOptions markets=\{markets\} priority=\{priority\} \/>/)
  expect(src).toMatch(/General search: published requirements only, no individual assessment\./)
  expect(src).not.toMatch(/<input|rpc\(|localStorage|sessionStorage/)          // country only: no name, qualification or result field, nothing stored here
  expect(read('portal/src/screens/Courses.jsx')).toMatch(/<div className="fs-right"><StudentProfileChip \/>/)
  const ui = read('portal/src/components/ui.jsx')
  expect(ui).toMatch(/export function QuickCountries\(\{ markets, priority, value, onPick/)
  expect(ui).toMatch(/const \{ pinned \} = orderMarkets\(markets, priority\)/)       // the database order (s1471), nothing written in
  expect(read('portal/src/components/CourseDetails.jsx')).toMatch(/<QuickCountries markets=\{markets\} priority=\{priority\} value=\{market\} onPick=\{setMarket\}/)
  const drawer = read('portal/src/components/DetailDrawer.jsx')
  expect(drawer).toMatch(/export function useDialog\(openKey, onClose, box, closer\)/)
  expect(drawer).toMatch(/useDialog\(course\?\.course_id, onClose, box, closer\)/)
})

test('Mockup v2 G4, G7, G9, G10, G11, G13, G16, G21: the result band, the card and the comparison rows', () => {
  const src = read('portal/src/screens/Courses.jsx')
  expect(src).toMatch(/<div className="statement-row result-band">/)
  expect(src).not.toMatch(/className="count-row"/)                                   // one band, not a second count line
  expect(src).toMatch(/\{\(exact\.length > 0 \|\| near\.length > 0\) && <ViewToggle value=\{view\} onChange=\{setView\} \/>\}/)
  expect(src).toMatch(/<ProviderLogo courseId=\{c\.course_id\} name=\{c\.provider_name\} size="sm" \/>/)   // s1527: the real logo, initials as the fallback
  expect(src).toMatch(/cardPlace: placeText\(c, ', ', true\)/)
  expect(src).toMatch(/const shown = orderIntakes\(intakes\)/)
  expect(src).toMatch(/\{f\.intakeCount > 1 \? 'Intakes' : 'Intake'\}: \{f\.intakeLine\}/)
  expect(src).toMatch(/<ul className="meets" aria-label="Matches">/)
  expect(src).not.toMatch(/<div className="badges">/)                                  // the availability note sits in the tag row
  expect(read('portal/src/components/DetailDrawer.jsx')).toMatch(/className="drawer-title"><ProviderLogo courseId=\{course\.course_id\}/)
  const saved = read('portal/src/screens/Saved.jsx')
  expect(saved).toMatch(/const detailOf = useCourseDetails\(chosen\.map\(c => c\.course_id\)\)/)
  expect(saved).toMatch(/'English \(published\)', c => fromDetail\(c, englishCell\)/)
  expect(saved).toMatch(/Academic entry \(published/)
  expect(read('portal/src/lib/courseDetail.js')).toMatch(/rpc\('portal_course_detail_v1', \{ p_course_id: id \}\)/)   // the existing read, no new one
})

// Mocked browser: the Portal's own source, served by vite, with every Supabase call answered by synthetic data (as s1476).
const SUPA = 'https://example.supabase.co'
let server, base
const card = (id, title, extra = {}) => ({ course_id: id, title, provider_name: 'Example Institute (synthetic)', level: 'Bachelor', city: 'SYDNEY', state_code: 'NSW',
  duration_value: 3, duration_unit: 'years', fee: { amount: 38500, currency: 'AUD', basis: 'annual', year: 2027, source: 'provider' }, regulator: { scheme: 'cricos', label: 'CRICOS', code: '000000A' },
  intakes: [{ label: 'Nov 2027', start_date: '2027-11-01' }, { label: 'Mar 2027', start_date: '2027-03-01' }, { label: 'Jul 2027', start_date: '2027-07-05' }], course_url: 'https://example.test/course', ...extra })
const V2 = { understood: [{ key: 'programme', label: 'Bachelor of Nursing', kind: 'constraint', removable: true }, { key: 'city', label: 'Sydney', kind: 'constraint', removable: true }],
  unresolved: [], exact: [card('a', 'Bachelor of Nursing', { met: ['programme', 'city'] }), card('b', 'Bachelor of Nursing (Graduate Entry)')], exact_total: 2,
  alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '2 Bachelor of Nursing courses in Sydney.', sort: 'best', sorts: ['best', 'fee_asc'], ranking: 'meaning', removed_kinds: [], total: 2 }
const DETAIL = { course_id: 'a', title: 'Bachelor of Nursing', provider: { name: 'Example Institute (synthetic)' }, level: { name: 'Bachelor' }, duration_value: 3, duration_unit: 'years',
  regulator: { scheme: 'cricos', label: 'CRICOS', code: '000000A' }, campuses: [], fees: [], intakes: [], entry_requirements: [], english_requirements: [], entry_matrix: [], entry_matrix_total: 0 }

test.describe('mocked browser: s1480 student-country strip', () => {
  test.beforeAll(async () => {
    test.setTimeout(120_000)   // the dev server start counts here
    fs.mkdirSync('uat-artifacts', { recursive: true })
    process.env.VITE_SUPABASE_URL = SUPA
    process.env.VITE_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_synthetic_test_key'
    const { createServer } = await import('vite')
    server = await createServer({ root: path.resolve('portal'), configFile: path.join(path.resolve('portal'), 'vite.config.js'), logLevel: 'error', server: { host: '127.0.0.1', port: 0, strictPort: false } })
    await server.listen()
    base = `http://127.0.0.1:${server.httpServer.address().port}`
  })
  test.afterAll(async () => { await server?.close() })

  async function portal(page) {
    await page.addInitScript(([key]) => {
      const now = Math.floor(Date.now() / 1000)
      localStorage.setItem(key, JSON.stringify({ access_token: 'synthetic', refresh_token: 'synthetic', token_type: 'bearer', expires_in: 3600, expires_at: now + 3600,
        user: { id: '00000000-0000-4000-8000-000000000001', email: 'counsellor@example.test', aud: 'authenticated', role: 'authenticated', user_metadata: { full_name: 'Synthetic Counsellor' } } }))
    }, ['sb-example-auth-token'])
    await page.route(`${SUPA}/**`, async (route) => {
      const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(new URL(route.request().url()).pathname)
      let body = {}; try { body = JSON.parse(route.request().postData() || '{}') } catch { /* not JSON */ }
      if (m && m[1] === 'portal_prefs_save_v1') prefsCalls.push(body.p_args || {})
      const reply = {
        portal_prefs_save_v1: { theme: body.p_args?.theme || 'studysquare', themes: ['studysquare', 'indigo', 'ocean', 'forest', 'plum', 'graphite'] },
        admin_read: { authenticated: true, role_rank: 2, role: 'counsellor', email: 'counsellor@example.test' },
        portal_settings_v1: { recent_searches_shown: 5, priority_source_countries: ['IN', 'NP'], search_function_version: 'v2' },
        portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }], markets: [{ code: 'IN', name: 'India' }, { code: 'NR', name: 'Nauru' }, { code: 'NP', name: 'Nepal' }, { code: 'NL', name: 'Netherlands' }] },
        portal_context_v1: { display: { timezone: 'Asia/Kathmandu', timezone_source: 'user' }, quick_select: { student_countries: ['NP', 'IN'], pinned_student_countries: [], max: 8 } },
        portal_saved_list_v1: { items: [], saved_max: 50, compare_max: 4 },
        portal_course_search_v2: V2,
        portal_course_detail_v1: DETAIL,
        portal_entry_matrix_v1: { rows: [], country_rows: 0, provider_has_matrix: true },
      }[m ? m[1] : '']
      await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
    })
  }
  const noOverflow = page => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)
  const prefsCalls = []

  test('desktop: the theme is the setting\'s first (Study Square) and a change is saved on the server', async ({ page }) => {
    await portal(page)
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing Sydney')}`)
    await expect(page.locator('p.statement')).toBeVisible({ timeout: 30_000 })
    await expect(page.locator('div.shell')).toHaveAttribute('data-theme', 'studysquare')
    await expect(page.locator('select[aria-label="Colour theme"] option')).toHaveText(['Study Square (logo colours)', 'Indigo', 'Ocean and coral', 'Forest and amber', 'Plum and rose', 'Graphite and blue'])
    await expect(page.locator('img[alt="Study Square, International Education Advisors"]')).toBeVisible()
    await page.locator('select[aria-label="Colour theme"]').selectOption('indigo')
    await expect(page.locator('div.shell')).toHaveAttribute('data-theme', 'indigo')
    expect(prefsCalls.some(a => a.theme === 'indigo')).toBe(true)
    expect(prefsCalls.some(a => Object.keys(a).length === 0)).toBe(true)                 // the read-back call carries nothing
  })

  test('desktop: general line, the floating profile with Nepal and India first, the chosen country on the chip and in Course details, Remove', async ({ page }) => {
    await portal(page)
    await page.goto(`${base}/#/courses?q=${encodeURIComponent('Bachelor of Nursing Sydney')}`)
    await expect(page.locator('p.statement')).toHaveText('2 Bachelor of Nursing courses in Sydney.', { timeout: 30_000 })
    const chip = page.locator('button.sp-chip')
    await expect(chip).toHaveText(/Student profile/)
    const first = page.locator('article.card.course').first()
    await expect(first.locator('.tags')).toContainText('Sydney, NSW')
    await expect(first.locator('.tags')).toContainText('Intakes: Mar 2027 · Jul 2027 · Nov 2027')
    await expect(first.getByRole('list', { name: 'Matches' }).locator('li')).toHaveText(['Bachelor of Nursing', 'Sydney'])
    await chip.click()
    const panel = page.getByRole('dialog', { name: 'Student profile' })
    await expect(panel).toContainText('General search: published requirements only, no individual assessment.')
    await expect(panel.locator('.qc-chip')).toHaveText(['Nepal', 'India'])          // portal_context_v1 order
    await expect(panel.locator('input')).toHaveCount(0)                            // no name or result field
    await panel.getByRole('button', { name: 'India', exact: true }).click()
    await expect(panel.getByRole('button', { name: 'India', exact: true })).toHaveAttribute('aria-pressed', 'true')
    await page.keyboard.press('Escape')
    await expect(panel).toHaveCount(0)
    await expect(chip).toHaveText(/Student: India/)
    await expect(page.locator('p.statement')).toHaveText('2 Bachelor of Nursing courses in Sydney.')   // the results stay
    await page.getByRole('button', { name: 'Course details' }).first().click()
    const drawer = page.getByRole('dialog', { name: 'Bachelor of Nursing' })
    await expect(drawer.getByRole('button', { name: 'India', exact: true })).toHaveAttribute('aria-pressed', 'true', { timeout: 15_000 })
    await drawer.getByRole('button', { name: 'Nepal', exact: true }).click()
    await page.keyboard.press('Escape')
    await expect(chip).toHaveText(/Student: Nepal/)
    await chip.click()
    await page.getByRole('dialog', { name: 'Student profile' }).getByRole('button', { name: 'Remove profile' }).click()
    await expect(chip).toHaveText(/Student profile/)
    await expect(page.locator('article.card.course')).toHaveCount(2)
    expect(await noOverflow(page)).toBe(true)
    await page.screenshot({ path: 'uat-artifacts/s1480-desktop-strip.png', fullPage: true })
  })
})

test.describe('mocked browser: s1480 student-country strip at phone width @responsive', () => {
  test('412 px: the panel opens as a bottom sheet and nothing overflows', async ({ page }) => {
    expect(page.viewportSize().width).toBe(412)
    test.setTimeout(120_000)   // this test starts its own dev server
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
        const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(new URL(route.request().url()).pathname)
        const reply = { admin_read: { authenticated: true, role_rank: 2, role: 'counsellor' }, portal_settings_v1: { priority_source_countries: ['IN', 'NP'], search_function_version: 'v2' },
          portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }], markets: [{ code: 'IN', name: 'India' }, { code: 'NP', name: 'Nepal' }] },
          portal_saved_list_v1: { items: [], saved_max: 50, compare_max: 4 }, portal_course_search_v2: V2 }[m ? m[1] : '']
        await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
      })
      await page.goto(`${b}/#/courses?q=${encodeURIComponent('Bachelor of Nursing Sydney')}`)
      await expect(page.locator('p.statement')).toBeVisible({ timeout: 30_000 })
      await page.locator('button.sp-chip').click()
      const panel = page.getByRole('dialog', { name: 'Student profile' })
      await expect(panel.locator('.qc-chip')).toHaveText(['India', 'Nepal'])      // no context read: the priority setting's order
      const box = await panel.boundingBox()
      expect(Math.round(box.y + box.height)).toBeGreaterThanOrEqual(page.viewportSize().height - 2)   // anchored to the bottom
      expect(Math.round(box.width)).toBe(412)
      await panel.getByRole('button', { name: 'Nepal', exact: true }).click()
      await panel.getByRole('button', { name: 'Use Nepal' }).click()
      await expect(page.locator('button.sp-chip')).toHaveText(/Student: Nepal/)
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
      await page.screenshot({ path: 'uat-artifacts/s1480-phone-strip.png', fullPage: true })
    } finally { await srv.close() }
  })
})

test('Mockup v2 shell: Study Square logo, themes from the portal setting and saved on the server, the menu count and the Dashboard tasks', async () => {
  const shell = read('portal/src/screens/Shell.jsx')
  // s1529: the logo is the portal setting brand_logo_url, the Study Square file until a Platform Admin changes it
  expect(shell).toMatch(/: '\/brand\/study-square-logo\.png'/)
  expect(shell).toMatch(/<img src=\{src\} alt="Study Square, International Education Advisors"/)
  expect(fs.existsSync('portal/public/brand/study-square-logo.png')).toBe(true)
  expect(shell).toMatch(/<div className="shell" data-theme=\{theme \|\| undefined\} style=\{style\}>/)   // s1529: the brand colours as a style
  expect(shell).toMatch(/\{themes\.map\(code => <option key=\{code\} value=\{code\}>\{themeLabel\(code\)\}<\/option>\)\}/)   // the database's list, not one in the code
  expect(shell).toMatch(/\{n\.count === 'saved' && <SavedCount \/>\}/)
  const portal = read('portal/src/lib/portal.jsx')
  expect(portal).toMatch(/rpc\('portal_prefs_save_v1', \{ p_args: \{\} \}\)/)                       // read back with {} (writes nothing)
  expect(portal).toMatch(/const theme = state\.context\?\.display\?\.theme \|\| state\.looks\?\.theme \|\| themes\[0\] \|\| null/)
  expect(portal).toMatch(/savePrefs\(\{ theme: code \}\)/)                                              // saved on the server (s1210)
  expect(portal).not.toMatch(/prefs\.theme|update\(\{ theme/)                                          // never a browser-only copy
  const { themeLabel } = await import('../../portal/src/lib/themes.js')
  expect(themeLabel('studysquare')).toBe('Study Square (logo colours)')
  expect(themeLabel('sunrise')).toBe('Sunrise')                                                           // a new code the setting adds still shows
  expect(read('portal/src/lib/themes.js')).not.toMatch(/export const THEMES|DEFAULT_THEME/)
  const css = read('portal/src/styles.css')
  for (const code of ['studysquare', 'indigo', 'ocean', 'forest', 'plum', 'graphite']) expect(css, code).toContain(`.shell[data-theme='${code}'] {`)
  expect(css).toMatch(/\.shell\[data-theme='studysquare'\] \{ --indigo:#484445; --indigo-d:#2b2829; --teal:#cc2034 \}/)   // sampled from the logo
  expect(read('portal/src/lib/saved.js')).toMatch(/window\.dispatchEvent\(new Event\('portal-saved-changed'\)\)/)
  const dash = read('portal/src/screens/Dashboard.jsx')
  expect(dash).toMatch(/<nav className="task-row" aria-label="Start here">/)
  expect(dash).toMatch(/Find courses<\/strong><span>Search in plain words\. No student needed\./)
  expect(dash).toMatch(/\{counsellor && <a className="task-card" href="#\/proposals\/new"><strong>Create proposal/)
})
