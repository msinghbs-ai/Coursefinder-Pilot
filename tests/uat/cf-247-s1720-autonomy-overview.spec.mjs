// Guards: D68 and D70 (6 Dec 2026) and s121. Autonomy uses the role-checked Overview read, shows unavailable tabs without sample figures, and fits Overview and Exceptions at phone width.
import { readFileSync } from 'node:fs'
import { test, expect } from '@playwright/test'
import { mockAdmin } from './support/admin-mock.mjs'

const overview = JSON.parse(readFileSync(new URL('../fixtures/autonomy-overview.json', import.meta.url), 'utf8'))
const endpoint = '**/rest/v1/rpc/admin_brain_overview_v1'
const tabs = ['Overview', 'Roadblocks', 'Playbooks', 'Exceptions', 'Onboarding', 'Learning', 'Digest']

async function reply(route, json, status = 200) {
  await route.fulfill({ status, json })
}

function atPhoneWidth(page) {
  expect(page.viewportSize().width).toBeLessThanOrEqual(480)
}

async function expectNoHorizontalOverflow(page) {
  expect(await page.locator('.m-main').evaluate(main => main.scrollWidth - main.clientWidth)).toBeLessThanOrEqual(0)
  expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0)
}

test('Overview shows live-shaped counts, labels, and zero exceptions', async ({ page }) => {
  await mockAdmin(page)
  await page.route(endpoint, route => reply(route, overview))
  await page.goto('/#autonomy')
  const panel = page.getByRole('tabpanel', { name: 'Overview' })
  await expect(panel.getByText('17 of 53', { exact: true })).toBeVisible()
  await expect(panel.getByText('0 of 8', { exact: true })).toBeVisible()
  await expect(panel.getByText('Australia · Intake dates', { exact: true })).toBeVisible()
  await expect(panel.getByText('Finished', { exact: true })).toBeVisible()
  await expect(panel.getByText('Coordination', { exact: true })).toBeVisible()
  await expect(panel.getByText('Daily credit cap', { exact: true })).toBeVisible()
  await expect(panel.getByText('75.0%', { exact: true })).toBeVisible()
  await expect(panel.getByText('4 by the platform', { exact: true })).toBeVisible()
  await expect(panel.getByText('2 by chats', { exact: true })).toBeVisible()
  await expect(panel.getByText('0', { exact: true })).toBeVisible()
  await expect(page.getByRole('tab', { name: 'Digest' })).toBeVisible()
})

test('DEVC s1691 shows the exception count while the other figures are unavailable', async ({ page }) => {
  await mockAdmin(page)
  await page.route(endpoint, route => reply(route, { classes: 11, active_playbooks: 1, queued: 2, solved: 3, exceptions: 4 }))
  await page.goto('/#autonomy')
  const panel = page.getByRole('tabpanel', { name: 'Overview' })
  await expect(panel.getByText('Open exceptions')).toBeVisible()
  await expect(panel.getByText('4', { exact: true })).toBeVisible()
  await expect(panel.getByText('Not available yet', { exact: true })).toHaveCount(6)
})

test('all seven tabs show unavailable while their reads are absent', async ({ page }) => {
  await mockAdmin(page)
  await page.route(endpoint, route => reply(route, { code: 'PGRST202', message: 'Function not found' }, 404))
  await page.goto('/#autonomy')
  const sections = page.getByRole('tablist', { name: 'Autonomy sections' })
  await expect(sections.getByRole('tab')).toHaveText(tabs)
  for (const name of tabs) {
    await sections.getByRole('tab', { name }).click()
    await expect(page.getByRole('tabpanel', { name }).getByText('Not available yet', { exact: true })).toBeVisible()
  }
})

test('a failed read offers a retry and a later incomplete snapshot preserves available figures', async ({ page }) => {
  await mockAdmin(page)
  let canRead = false
  await page.route(endpoint, route => canRead
    ? reply(route, { ...overview, engine_writes: null, stalls_found: null, open_exceptions: null,
      activity_window: null, spend_today: { ...overview.spend_today, credits_cap: null } })
    : reply(route, { code: '42501', message: 'Raw service detail' }, 403))
  await page.goto('/#autonomy')
  await expect(page.getByRole('alert')).toHaveText('Could not read the overview.')
  await expect(page.getByText('Raw service detail')).toHaveCount(0)
  canRead = true
  await page.getByRole('button', { name: 'Try again' }).click()
  const panel = page.getByRole('tabpanel', { name: 'Overview' })
  await expect(panel.getByText('17 of 53', { exact: true })).toBeVisible()
  await expect(panel.getByText('Not available yet', { exact: true })).toHaveCount(3)
  await expect(panel.getByText('Daily credit cap', { exact: true })).toHaveCount(0)
})

test('a PIM Admin cannot open Overview or start its signed Platform Admin read', async ({ page }) => {
  await mockAdmin(page, { rank: 5 })
  const reads = []
  await page.route(endpoint, route => {
    reads.push(route.request().url())
    return reply(route, overview)
  })
  await page.goto('/#autonomy')
  await expect(page.getByText(/Platform Admin.*rank 6/i)).toBeVisible()
  await expect(page.getByRole('tablist', { name: 'Autonomy sections' })).toHaveCount(0)
  expect(reads).toHaveLength(0)
})

test('Overview figures and tabs fit on a phone @responsive', async ({ page }) => {
  atPhoneWidth(page)
  await mockAdmin(page)
  await page.route(endpoint, route => reply(route, overview))
  await page.goto('/#autonomy')
  await expect(page.getByText('17 of 53', { exact: true })).toBeVisible()
  const tab = page.getByRole('tab', { name: 'Exceptions' })
  await expect(tab).toBeVisible()
  expect((await tab.boundingBox()).height).toBeGreaterThanOrEqual(44)
  await expectNoHorizontalOverflow(page)
})

test('Exceptions has a readable unavailable state on a phone @responsive', async ({ page }) => {
  atPhoneWidth(page)
  await mockAdmin(page)
  await page.goto('/#autonomy?tab=exceptions')
  const panel = page.getByRole('tabpanel', { name: 'Exceptions' })
  await expect(panel.getByText('Not available yet')).toBeVisible()
  await expect(panel.getByRole('button')).toHaveCount(0)
  await expectNoHorizontalOverflow(page)
})
