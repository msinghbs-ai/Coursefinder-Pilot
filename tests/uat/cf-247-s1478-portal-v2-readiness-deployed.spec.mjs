// Guards: CF-247 s1478 (PC-20261130-WEEKEND-24X7-DELIVERY; SS-Programme-Control 1 Dec 2026 05:49 "complete search v2 activation readiness, privacy safeguards and rollback tests"; S1-Portal-UX-Search design §18.3 and §18.5, fixtures v4 (tests/fixtures/portal/feedback-8a-8b-regression.json, md5 aff34d945ac5b086bfba4a928e851a34, byte copy of the admin fixture); S1-Portal-Admin-Config §24.7 S6c A11/A12/N59; D-PUX-5 rollback): signed in to the live Portal as the existing rank-2 Counsellor UAT identity, the live public.portal_course_search_v2 answers every fixture v4 case with the §18.3 shape, the fixture's understood[] keys and spelling corrections, no course both exact and an alternative, an unmet reason on every alternative and dated card intakes in order; a search carrying synthetic personal details comes back with their kinds in removed_kinds and none of the text anywhere in the reply; v1 still answers (rollback); and the Courses screen, on whichever search the Platform Admin's setting chooses, renders the fixture's 8B-F search at 1440 px and 412 px with no horizontal overflow. Read-only: searches as a Counsellor would (topic words may be embedded and cached as for any search); nothing is saved and no setting is changed. No secret or token is printed.
// Runs in the existing Deployed UAT workflow, targeted with s1409 and s1473 when portal/, the fixture or this spec change.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const PORTAL = (process.env.UAT_PORTAL_URL || 'https://studysearch-portal.techm.workers.dev').replace(/\/$/, '')
const FIX = JSON.parse(fs.readFileSync('tests/fixtures/portal/feedback-8a-8b-regression.json', 'utf8'))
// synthetic only (decision P1): an invented name, a reserved .test address, a fictional mobile number and a made-up student reference
const PRIVATE = { q: 'Bachelor of Nursing in Melbourne for Priya S priya.s@example.test 0412 345 678 SS-104233', must_not_appear: ['example.test', 'priya.s', '0412', '345 678', 'SS-104233'], kinds: ['email', 'phone', 'student_reference'] }

async function signedIn(page) {
  const email = process.env.UAT_R2_EMAIL?.trim(), password = process.env.UAT_R2_PASSWORD
  if (!email || !password) throw new Error('Missing UAT_R2_EMAIL/UAT_R2_PASSWORD. Configure repository Actions secrets SS_UATR2_Email and SS_UATR2_PWD.')
  // the Portal's own calls carry its public address, publishable key and the person's session; the spec reuses them for direct reads (never printed)
  let api = null
  page.on('request', (req) => {
    const m = /^(https:\/\/[^/]+)\/rest\/v1\/rpc\//.exec(req.url())
    const h = req.headers()
    if (m && h.apikey && /^Bearer /.test(h.authorization || '')) api = { base: m[1], headers: { apikey: h.apikey, authorization: h.authorization, 'content-type': 'application/json' } }  // the latest signed-in call wins
  })
  await page.goto(`${PORTAL}/#/courses`)
  const emailInput = page.locator('input[type="email"]').first()
  if (await emailInput.isVisible({ timeout: 20_000 }).catch(() => false)) {
    await emailInput.fill(email)
    await page.locator('input[type="password"]').first().fill(password)
    await page.getByRole('button', { name: /^sign in$/i }).click()
  }
  await expect(page.locator('nav[aria-label="Portal"]')).toBeVisible({ timeout: 60_000 })
  await expect.poll(() => api !== null, { timeout: 30_000 }).toBe(true)
  return api
}

async function call(page, api, name, args) {
  const res = await page.request.post(`${api.base}/rest/v1/rpc/${name}`, { headers: api.headers, data: { p_args: args } })
  if (res.status() !== 200) {
    // the database's error code and message (never the request headers) so a failure names its cause
    const b = await res.json().catch(() => ({}))
    expect(res.status(), `${name} answers for "${args.q}": ${b.code || ''} ${b.message || ''} ${b.details || ''} ${b.hint || ''}`.trim()).toBe(200)
  }
  return res.json()
}

function evidence(info, name, body) {
  const dir = path.resolve('uat-artifacts'); fs.mkdirSync(dir, { recursive: true })
  fs.writeFileSync(path.join(dir, `s1478-${info.project.name}-${name}.txt`), body)
  return info.attach(`${name}-${info.project.name}`, { body, contentType: 'text/plain' })
}

const intakeKey = (i) => (i?.start_date ? String(i.start_date).slice(0, 10) : null)

