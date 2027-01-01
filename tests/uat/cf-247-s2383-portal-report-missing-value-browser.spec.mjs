// Guards: Portal-ReportMissingValue (Platform Admin named approval, 1 Jan 2027 09:26; COORD-S1 release 670 item 3): in a real browser, on a computer and a phone, a counsellor reports a missing value from the course details and sees what became of it; a Viewer is not offered it
import { test, expect } from '@playwright/test'
import path from 'node:path'
import fs from 'node:fs'

const SUPA = 'https://example.supabase.co'
const ROOT = path.resolve('portal')
const COURSE = '00000000-0000-4000-8000-0000000000c1'
let server, base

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

const card = { course_id: COURSE, title: 'Bachelor of Examples', provider_name: 'Example Institute (synthetic)', level: 'Bachelor', city: 'Sydney', state_code: 'NSW', duration_value: 3, duration_unit: 'years', intakes: [], course_url: 'https://example.test/course' }
const CATEGORIES = [{ key: 'intake', label: 'Intake or start date' }, { key: 'campus', label: 'Campus or location' }]

async function portal(page, calls, { viewer = false, refuse = null } = {}) {
  const reports = []
  await page.addInitScript(([key]) => {
    const now = Math.floor(Date.now() / 1000)
    localStorage.setItem(key, JSON.stringify({ access_token: 'synthetic', refresh_token: 'synthetic', token_type: 'bearer', expires_in: 3600, expires_at: now + 3600,
      user: { id: '00000000-0000-4000-8000-000000000001', email: 'counsellor@example.test', aud: 'authenticated', role: 'authenticated', user_metadata: { full_name: 'Synthetic Counsellor' } } }))
  }, ['sb-example-auth-token'])
  await page.route(`${SUPA}/**`, async (route) => {
    const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(new URL(route.request().url()).pathname)
    const name = m ? m[1] : ''
    let body = route.request().postData() || ''
    try { body = JSON.parse(body) } catch { /* not JSON */ }
    calls.push({ name, body })
    if (name === 'counsellor_feedback_submit_v1' && refuse) return route.fulfill({ status: 403, contentType: 'application/json', body: JSON.stringify(refuse) })
    if (name === 'counsellor_feedback_submit_v1') reports.unshift({ id: 'r1', created_at: '2027-01-01T00:00:00Z', course_id: COURSE, course: card.title, provider: card.provider_name, issue_categories: body.p_args.issue_categories, notes: body.p_args.notes, status: 'open', stage: 'received', triage_note: null })
    const reply = {
      admin_read: { authenticated: true, role_rank: viewer ? 1 : 2, role: viewer ? 'viewer' : 'counsellor', email: 'counsellor@example.test' },
      portal_settings_v1: { recent_searches_shown: 5 },
      portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 1 }], markets: [] },
      portal_context_v1: { access: viewer ? 'viewer' : 'counsellor', display: { timezone: 'Australia/Melbourne', timezone_source: 'default' }, quick_select: { student_countries: [], pinned_student_countries: [], max: 8 } },
      portal_saved_list_v1: { items: [], saved_max: 50, compare_max: 4 },
      portal_course_search_v1: { understood: [], exact: [card], near_misses: [], relaxations: [], total: 1 },
      portal_course_detail_v1: { course_id: COURSE, title: card.title, provider: { name: card.provider_name }, campuses: [{ campus_id: 'k1', name: 'Main', city: 'Sydney' }], intakes: [], fees: [], english_requirements: [], entry_requirements: [], entry_matrix: [], career_outcomes: [], field_outcomes: [] },
      counsellor_feedback_list_v1: { scope: 'mine', total: reports.length, categories: CATEGORIES, items: reports },
      counsellor_feedback_submit_v1: { ok: true, id: 'r1', status: 'open', stage: 'received' },
      report_detail_v1: { id: 'r1', created_at: '2027-01-01T00:00:00Z', status: 'fixed', stage: 'fixed', outcome: { result: 'fixed', note: 'The July start is now shown.' }, timeline: [{ at: '2027-01-01T00:00:00Z', label: 'Report received' }, { at: '2027-01-01T02:00:00Z', label: 'Verified and fixed' }] },
    }[name]
    await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
  })
}
const openCourse = async page => {
  await page.goto(`${base}/#/courses?q=examples`)
  await page.getByRole('button', { name: 'Course details' }).first().click({ timeout: 30_000 })
  await expect(page.getByRole('heading', { name: 'Official source' })).toBeVisible()
}
const noOverflow = page => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1 && [...document.querySelectorAll('.drawer-body')].every(x => x.scrollWidth <= x.clientWidth + 1))

