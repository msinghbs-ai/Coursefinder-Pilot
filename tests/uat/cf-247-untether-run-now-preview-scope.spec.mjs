// Guards: COORD-S1 releases 62, 66 and 69 §7, s2078/s2081, UI-OnDemandRunNow and UI spec Amendment 4. Only the previewed universities and steps may run. No implicit spend, crossed scope or lost university identity.
import { test, expect } from '@playwright/test'
import { asRole } from './support/role-fixtures.mjs'
import { bridgeUniversityOnDemand, openRowRun } from './support/university-ondemand-mock.mjs'
import { mockLaneFunnels } from './support/lane-funnel-mock.mjs'
import { mockPim } from './support/pim-mock.mjs'

const providers = [{ id: 'u1', name: 'Example University' }, { id: 'u2', name: 'Second University' }]
const stored = ['read', 'admit', 'validate', 'publish']
const extra = ['uniscout', 'website_discover', 'plan', 'fetch', 'currency_validator']
const rpc = 'https://example.supabase.co/rest/v1/rpc/'
const previewButton = root => root.locator('[data-run-now-preview-btn]')
const runButton = root => root.locator('[data-run-now-run-btn]')

async function fixture(page, rank, { allow = true, waitForPreview } = {}) {
  // This file is strictly local. A deployed base must fail before navigation.
  expect(new URL(test.info().project.use.baseURL).hostname).toMatch(/^(127\.0\.0\.1|localhost)$/)
  // Pin the row IDs instead of relying on the unrelated adapters seed.
  await asRole(page, rank, { universities: providers.map(({ id, name }) => ({
    provider_id: id, name, university: true, country: 'AU', state: 'Test', pages: 1, pages_read: 1
  })) })
  await mockLaneFunnels(page)
  await mockPim(page)
  await bridgeUniversityOnDemand(page, providers[0])
  const calls = []
  await page.route(rpc + 'admin_provider_pick_v1', route => {
    const { p_ids = [], p_query } = route.request().postDataJSON()
    return route.fulfill({ json: { named: providers.filter(p => p_ids.includes(p.id)), found: p_query ? providers : [] } })
  })
  await page.route(rpc + 'admin_ondemand_run_v1', async route => {
    const body = route.request().postDataJSON()
    calls.push(body)
    if (body.p_mode === 'run') return route.fulfill({ json: { request: 'req-1', state: 'running', starting: body.p_scope.provider_ids, runs: [], refused: [] } })
    if (waitForPreview) await waitForPreview()
    const universities = body.p_scope.provider_ids.map(provider_id => ({
      provider_id, name: providers.find(p => p.id === provider_id).name, action: 'starts a run', courses: 1, courses_with_official_link: 1
    }))
    return route.fulfill({ json: {
      can_run: allow && (rank === 6 || Boolean(body.p_steps?.length && body.p_steps.every(k => stored.includes(k)))),
      stored_only_steps: [...stored, 'report'], available_steps: [...stored, ...extra, 'report'], universities, totals: { courses: universities.length,
        pages_to_capture: body.p_steps === null ? 1 : 0, container_items: universities.length,
        firecrawl_credits_max: body.p_steps === null ? 1 : 0, ai_calls: 0 }
    } })
  })
  await page.route(rpc + 'admin_ondemand_requests_v1', route => route.fulfill({ json: { requests: [{
    request: 'req-1', state: 'closed', refused: [],
    runs: [{ provider_id: 'u1', run_id: 'run-1', state: 'done' }],
    result: { universities: [{ provider_id: 'u1', run_id: 'run-1', fields: {
      fees: { admitted: 0, held_by_reason: { PERIOD_CONTRADICTION: 1 }, unchanged: 0, failed: 0, receipts: [] },
      intakes: { admitted: 1, first_fill: 0, refreshed: 1, unchanged: 0, failed: 0, held_by_reason: {},
        jobs: ['job-9'], receipts: [{ receipt_id: 'intakes:row-19', course_id: 'course-1' }] }
    } }] }
  }] } }))
  return calls
}

async function rowPanel(page) {
  await page.goto('/#reader-workbench?tab=universities')
  return openRowRun(page, 'u1')
}

