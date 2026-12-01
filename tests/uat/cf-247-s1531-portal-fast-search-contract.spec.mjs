// Guards: CF-247 s1531 (S1 consolidated prompt 2 Dec 2026, Step 2; Platform Admin 05:2x: the index is for signed-in users only): the Portal keeps
// a lean copy of the active courses by version in the browser and searches it in a Web Worker in a few milliseconds (keyword, filters, facet counts)
// while the full search runs; a newer search cancels an older one; Course details are read ahead after a 100 ms rest.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const read = p => fs.readFileSync(p, 'utf8')
const SQL = read('supabase/migrations/20261211004000_cf247_s1531_portal_search_index.sql')

function synthetic(n) {
  const subj = ['Nursing', 'Business', 'Information Technology', 'Data Science', 'Engineering', 'Accounting', 'Education', 'Psychology', 'Law', 'Design']
  const lvl = ['bachelor', 'master', 'diploma', 'graduate_certificate']
  const providers = Array.from({ length: 1600 }, (_, i) => [`p${i}`, `University ${i} of ${['Sydney', 'Melbourne', 'Auckland', 'Toronto'][i % 4]}`])
  const rows = Array.from({ length: n }, (_, i) => [`c${i}`, `${['Bachelor', 'Master', 'Diploma', 'Graduate Certificate'][i % 4]} of ${subj[i % 10]}${i % 7 === 0 ? ' (Honours)' : ''}`, i % 1600,
    ['AU', 'NZ', 'CA', 'UK'][i % 4], lvl[i % 4], subj[i % 10], ['VIC'], ['on_campus'], 20000 + (i % 30) * 1000, 'AUD', `2027-0${1 + (i % 9)}-01`, `0${100000 + i}`])
  return { version: 'v1', fields: ['course_id', 'title', 'provider', 'country', 'level', 'field', 'states', 'delivery', 'fee', 'currency', 'intake', 'code'], providers, rows }
}

test('34,390 courses: one build, then keyword search with filters and facets in under 5 ms on average', async () => {
  const { buildIndex, searchIndex } = await import('../../portal/src/lib/searchCore.js')
  const idx = buildIndex(synthetic(34390))
  expect(idx.rows).toHaveLength(34390)
  const qs = [{ q: 'nursing' }, { q: 'master data', country: 'AU' }, { q: 'bachelor of business melbourne', maxFee: 30000 }, { q: 'engin', level: 'master' }, { q: 'law', intakeFrom: '2027-05-01' }]
  searchIndex(idx, qs[0])
  const t0 = performance.now(); let n = 0
  for (let k = 0; k < 20; k++) for (const q of qs) { searchIndex(idx, q); n++ }
  const avg = (performance.now() - t0) / n
  expect(avg).toBeLessThan(5)
  const r = searchIndex(idx, { q: 'nursing', country: 'AU' })
  expect(r.items[0].title).toMatch(/Nursing/)
  expect(r.facets.country.AU).toBeGreaterThan(0)
  expect(r.items.every(x => x.country === 'AU')).toBe(true)
  expect(searchIndex(idx, { q: 'xylophone' }).total).toBe(0)
})

test('signed-in only, versioned, switchable; no public file; the full search is cancelled by a newer one; details read ahead', () => {
  expect(SQL).toContain("revoke all on function public.portal_search_index_v1() from public, anon;")
  expect(SQL).toContain("v_rank smallint := security.portal_rank_v1(1);")
  expect(SQL).toContain("('portal', 'search_index_on',")
  expect(SQL).toContain("('portal', 'search_index_hours',")
  const loader = read('portal/src/lib/searchIndex.js')
  expect(loader).toContain("rpc('portal_search_index_version_v1')")
  expect(loader).toContain("if (kept?.version === v.version) data = kept.data")
  expect(loader).toContain("new Worker(new URL('../workers/searchIndex.worker.js', import.meta.url), { type: 'module' })")
  expect(loader).not.toMatch(/https?:\/\/|r2\.|\.json\.br/)
  const courses = read('portal/src/screens/Courses.jsx')
  expect(courses).toContain('const ctrl = new AbortController()')
  expect(courses).toContain('return () => { live = false; ctrl.abort() }')
  expect(courses).toContain('setTimeout(() => prefetchCourseDetail(id), 100)')
  expect(fs.existsSync('portal/public/portal-search-index.json')).toBe(false)
})

const SUPA = 'https://example.supabase.co'
test.describe('mocked browser: s1531 instant results', () => {
  test('keyword matches show at once while the full search is slow, then the full results replace them', async ({ page }) => {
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
      const idx = synthetic(2000)
      let release
      const slow = new Promise(r => { release = r })
      await page.route(`${SUPA}/**`, async (route) => {
        const url = new URL(route.request().url())
        if (url.pathname.includes('/functions/v1/')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ items: [] }) })
        const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(url.pathname)
        if (m && m[1] === 'portal_course_search_v2') {
          await slow
          return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ understood: [], unresolved: [], exact: [{ course_id: 'c1', title: 'Bachelor of Nursing (full search)', provider_name: 'University 1', intakes: [] }], exact_total: 1, alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '1 course.', sort: 'best', sorts: ['best'], removed_kinds: [], total: 1 }) })
        }
        const reply = { admin_read: { authenticated: true, role_rank: 2, role: 'counsellor' }, portal_settings_v1: { search_function_version: 'v2', search_index_on: true },
          portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 3 }], markets: [] }, portal_saved_list_v1: { items: [], saved_max: 50, compare_max: 4 },
          portal_search_index_version_v1: { on: true, version: 'v1', hours: 1 }, portal_search_index_v1: { on: true, ...idx } }[m ? m[1] : '']
        await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
      })
      await page.goto(`${b}/#/courses?q=nursing`)
      const instant = page.getByRole('region', { name: 'Instant keyword matches' })
      await expect(instant).toBeVisible({ timeout: 30_000 })
      await expect(instant).toContainText(/keyword matches in [\d.]+ ms/)
      await expect(instant.locator('li').first()).toContainText('Nursing')
      await page.screenshot({ path: 'uat-artifacts/s1531-instant.png', fullPage: false })
      release()
      await expect(page.locator('p.statement')).toHaveText('1 course.', { timeout: 15_000 })
      await expect(instant).toHaveCount(0)
    } finally { await srv.close() }
  })
})
