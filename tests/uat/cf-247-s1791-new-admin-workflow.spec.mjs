// Guards: CF-247 s1791 (Platform Admin 7 Dec 2026 15:26, COORD-20261207-374; simple flow v1.1 sections 2a and 2b, D82; s121 phone use): the new Admin Workflow & automations screen shows each workflow step with where it runs, each university's last on-demand run and result, the jobs still on a Supabase schedule, and every retiring or paused job with its state, reason, replacement and retire date, flagging a paused job the register does not mark retiring and a retiring job switched on again; it is read only and usable at phone width.
import { expect, test } from '@playwright/test'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'
import { reasonText, retireCounts, retireState, runStage, sortRetiring } from '../../admin/src/lib/workflowView.js'

const root = fileURLToPath(new URL('../../admin/', import.meta.url))
const steps = [
  { seq: 1, stage: 'plan', engine_kind: 'website_discover', on: true, description: 'Discover the provider website before planning a crawl.', runs_where: 'fetcher' },
  { seq: 2, stage: 'plan', engine_kind: null, on: true, description: null, runs_where: 'database' },
  { seq: 3, stage: 'fetch', engine_kind: null, on: true, description: null, runs_where: 'fetcher' },
  { seq: 4, stage: 'read', engine_kind: null, on: true, description: null, runs_where: 'reader_container' },
  { seq: 5, stage: 'admit', engine_kind: null, on: false, description: null, runs_where: 'database' },
]
const read = {
  observed_at: '2026-12-07T05:00:00Z', days: 7,
  template: { key: 'university.standard', version: 2, label: 'University: plan, fetch, read, admit, validate, publish, report' },
  steps,
  universities: [
    { provider_id: '00000000-0000-0000-0000-0000000000d1', name: 'Australian National University', runs: 3, done: 0, stopped: 3, open: 0,
      last: { trigger: 'changed_pages', state: 'failed', template: 'university.standard', stage_seq: 2, started_at: '2026-12-06T16:19:15Z',
        ended_at: '2026-12-06T16:22:18Z', reason: 'PLAN_COVERAGE_BELOW: 0 of 367 linked courses planned', held_stage: null } },
    { provider_id: '00000000-0000-0000-0000-0000000000d2', name: 'Bond University', runs: 1, done: 1, stopped: 0, open: 0,
      last: { trigger: 'on_demand', state: 'done', template: 'university.standard', stage_seq: 8, started_at: '2026-12-07T01:00:00Z',
        ended_at: '2026-12-07T01:20:00Z', reason: null, held_stage: null } },
  ],
  scheduled: [{ job: 'reader-dispatch', schedule: '* * * * *', label: 'Reader dispatch', area: 'Engine' }],
  retiring: [
    { job: 'provider-calendar-intakes', active: false, status: 'retiring', area: 'Admission', replaced_by: 'D22: OnDemand container and mapping modules',
      retire_after: '2026-12-17', note: 'switched off', paused_at: '2026-12-02T23:41:35Z', window: '2d8fc3ee', schedule: '5 * * * *' },
    { job: 'admin-jobs', active: false, status: null, area: null, replaced_by: null, retire_after: null, note: null,
      paused_at: '2026-12-02T23:41:35Z', window: '2d8fc3ee', schedule: '* * * * *' },
    { job: 'coverage-lane-dispatch-b', active: true, status: 'retiring', area: 'Engine', replaced_by: 'Steps 2 to 6 on demand',
      retire_after: '2026-12-02', note: 'switched off', paused_at: null, window: null, schedule: '* * * * *' },
  ],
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
    calls.push(name)
    if (Object.hasOwn(responses, name)) return route.fulfill({ json: responses[name] })
    return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Could not find the function' } })
  })
  return calls
}

test('display rules: reasons in words, stage names from the workflow, switched-on and unmarked jobs first', () => {
  expect(reasonText('PLAN_COVERAGE_BELOW: 0 of 367 linked courses planned')).toBe('Plan coverage below: 0 of 367 linked courses planned')
  expect(reasonText('Missing or ambiguous registered academic calendar')).toBe('Missing or ambiguous registered academic calendar')
  expect(runStage({ stage_seq: 4 }, steps)).toBe('4. Read fields')
  expect(runStage({ stage_seq: 1, held_stage: 'requalify' }, steps)).toBe('Requalify the mapping')
  expect(retireState(read.retiring[1]).key).toBe('unmarked')
  expect(retireState(read.retiring[2]).key).toBe('on')
  expect(retireCounts(read.retiring)).toEqual({ all: 3, retiring: 1, unmarked: 1, on: 1 })
  expect(sortRetiring(read.retiring).map(j => j.job)).toEqual(['coverage-lane-dispatch-b', 'admin-jobs', 'provider-calendar-intakes'])
})

test('a Curator sees where each step runs, each university\'s last run and result, and the retiring jobs with their reason', async ({ page }) => {
  const calls = await signIn(page, 3, { admin_workflow_automations_v1: read })
  await page.goto(`${base}/#/workflow`)
  await expect(page.getByRole('heading', { name: 'Workflow & automations', level: 1 })).toBeVisible()
  const stepRows = page.getByRole('table', { name: 'Workflow steps' }).locator('tbody tr')
  await expect(stepRows).toHaveCount(5)
  await expect(stepRows.nth(0)).toContainText('Fetcher')
  await expect(stepRows.nth(3)).toContainText('Reader container')
  await expect(stepRows.nth(4)).toContainText('Off')

  const uni = page.getByRole('table', { name: 'University runs' }).locator('tbody tr')
  await expect(uni.first()).toContainText('Australian National University')
  await expect(uni.first()).toContainText('Page change')
  await expect(uni.first()).toContainText('2. Plan')
  await expect(uni.first()).toContainText('Plan coverage below: 0 of 367 linked courses planned')
  await expect(uni.nth(1)).toContainText('On demand')
  await expect(uni.nth(1)).toContainText('Completed')

  await expect(page.getByRole('alert')).toContainText('1 job marked retiring is switched on.')
  const jobs = page.getByRole('table', { name: 'Retiring jobs' }).locator('tbody tr')
  await expect(jobs.first()).toContainText('coverage-lane-dispatch-b')
  await expect(jobs.first()).toContainText('Marked retiring, but switched on in the scheduler now.')
  await expect(jobs.nth(1)).toContainText('Off, not marked retiring')
  await expect(jobs.nth(1)).toContainText('maintenance window 2d8fc3ee')
  await expect(jobs.nth(1)).toContainText('Not recorded yet')
  await expect(jobs.nth(2)).toContainText('D22: OnDemand container and mapping modules')
  await expect(jobs.nth(2)).toContainText('17 Dec 2026')
  await page.getByRole('button', { name: 'Not marked retiring (1)' }).click()
  await expect(jobs).toHaveCount(1)
  await page.getByRole('button', { name: 'All (3)' }).click()
  await page.getByLabel('Find a job').fill('calendar')
  await expect(jobs).toHaveCount(1)
  await expect(page.getByText('Reader dispatch')).toBeVisible()
  expect(new Set(calls.filter(n => n !== 'admin_prefs_v1'))).toEqual(new Set(['admin_workflow_automations_v1']))
})

test('@responsive the workflow screen works at phone width', async ({ page }) => {
  expect(page.viewportSize()?.width ?? 0).toBeLessThan(500)
  await signIn(page, 3, { admin_workflow_automations_v1: read })
  await page.goto(`${base}/#/workflow`)
  await expect(page.getByRole('table', { name: 'Retiring jobs' })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
})