test('rank 3 sees the university and Data delivery without either Run now entry', async ({ page }) => {
  const calls = await fixture(page, 3)
  await page.goto('/#reader-workbench?tab=universities')
  await expect(page.locator('[data-adapter-row="u1"]')).toBeVisible()
  await expect(page.locator('[data-university-ondemand-row]')).toHaveCount(0)
  await page.goto('/#data-delivery')
  await expect(page.locator('[data-operations-progress]')).toBeAttached()
  await expect(page.locator('[data-run-now-card]')).toHaveCount(0)
  expect(calls).toEqual([])
})

for (const rank of [4, 5]) test('rank ' + rank + ' runs exactly the stored choice for one university, without a reason', async ({ page }) => {
  const calls = await fixture(page, rank)
  const panel = await rowPanel(page)
  await expect(runButton(panel)).toBeEnabled()
  const visible = await panel.locator('[data-run-now-step]').evaluateAll(nodes => nodes.map(n => n.dataset.runNowStep))
  expect(visible.sort()).toEqual([...stored].sort())
  const before = calls.at(-1)
  expect(before).toEqual({ p_scope: { provider_ids: ['u1'] }, p_steps: stored, p_mode: 'preview' })
  await runButton(panel).click()
  await expect.poll(() => calls.filter(c => c.p_mode === 'run')).toEqual([{ ...before, p_mode: 'run' }])
  const fees = panel.locator('[data-run-now-field="fees"]')
  await expect(fees).toContainText('Example University')
  await expect(fees).toContainText(/period contradiction/i)
  const receipt = panel.locator('[data-run-now-field="intakes"] [data-run-now-receipt]')
  await expect(receipt).toHaveText('intakes:row-19')
  await expect(receipt).toHaveAttribute('data-run-now-receipt', 'intakes:row-19')
})

test('an explicit can_run false keeps Run disabled despite valid stored steps', async ({ page }) => {
  const calls = await fixture(page, 4, { allow: false })
  const panel = await rowPanel(page)
  await expect(panel.locator('[data-run-now-preview]')).toBeVisible()
  await expect(previewButton(panel)).toBeEnabled()
  await expect(runButton(panel)).toBeDisabled()
  expect(calls.some(c => c.p_mode === 'run')).toBe(false)
})

test('rank 6 clearing the final step must never select the whole workflow', async ({ page }) => {
  const calls = await fixture(page, 6)
  const panel = await rowPanel(page)
  await expect(runButton(panel)).toBeEnabled()
  for (const step of extra) await expect(panel.locator('[data-run-now-step="' + step + '"]')).toBeVisible()
  const read = panel.locator('[data-run-now-step="read"] input')
  await read.check()
  await expect(runButton(panel)).toBeEnabled()
  expect(calls.at(-1).p_steps).toEqual(['read'])
  const count = calls.length
  await read.uncheck()
  await expect(runButton(panel)).toBeDisabled()
  await expect(panel.getByRole('radio', { name: /whole workflow/i })).not.toBeChecked()
  await expect(read).toBeEnabled()
  expect(calls.slice(count).some(c => c.p_steps === null || c.p_mode === 'run')).toBe(false)
})

test('a late preview cannot authorise a different university selection', async ({ page }) => {
  let release
  const gate = new Promise(resolve => { release = resolve })
  const calls = await fixture(page, 6, { waitForPreview: () => gate })
  await page.goto('/#data-delivery')
  const card = page.locator('[data-run-now-card]')
  const search = card.locator('[data-provider-picker] input[type=search]')
  const add = async name => {
    await search.fill(name)
    await card.getByRole('option', { name, exact: true }).click()
  }
  await add(providers[0].name)
  await previewButton(card).click()
  try {
    await expect.poll(() => calls.length).toBeGreaterThan(0)
    expect(calls[0].p_scope.provider_ids).toEqual(['u1'])
    // A locked picker is also safe. In that case change scope immediately after the preview.
    if (await search.isVisible() && await search.isEnabled()) await add(providers[1].name)
  } finally { release() }
  await expect(previewButton(card)).toBeEnabled()
  if (await card.locator('[data-provider-chip="u2"]').count() === 0) await add(providers[1].name)
  await expect(card.locator('[data-provider-chip]')).toHaveCount(2)
  await expect(runButton(card)).toBeDisabled()
  await expect(card.locator('[data-run-now-preview]')).toHaveCount(0)
  await previewButton(card).click()
  await expect(card.locator('[data-run-now-university]')).toHaveCount(2)
  await expect(runButton(card)).toBeEnabled()
  expect(calls.at(-1).p_scope.provider_ids).toEqual(['u1', 'u2'])
  expect(calls.some(c => c.p_mode === 'run')).toBe(false)
})
