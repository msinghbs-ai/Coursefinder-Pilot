// Guards: QA-Untether-Tests, UI-Untether-Cleanup #2539, release 324 lane answer (f), G4 and s557.
// Field sources for on-demand Course description stays auditable while its source rules are in use.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { asRole } from './support/role-fixtures.mjs'

const rpc = 'https://example.supabase.co/rest/v1/rpc/'
const card = '[data-card="coverage.field-sources"]'

async function editSources(page, { failRefresh = false } = {}) {
  await asRole(page, 6)
  const writes = []
  let failed = false
  await page.route(rpc + 'admin_field_coverage', r => r.fulfill({ json: {
    register: [], courses_by_country: [], providers_by_country: [], crosscheck: [], items: [], can_manage: true
  } }))
  await page.route(rpc + 'admin_enrich_fields', r => {
    const { p_action, p_args } = r.request().postDataJSON()
    if (p_action === 'rule_set') {
      writes.push(p_args)
      return r.fulfill({ json: { ok: true } })
    }
    if (p_action !== 'fields') return r.fulfill({ status: 400, json: { message: 'Unexpected operation' } })
    if (writes.length && failRefresh && !failed) {
      failed = true
      return r.fulfill({ status: 400, json: { message: 'Fixture read-back unavailable' } })
    }
    return r.fulfill({ json: {
      can_manage: true, countries: ['AU', 'NZ'],
      fields: [{ field: 'description', label: 'Course description', allowed: ['ai_stored', 'scraper'] }],
      rules: [{ country: 'ALL', field: 'description', sources: writes[0]?.sources ?? ['ai_stored'] }]
    } })
  })
  await page.goto('/#environment?tab=settings')
  await page.locator('[data-field-targets-checks] > summary').click()
  const c = page.locator(card)
  await c.locator('.cf-card-toggle').click()
  const change = c.getByRole('button', { name: 'Change', exact: true })
  await change.click()
  return { c, writes, change, reason: c.getByLabel('Reason', { exact: true }), save: c.getByRole('button', { name: 'Save', exact: true }) }
}

for (const action of ['cancel and reopen', 'change country']) {
  test('Field sources requires a fresh reason after ' + action, async ({ page }) => {
    const { c, writes, change, reason, save } = await editSources(page)
    await reason.fill('Review of the original scope')
    if (action === 'cancel and reopen') {
      await c.getByRole('button', { name: 'Cancel' }).click()
      await expect(c.locator('[data-source-edit]')).toHaveCount(0)
      await change.click()
    } else {
      await c.getByLabel('Country', { exact: true }).selectOption('NZ')
    }
    await expect(reason).toHaveValue('')
    await c.getByRole('checkbox', { name: 'New read (scraper)' }).check()
    await expect(save).toBeDisabled()
    expect(writes).toEqual([])
  })
}

test('Field sources exposes a failed read-back and retries only the read', async ({ page }) => {
  const { c, writes, reason, save, change } = await editSources(page, { failRefresh: true })
  await c.getByRole('checkbox', { name: 'New read (scraper)' }).check()
  await reason.fill('Allow a new read for descriptions')
  await save.click()
  const retry = c.getByRole('button', { name: /try again|retry|reload/i })
  await expect(retry).toBeVisible()
  await expect(change.and(c.locator(':enabled'))).toHaveCount(0)
  expect(writes).toHaveLength(1)
  await retry.click()
  await expect(c.locator('[data-source-rule="description|ALL"]')).toContainText('New read (scraper)')
  await expect(change).toBeEnabled()
  expect(writes).toHaveLength(1)
})

test('PIM Admin cannot open Field sources through a direct Settings link', async ({ page }) => {
  await asRole(page, 5)
  const actions = []
  await page.route(rpc + 'admin_enrich_fields', r => {
    actions.push(r.request().postDataJSON().p_action)
    return r.fulfill({ json: { can_manage: false, rules: [] } })
  })
  await page.goto('/#environment?tab=settings')
  await expect(page.locator('[data-tab-handoff]')).toContainText('Platform Admin (rank 6)')
  await expect(page.locator(card)).toHaveCount(0)
  expect(actions).toEqual([])
})

test('the UI map includes Field sources in the Settings tab', () => {
  const tab = fs.readFileSync('docs/UI-MAP.md', 'utf8').split('#### ').find(s => s.includes('Tab key `settings`') && s.includes('PipelineSettings.jsx'))
  expect(tab).toContain('coverage.field-sources')
})
