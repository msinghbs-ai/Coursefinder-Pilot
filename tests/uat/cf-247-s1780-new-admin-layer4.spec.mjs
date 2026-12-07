// Guards: CF-247 s1780 (next-wave plan v1.0 W3-3, U-4, COORD-20261207-313; s121 phone use): the new Admin Layer 4 inbox shows every cause with its age alert and the evidence of its oldest items, lets a Pipeline Operator decide one cause in one governed batch with a reason and the exact confirmation, never offers a batch where the database refuses one, and is usable at phone width.
import { expect, test } from '@playwright/test'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../../admin/', import.meta.url))
const ids = ['00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a3']
const causes = {
  observed_at: '2026-12-07T00:00:00Z',
  settings: { warn_days: 3, late_days: 7, samples: 3, batch_max: 50 },
  can_decide: true,
  totals: { waiting: 6, late: 4, due_soon: 1, fresh: 1, oldest_days: 42, causes: 2 },
  causes: [
    { cause_key: 'c-duration', entity_type: 'course', field_code: 'duration', wordings: 1,
      reason: 'The course page states more than one duration; please choose the one that applies to this course.',
      waiting: 3, late: 3, due_soon: 0, fresh: 0, oldest_days: 16, alert: 'late',
      samples: [{ id: ids[0], age_days: 16, title: 'Bachelor of Example Studies', code: '012345A', provider: 'Example University',
        proposed: { value: '3 years' }, current: {}, quote: 'Duration: 3 years full-time', page_url: 'https://example.edu/courses/bes',
        captured_at: '2026-11-21T03:00:00Z', content_hash: 'a'.repeat(64) }],
      batch: { allowed: true, why: null, actions: ['approve', 'reject', 'request_more_evidence', 'return_layer2'], claimed_by_others: 0, ids } },
    { cause_key: 'c-entry', entity_type: 'course', field_code: 'course_entry_first_read', wordings: 2,
      reason: 'Machine rule aer-machine-v1 did not admit this: all_rows_held.',
      waiting: 3, late: 1, due_soon: 1, fresh: 1, oldest_days: 13, alert: 'late', samples: [],
      batch: { allowed: false, why: 'aer_review_path_only', actions: ['approve'], claimed_by_others: 0, ids: [] } },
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
    if (name === 'admin_read') return route.fulfill({ json: { authenticated: true, role_rank: rank, role: rank >= 6 ? 'platform_admin' : rank === 4 ? 'pipeline_operator' : 'curator' } })
    calls.push({ name, body: route.request().postDataJSON() })
    if (typeof responses[name] === 'function') return route.fulfill({ json: responses[name](route.request().postDataJSON()) })
    if (Object.hasOwn(responses, name)) return route.fulfill({ json: responses[name] })
    return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Could not find the function' } })
  })
  return calls
}