test.describe('Portal search v2 activation readiness on the live Portal @deployed', () => {
  test.describe.configure({ timeout: 240_000 })

  test('fixtures v4: every case answers in the §18.3 shape with the expected filters and the result invariants', async ({ page }, info) => {
    const api = await signedIn(page)
    const lines = []
    for (const c of FIX.cases) {
      const r = await call(page, api, 'portal_course_search_v2', c.request)
      for (const k of ['understood', 'unresolved', 'exact', 'exact_total', 'alternatives', 'alternatives_total', 'alternative_groups', 'statement', 'sort', 'sorts', 'ranking', 'removed_kinds']) expect(r, `${c.id}: reply has ${k}`).toHaveProperty(k)
      const keys = (r.understood || []).map((u) => u.key)
      for (const u of c.expect.understood || []) {
        expect(keys, `${c.id}: understood has ${u.key}`).toContain(u.key)
        if (u.corrected) {
          const got = r.understood.find((x) => x.key === u.key)
          expect(got?.corrected, `${c.id}: ${u.key} is a spelling correction`).toBe(true)
          expect(String(got?.from || '').toLowerCase(), `${c.id}: corrected from what was typed`).toBe(String(u.from).toLowerCase())
        }
      }
      const exactIds = new Set((r.exact || []).map((x) => x.course_id))
      for (const a of r.alternatives || []) {
        expect(exactIds.has(a.course?.course_id), `${c.id} INV-2: ${a.course?.course_id} is not also exact`).toBe(false)
        expect((a.unmet || []).length, `${c.id} INV-3: every alternative names what it misses`).toBeGreaterThan(0)
        for (const u of a.unmet) { expect(u.key).toBeTruthy(); expect(u.text).toBeTruthy() }
      }
      for (const card of r.exact || []) {
        const dated = (card.intakes || []).map(intakeKey).filter(Boolean)
        expect(dated, `${c.id} INV-6: ${card.course_id} dated intakes in order`).toEqual([...dated].sort())
      }
      expect(typeof r.statement === 'string' && r.statement.length > 0 || (r.unresolved || []).length > 0, `${c.id}: a statement, or a question about an unclear word`).toBe(true)
      lines.push(`${c.id} "${c.request.q}": understood=[${keys.join(',')}] exact_total=${r.exact_total} alternatives_total=${r.alternatives_total} ranking=${r.ranking} sort=${r.sort} | ${r.statement || ''}`)
    }
    await evidence(info, 'fixtures-v4', lines.join('\n'))
  })

  test('privacy (S6c, A11/A12/N59): synthetic personal details are reported by kind and appear nowhere in the reply', async ({ page }, info) => {
    const api = await signedIn(page)
    const r = await call(page, api, 'portal_course_search_v2', { q: PRIVATE.q, countries: ['AU'], removed: [], relax: [] })
    for (const k of PRIVATE.kinds) expect(r.removed_kinds, `removed_kinds names ${k}`).toContain(k)
    const text = JSON.stringify(r)
    for (const s of PRIVATE.must_not_appear) expect(text.toLowerCase(), `the reply carries no "${s}"`).not.toContain(s.toLowerCase())
    expect((r.understood || []).map((u) => u.key)).toEqual(expect.arrayContaining(['level', 'programme', 'city']))
    await evidence(info, 'privacy', `removed_kinds=${JSON.stringify(r.removed_kinds)} understood=[${(r.understood || []).map((u) => `${u.key}:${u.label}`).join(', ')}] exact_total=${r.exact_total}`)
  })

  test('rollback (D-PUX-5): v1 still answers with its own shape, and the Portal setting names v1 or v2', async ({ page }, info) => {
    const api = await signedIn(page)
    const c = FIX.cases.find((x) => x.id === '8B-F')
    const r1 = await call(page, api, 'portal_course_search_v1', c.request)
    for (const k of ['understood', 'exact', 'near_misses', 'total']) expect(r1, `v1 reply has ${k}`).toHaveProperty(k)
    const res = await page.request.post(`${api.base}/rest/v1/rpc/portal_settings_v1`, { headers: api.headers, data: {} })
    const settings = await res.json()
    expect(['v1', 'v2']).toContain(String(settings.search_function_version))
    await evidence(info, 'rollback', `search_function_version=${settings.search_function_version}; v1 8B-F exact=${(r1.exact || []).length} total=${r1.total} near_misses=${(r1.near_misses || []).length}`)
  })

  test('the Courses screen renders the 8B-F search on the chosen search, with no horizontal overflow', async ({ page }, info) => {
    await signedIn(page)
    const c = FIX.cases.find((x) => x.id === '8B-F')
    await page.goto(`${PORTAL}/#/courses?${new URLSearchParams({ q: c.request.q })}`)
    await expect(page.locator('article.card.course').first()).toBeVisible({ timeout: 45_000 })
    const v2 = await page.locator('p.statement').isVisible().catch(() => false)
    if (v2) await expect(page.locator('details.altbox').first()).not.toHaveAttribute('open', '')   // D-PUX-6: collapsed
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), 'no horizontal overflow').toBe(true)
    const vp = page.viewportSize()
    await evidence(info, 'screen-8B-F', `${vp.width}x${vp.height} search=${v2 ? 'v2 (statement shown)' : 'v1'} count="${await page.locator('p.count').first().innerText().catch(() => '')}"`)
    await page.screenshot({ path: path.resolve('uat-artifacts', `s1478-${info.project.name}-screen-8B-F.png`), fullPage: false })
  })
})

// The deployed phone gate runs only for a targeted spec holding @responsive; this block asserts the phone width first (G4)
test.describe('Portal search at phone width @deployed @responsive', () => {
  test('412 px: the 8B-F search renders on the chosen search with no horizontal overflow', async ({ page }) => {
    expect(page.viewportSize().width).toBe(412)
    await signedIn(page)
    await page.goto(`${PORTAL}/#/courses?${new URLSearchParams({ q: FIX.cases.find((x) => x.id === '8B-F').request.q })}`)
    await expect(page.locator('article.card.course').first()).toBeVisible({ timeout: 45_000 })
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), 'no horizontal overflow at 412 px').toBe(true)
  })
})