async function reportAndFollow(page, shot) {
  const calls = []
  await portal(page, calls)
  await openCourse(page)
  const box = page.locator('[data-report-value]')
  await box.getByRole('button', { name: 'Report a missing or wrong value' }).click()
  await box.getByLabel('Which value?').selectOption('campus')
  await expect(box.locator('[data-report-shown]')).toHaveText('Shown now: Main, Sydney')
  await box.getByLabel('Which value?').selectOption('intake')
  await expect(box.locator('[data-report-shown]')).toHaveText('No value is shown now.')
  const send = box.getByRole('button', { name: 'Send report' })
  await expect(send).toBeDisabled()
  await box.getByLabel('The value is missing').check()
  await box.getByLabel('Short note').fill('Ask ana@example.com')
  await expect(box.getByRole('alert')).toContainText('an email address')
  await expect(send).toBeDisabled()
  await box.getByLabel('Short note').fill('July is on the university page')
  expect(await noOverflow(page)).toBe(true)
  await page.screenshot({ path: `uat-artifacts/s2382-${shot}-form.png` })
  await send.click()
  await expect(box.getByRole('status').first()).toContainText('Your report is with the data team')
  const sent = calls.filter(c => c.name === 'counsellor_feedback_submit_v1')
  expect(sent).toHaveLength(1)
  expect(sent[0].body.p_args).toMatchObject({ course_id: COURSE, issue_categories: ['intake'], origin: 'portal', notes: 'The value is missing. July is on the university page' })
  await expect(box.locator('[data-report="r1"]')).toContainText('Received')
  await page.goto(`${base}/#/reports`)
  const mine = page.locator('[data-my-reports] [data-report="r1"]')
  await expect(mine).toContainText('Bachelor of Examples')
  await mine.getByRole('button', { name: 'Show history' }).click()
  await expect(mine).toContainText('Verified and fixed')
  await expect(mine).toContainText('Data team: The July start is now shown.')
  expect(calls.filter(c => c.name === 'counsellor_feedback_list_v1').every(c => c.body.p_args.scope === 'mine')).toBe(true)
  expect(await noOverflow(page)).toBe(true)
  await page.screenshot({ path: `uat-artifacts/s2382-${shot}-reports.png`, fullPage: true })
}

test.describe('mocked browser: report a missing value from the Portal (synthetic data)', () => {
  test('a counsellor reports a missing value, then sees that it was fixed', async ({ page }) => reportAndFollow(page, 'desktop'))

  test('a refused report says why, and the note is kept', async ({ page }) => {
    await portal(page, [], { refuse: { code: '42501', message: 'REPORT_OFF: reporting is switched off for you; ask a Curator to switch it on' } })
    await openCourse(page)
    const box = page.locator('[data-report-value]')
    await box.getByRole('button', { name: 'Report a missing or wrong value' }).click()
    await box.getByLabel('Which value?').selectOption('intake')
    await box.getByLabel('The value is wrong').check()
    await box.getByLabel('Short note').fill('Wrong month')
    await box.getByRole('button', { name: 'Send report' }).click()
    await expect(box.getByRole('alert')).toContainText('Reporting is switched off for you')
    await expect(box.getByLabel('Short note')).toHaveValue('Wrong month')
  })

  test('a Viewer reads the course and is not offered a report', async ({ page }) => {
    const calls = []
    await portal(page, calls, { viewer: true })
    await openCourse(page)
    await expect(page.locator('[data-report-value]')).toHaveCount(0)
    await expect(page.getByRole('link', { name: 'My reports' })).toHaveCount(0)
    expect(calls.some(c => /feedback|report_/.test(c.name))).toBe(false)
  })
})

test.describe('mocked browser: report a missing value at phone width @responsive', () => {
  test('412 px: the form, the report and its history fit with no horizontal overflow', async ({ page }) => {
    expect(page.viewportSize().width).toBe(412)
    await reportAndFollow(page, 'phone')
  })
})