test('causes come with their age alert and evidence; a Pipeline Operator decides one cause in one batch', async ({ page }) => {
  const calls = await signIn(page, 4, {
    admin_layer4_causes_v1: causes,
    layer4_batch_decide_v1: () => ({ ok: true, decided: 3, action: 'reject', mass_operation_id: '00000000-0000-0000-0000-0000000000ff' }),
  })
  await page.goto(`${base}/#/layer4`)
  await expect(page.getByRole('heading', { name: 'Layer 4 inbox' })).toBeVisible()
  await expect(page.getByRole('alert')).toContainText('4 items have waited longer than 7 days. The oldest has waited 42 days.')
  await expect(page.getByRole('heading', { name: 'Duration · Course' })).toBeVisible()
  await page.getByText('Evidence of the oldest 1').click()
  await expect(page.getByText('“Duration: 3 years full-time”')).toBeVisible()
  await expect(page.getByRole('link', { name: 'https://example.edu/courses/bes' })).toHaveAttribute('rel', 'noopener noreferrer')
  await expect(page.getByText('Entry requirement items are decided one at a time in the entry requirement review (decision A2).')).toBeVisible()
  await expect(page.getByRole('button', { name: /in one batch$/ })).toHaveCount(1)

  await page.getByRole('button', { name: 'Decide 3 in one batch' }).click()
  await page.getByRole('button', { name: 'Reject', exact: true }).click()
  await page.getByLabel('Reason').fill('Shared page lists several durations')
  const decide = page.getByRole('button', { name: 'Decide the batch' })
  await page.getByLabel('Type REJECT 3 to confirm').fill('REJECT 2')
  await expect(decide).toBeDisabled()
  await page.getByLabel('Type REJECT 3 to confirm').fill('REJECT 3')
  await decide.click()
  await expect(page.getByRole('status').filter({ hasText: 'Reject: 3 items decided for Duration.' })).toBeVisible()
  const sent = calls.find(call => call.name === 'layer4_batch_decide_v1').body
  expect(sent).toEqual({ p_item_ids: ids, p_action: 'reject', p_reason: 'Shared page lists several durations', p_confirmation: 'REJECT 3',
    p_batch_label: 'Layer 4 by cause: duration' })
  expect(calls.filter(call => call.name === 'admin_layer4_causes_v1').length).toBeGreaterThanOrEqual(2)

  await page.getByLabel('Find a cause, course or provider').fill('example university')
  await expect(page.getByRole('heading', { name: 'Duration · Course' })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Course entry first read · Course' })).toHaveCount(0)
})

test('a Curator reads the causes but is never offered a batch decision; a refused batch shows the database message', async ({ page }) => {
  const calls = await signIn(page, 3, { admin_layer4_causes_v1: { ...causes, can_decide: false } })
  await page.goto(`${base}/#/layer4`)
  await expect(page.getByRole('heading', { name: 'Duration · Course' })).toBeVisible()
  await expect(page.getByRole('button', { name: /in one batch$/ })).toHaveCount(0)
  await expect(page.getByText('Batch decisions need the Pipeline Operator role.').first()).toBeVisible()
  expect(calls.map(call => call.name)).not.toContain('layer4_batch_decide_v1')
})

test('a batch the database does not confirm is reported, not shown as done', async ({ page }) => {
  await signIn(page, 4, {
    admin_layer4_causes_v1: causes,
    layer4_batch_decide_v1: { ok: false, decided: 0, message: '3 AER item(s) skipped: AER items are decided one at a time' },
  })
  await page.goto(`${base}/#/layer4`)
  await page.getByRole('button', { name: 'Decide 3 in one batch' }).click()
  await page.getByRole('button', { name: 'Approve', exact: true }).click()
  await page.getByLabel('Reason').fill('Checked against the pages')
  await page.getByLabel('Type APPROVE 3 to confirm').fill('APPROVE 3')
  await page.getByRole('button', { name: 'Decide the batch' }).click()
  await expect(page.getByText('3 AER item(s) skipped: AER items are decided one at a time')).toBeVisible()
  await expect(page.getByRole('status').filter({ hasText: 'items decided' })).toHaveCount(0)
})

test('Layer 4 inbox by cause works at phone width @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThanOrEqual(480)
  await signIn(page, 4, { admin_layer4_causes_v1: causes })
  await page.goto(`${base}/#/layer4`)
  await expect(page.getByRole('heading', { name: 'Duration · Course' })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0)
  const evidence = page.getByText('Evidence of the oldest 1')
  expect((await evidence.boundingBox()).height).toBeGreaterThanOrEqual(44)
  await evidence.click()
  await expect(page.getByText('“Duration: 3 years full-time”')).toBeVisible()
  const batch = page.getByRole('button', { name: 'Decide 3 in one batch' })
  expect((await batch.boundingBox()).height).toBeGreaterThanOrEqual(44)
  await batch.click()
  await expect(page.getByLabel('Reason')).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0)
})
