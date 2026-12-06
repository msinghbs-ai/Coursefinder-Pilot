// Guards: D68, amended D70 (COORD-275 and COORD-278), COORD-291, COORD-310, s1699, s1697, s1731 and s121. The new Admin uses signed Brain reads and governed decisions, with Home and Exceptions usable at phone width.
import { expect, test } from '@playwright/test'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../../admin/', import.meta.url))
const sampleOver = { classes: 13, active_playbooks: 1, queued: 2, solved: 5, exceptions: 1 }
const sampleException = {
  gap_id: 134, class_key: 'qualification_dispatch_blocked', version: 1, state: 'exception',
  opened_at: '2026-12-06T06:30:00Z', scope_kind: 'module', module: 'fees', reason_code: 'qualification_dispatch_blocked',
}
const reads = {
  admin_brain_overview_v1: sampleOver,
  admin_brain_exceptions_v1: [sampleException],
  admin_brain_roadblocks_v1: [sampleException],
  admin_brain_playbooks_v1: [
    { class_key: 'stall', label: 'Workflow stalled', version: 1, active: true, position: 1, action_kind: 'observe_dispatcher', enabled: true, attempts: 4, solved: 3 },
  ],
  admin_brain_learning_v1: {
    rankings: [{ class_key: 'stall', version: 1, position: 1, recommended_position: 2, week_start: '2026-11-30T00:00:00Z',
      sample_count: 4, solved_count: 3, median_usd: 0, median_ms: 1200 }],
    candidates: [{ class_key: 'stall', field: 'fees', fix_action: 'retry_with_source', resolved_holds: 3 }],
  },
  admin_brain_digest_v1: [{ hour: '2026-12-06T07:00:00Z', opened: 2, solved: 1, exceptions: 0, actual_usd: 3.12 }],
}
const observedAt = '2026-12-06T07:00:00Z'
const streams = {
  country: 'AU', hour: observedAt, observed_at: observedAt, reporting_year: 2027,
  provider_types: [{ provider_type: 'university', providers: 4, courses: 40,
    fields: { fees: 17, intakes: 0, entry: 13, links: 31, english: 19, description: 4 } }],
}
const onboarding = {
  observed_at: observedAt,
  workflows: [{ template_key: 'university.standard', version: 2, label: 'University onboarding', due: 3, held: 1, done_24h: 0 }],
  providers: [{ country_code: 'AU', status: 'find_website', total: 7 }],
  source_inductions: [{ country_code: 'NZ', status: 'review', total: 2 }],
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

async function signIn(page, rank = 6, responses = reads) {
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
    if (name === 'admin_read') return route.fulfill({ json: { authenticated: true, role_rank: rank, role: rank === 6 ? 'platform_admin' : 'curator' } })
    calls.push(name)
    if (typeof responses[name] === 'function') return route.fulfill({ json: responses[name](route.request().postDataJSON()) })
    if (Object.hasOwn(responses, name)) return route.fulfill({ json: responses[name] })
    return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Could not find the function' } })
  })
  return calls
}

test('Home reads engine activity and opens exceptions by Sydney day', async ({ page }) => {
  await signIn(page)
  await page.goto(base)
  await expect(page.getByRole('heading', { name: 'Home' })).toBeVisible()
  await expect(page.getByText('Roadblocks solved')).toBeVisible()
  await expect(page.getByText('Spend today')).toBeVisible()
  await page.getByRole('link', { name: 'View exceptions' }).click()
  await expect(page.getByRole('heading', { name: '6 December 2026' })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Qualification dispatch blocked' })).toBeVisible()
  await expect(page.getByText('Version 1')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Record a decision' })).toHaveCount(0)
})

test('a Curator opens Home without reading Brain data and cannot open protected Autonomy screens', async ({ page }) => {
  const calls = await signIn(page, 3)
  await page.goto(base)
  await expect(page.getByText('Autonomy figures are available to Platform Admins.')).toBeVisible()
  await page.goto(`${base}/#/exceptions`)
  await expect(page.getByRole('alert')).toHaveText('This screen needs a higher role than yours.')
  await page.goto(`${base}/#/university-funnel`)
  await expect(page.getByRole('alert')).toHaveText('This screen needs a higher role than yours.')
  expect(calls.filter(name => name.startsWith('admin_brain_'))).toEqual([])
})

test('each live screen uses its own read and missing Onboarding has a plain status', async ({ page }) => {
  await signIn(page)
  for (const [path, value] of [
    ['roadblocks', 'Needs a person'], ['playbooks', 'Step 1 → 2'], ['learning', 'Retry with source'], ['digest', 'Hourly reports'],
    ['onboarding', 'Not available yet'], ['university-funnel', 'Not available yet'],
  ]) {
    await page.goto(`${base}/#/${path}`)
    await expect(page.getByText(value, { exact: true })).toBeVisible()
    if (path === 'playbooks') await expect(page.getByRole('button', { name: /^Review switch/ })).toHaveCount(0)
  }
})

test('University funnel lists the priority universities in rank order, keeps no results distinct from zero and shows refused runs by reason', async ({ page }) => {
  const calls = await signIn(page, 6, { ...reads, admin_university_funnel_v1: { reporting_year: 2027, universities: [
    { provider_id: '00000000-0000-0000-0000-000000000021', provider: 'Example University', in_cohort: true, priority_rank: 1, has_results: true,
      fields: [{ field: 'intakes', pages_stored: 12, pages_read: 10, rows_ok: 4, admitted: 3, already_filled: 2, d57_valid: 1,
        held_by_reason: { OFFICIAL_COURSE_BINDING_MISSING: 6 } }],
      runs_by_state: { done: 2, refused: 3 },
      refused: { total: 5, live: 3, sandbox: 2, by_reason: [
        { template: 'university.standard', sandbox: false, stage: 'read', reason: 'Changed module has no active D56 mapping', runs: 3, last_at: '2026-12-06T16:34:00Z' },
        { template: 'university.requalify', sandbox: true, stage: 'requalify', reason: 'MODULE_DID_NOT_QUALIFY', runs: 2, last_at: '2026-12-06T15:00:00Z' }] } },
    { provider_id: '00000000-0000-0000-0000-000000000023', provider: 'Quiet University', in_cohort: true, priority_rank: 2, has_results: false,
      fields: [], runs_by_state: {}, refused: { total: 0, by_reason: [] } },
    { provider_id: '00000000-0000-0000-0000-000000000022', provider: 'Second University', in_cohort: false, priority_rank: null, has_results: true,
      fields: [{ field: 'english', pages_stored: 2, pages_read: 2, rows_ok: 0, admitted: 0, already_filled: 1, d57_valid: 0, held_by_reason: {} }],
      runs_by_state: {}, refused: { total: 0, by_reason: [] } },
  ] } })
  await page.goto(`${base}/#/university-funnel`)
  await expect(page.getByRole('heading', { name: 'University funnel' })).toBeVisible()
  await expect(page.getByText('Reporting year 2027.', { exact: false })).toBeVisible()
  const priority = page.getByRole('region', { name: 'Priority universities' })
  await expect(priority.getByRole('heading', { level: 3 })).toHaveText(['1. Example University', '2. Quiet University'])
  const example = priority.getByRole('region', { name: '1. Example University' })
  await expect(example.getByRole('row', { name: /Intakes/ }).getByRole('cell')).toHaveText([
    'Intakes', '12', '10', '4', '3', '2', '1', 'Official course binding missing · 6',
  ])
  await expect(example.getByText('Refused runs: 5 (live 3, sandbox 2)')).toBeVisible()
  await expect(example.getByRole('row', { name: /Changed module/ }).getByRole('cell')).toHaveText([
    'University.standard', 'Read', 'Changed module has no active D56 mapping', '3', /./])
  await expect(example.getByRole('row', { name: /MODULE_DID_NOT_QUALIFY/ }).getByRole('cell').first()).toHaveText('University.requalify · Sandbox')
  const quiet = priority.getByRole('region', { name: '2. Quiet University' })
  await expect(quiet.getByText('No D74 results yet for this reporting year.')).toBeVisible()
  await expect(quiet.getByText('Refused runs: 0')).toBeVisible()
  const others = page.getByRole('region', { name: 'Other universities' })
  await expect(others.getByRole('row', { name: /English/ }).getByRole('cell')).toHaveText([
    'English', '2', '2', '0', '0', '1', '0', 'None recorded',
  ])
  const search = page.getByRole('searchbox', { name: 'Find a university' })
  await search.fill('second')
  await expect(priority.getByText('No priority university matches.')).toBeVisible()
  await expect(others.getByRole('heading', { name: 'Second University' })).toBeVisible()
  expect(calls).toContain('admin_university_funnel_v1')
  expect(calls).not.toContain('admin_brain_overview_v1')
})

test('Playbooks refreshes the steps and the weekly review together', async ({ page }) => {
  let position = 2
  let attempts = 4
  const calls = await signIn(page, 6, {
    ...reads,
    admin_brain_playbooks_v1: () => [{ ...reads.admin_brain_playbooks_v1[0], attempts }],
    admin_brain_learning_v1: () => ({
      ...reads.admin_brain_learning_v1,
      rankings: [{ ...reads.admin_brain_learning_v1.rankings[0], recommended_position: position }],
    }),
  })
  await page.goto(`${base}/#/playbooks`)
  await expect(page.getByText('Step 1 → 2', { exact: true })).toBeVisible()
  position = 3
  attempts = 6
  await page.getByRole('button', { name: 'Refresh', exact: true }).click()
  await expect(page.getByText('Step 1 → 3', { exact: true })).toBeVisible()
  await expect(page.getByText('50% of 6 attempts', { exact: true })).toBeVisible()
  expect(calls.filter(name => name === 'admin_brain_learning_v1')).toHaveLength(2)
  expect(calls.filter(name => name === 'admin_brain_playbooks_v1')).toHaveLength(2)
})

test('Roadblocks keeps the live step settings when class totals and executor status are unavailable', async ({ page }) => {
  await signIn(page)
  await page.goto(`${base}/#/roadblocks`)
  const classes = page.getByRole('region', { name: 'Roadblock classes' })
  await expect(classes.getByRole('heading', { name: 'Workflow stalled' })).toBeVisible()
  await expect(classes.getByRole('cell', { name: 'On', exact: true })).toBeVisible()
  await expect(classes.getByRole('cell', { name: 'Not available yet', exact: true })).toBeVisible()
  await expect(classes.getByRole('status')).toHaveText('Showing the first page of playbook steps. Totals by class are not available yet.')
  await expect(classes.getByRole('cell', { name: 'Not built', exact: true })).toHaveCount(0)
})

test('Roadblocks reads class totals and distinguishes an on step with no executor', async ({ page }) => {
  const calls = await signIn(page, 6, { ...reads, admin_brain_roadblock_classes_v1: [{
    class_key: 'stall', label: 'Workflow stalled', counts: { queued: 3, solved: 5, exception: 0 },
    steps: [
      { version: 1, active: true, position: 1, label: 'Observe dispatcher', enabled: true, executor_exists: false },
      { version: 1, active: true, position: 2, label: 'Review stored evidence', enabled: false, executor_exists: true },
      { version: 1, active: true, position: 3, label: 'Check qualification', enabled: true, executor_exists: true, execution_mode: 'observation' },
    ],
  }] })
  await page.goto(`${base}/#/roadblocks`)
  const classes = page.getByRole('region', { name: 'Roadblock classes' })
  await expect(classes.getByRole('heading', { name: 'Workflow stalled' })).toBeVisible()
  await expect(classes.locator('dd')).toHaveText(['3', '5', '0'])
  const missing = classes.getByRole('row', { name: /Observe dispatcher/ })
  await expect(missing.getByRole('cell', { name: 'On', exact: true })).toBeVisible()
  await expect(missing.getByRole('cell', { name: 'Not built', exact: true })).toBeVisible()
  const built = classes.getByRole('row', { name: /Review stored evidence/ })
  await expect(built.getByRole('cell', { name: 'Off', exact: true })).toBeVisible()
  await expect(built.getByRole('cell', { name: 'Yes', exact: true })).toBeVisible()
  const observer = classes.getByRole('row', { name: /Check qualification/ })
  await expect(observer.getByRole('cell', { name: 'Yes · Observation only', exact: true })).toBeVisible()
  expect(calls).not.toContain('admin_brain_playbooks_v1')
})

test('a finished roadblock shows its elapsed time and affected provider', async ({ page }) => {
  await signIn(page, 6, { ...reads, admin_brain_roadblocks_v1: [
    { ...sampleException, state: 'solved', provider_id: 42, finished_at: '2026-12-06T07:00:00Z' },
  ] })
  await page.goto(`${base}/#/roadblocks`)
  const roadblock = page.getByRole('row', { name: /Qualification dispatch blocked/ })
  await expect(roadblock.getByRole('cell', { name: 'Provider 42 · Fees', exact: true })).toBeVisible()
  await expect(roadblock.getByRole('cell', { name: '30 min', exact: true })).toBeVisible()
  await expect(roadblock.getByRole('cell', { name: 'Solved', exact: true })).toBeVisible()
})

test('Home shows the reporting year, admitted counts and remaining gaps from the coverage snapshot', async ({ page }) => {
  const calls = await signIn(page, 6, { ...reads, admin_brain_streams_v1: streams })
  await page.goto(base)
  const coverage = page.getByRole('region', { name: 'Australian course coverage' })
  await expect(coverage.getByText('17 of 40', { exact: false })).toBeVisible()
  await expect(coverage.getByText('23 missing', { exact: true })).toBeVisible()
  await expect(coverage.getByText('0 of 40', { exact: false })).toBeVisible()
  await expect(coverage.getByText('40 missing', { exact: true })).toBeVisible()
  await expect(coverage.getByText(/Fees and dated intakes are for 2027/)).toBeVisible()
  const overviewReads = calls.filter(name => name === 'admin_brain_overview_v1').length
  const coverageReads = calls.filter(name => name === 'admin_brain_streams_v1').length
  await page.getByRole('button', { name: 'Refresh' }).click()
  await expect.poll(() => calls.filter(name => name === 'admin_brain_overview_v1').length).toBeGreaterThan(overviewReads)
  await expect.poll(() => calls.filter(name => name === 'admin_brain_streams_v1').length).toBeGreaterThan(coverageReads)
})

test('Onboarding keeps workflow, provider and register source counts separate', async ({ page }) => {
  await signIn(page, 6, { ...reads, admin_brain_onboarding_v1: onboarding })
  await page.goto(`${base}/#/onboarding`)
  await expect(page.getByText('University onboarding', { exact: true })).toBeVisible()
  await expect(page.getByText('Finished in 24 hours', { exact: true })).toBeVisible()
  await expect(page.getByText('Find website', { exact: true })).toBeVisible()
  await expect(page.getByText('Australia', { exact: true })).toBeVisible()
  await expect(page.getByText('New Zealand', { exact: true })).toBeVisible()
  await expect(page.getByRole('heading', { name: 'Register sources' })).toBeVisible()
})

test('an exception decision uses the signed RPC and requires a reason', async ({ page }) => {
  const submissions = []
  let item = { ...sampleException, decision: null, decision_reason: null, decided_at: null }
  await signIn(page, 6, {
    ...reads,
    admin_brain_exceptions_v1: () => [item],
    admin_brain_exception_decide_v1: payload => {
      submissions.push(payload)
      item = { ...item, decision: payload.p_choice, decision_reason: payload.p_reason, decided_at: observedAt }
      return { gap_id: payload.p_gap_id, choice: payload.p_choice, reason: payload.p_reason, decided_at: observedAt }
    },
  })
  await page.goto(`${base}/#/exceptions`)
  await page.getByRole('button', { name: 'Record a decision' }).click()
  await page.getByRole('button', { name: 'Mark for escalation' }).click()
  const save = page.getByRole('button', { name: 'Save decision' })
  await expect(save).toBeDisabled()
  await page.getByLabel('Reason', { exact: true }).fill('  Qualification needs a new review.  ')
  await save.click()
  await expect(page.getByText('Decision recorded for exception 134.')).toBeVisible()
  await expect(page.getByText('Qualification needs a new review.', { exact: true })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Record a decision' })).toHaveCount(0)
  expect(submissions).toEqual([{ p_gap_id: 134, p_choice: 'escalate', p_reason: 'Qualification needs a new review.' }])
})

test('an exception decision with a mismatched receipt asks the admin to refresh', async ({ page }) => {
  await signIn(page, 6, {
    ...reads,
    admin_brain_exceptions_v1: [{ ...sampleException, decision: null }],
    admin_brain_exception_decide_v1: payload => ({
      gap_id: 135, choice: payload.p_choice, reason: payload.p_reason, decided_at: observedAt,
    }),
  })
  await page.goto(`${base}/#/exceptions`)
  await page.getByRole('button', { name: 'Record a decision' }).click()
  await page.getByRole('button', { name: 'Dismiss' }).click()
  const reason = page.getByRole('textbox', { name: 'Reason', exact: true })
  await reason.fill('Confirmed with the provider.')
  await page.getByRole('button', { name: 'Save decision' }).click()
  await expect(page.getByRole('alert')).toHaveText('Refresh to check whether the decision was recorded.')
  await expect(page.getByText(/Decision recorded for exception/)).toHaveCount(0)
  await expect(reason).toHaveValue('Confirmed with the provider.')
})

test('a playbook switch needs eligible evidence and records a reason against the current step', async ({ page }) => {
  const submissions = []
  const jobId = '00000000-0000-0000-0000-000000000019'
  const [playbook] = reads.admin_brain_playbooks_v1
  let active = { ...playbook, e3_candidates: [
    { candidate_id: 19, job_id: jobId, provider_name: 'Example University', resolved_holds: 8 },
  ] }
  const other = { ...playbook, class_key: 'blocked', label: 'Workflow blocked', e3_candidates: [] }
  await signIn(page, 6, {
    ...reads,
    admin_brain_playbooks_v1: () => [active, other],
    admin_brain_playbook_step_switch_v1: payload => {
      submissions.push(payload)
      active = { ...active, version: 2, enabled: false, e3_candidates: [] }
      return { step: { class_key: 'stall', previous_version: 1, version: 2, position: 1, enabled: false } }
    },
  })
  await page.goto(`${base}/#/playbooks`)
  await expect(page.getByRole('button', { name: 'Review switch off' })).toHaveCount(1)
  await expect(page.getByText('No eligible evidence', { exact: true })).toBeVisible()
  await page.getByRole('button', { name: 'Review switch off' }).click()
  const save = page.getByRole('button', { name: 'Switch step off' })
  await expect(save).toBeDisabled()
  await page.getByLabel('Evidence candidate').selectOption({ label: 'Example University · 8 holds resolved · Evidence 19' })
  await expect(save).toBeDisabled()
  await page.getByLabel('Reason', { exact: true }).fill('  The evidence supports switching this step off.  ')
  await save.click()
  await expect(page.getByText('Step 1 switched off in playbook version 2.')).toBeVisible()
  await expect(page.getByText('2 · Active', { exact: true })).toBeVisible()
  await expect(page.getByRole('button', { name: /^Review switch/ })).toHaveCount(0)
  expect(submissions).toEqual([{
    p_job: jobId, p_candidate_id: 19, p_class: 'stall', p_version: 1,
    p_position: 1, p_enabled: false, p_reason: 'The evidence supports switching this step off.',
  }])
})

test('digest delivery uses the saved channel and writes only on Save delivery choice', async ({ page }) => {
  let channel = 'push'
  const submissions = []
  await signIn(page, 6, {
    ...reads,
    admin_brain_overview_v1: () => ({ ...sampleOver, digest_delivery: channel }),
    admin_brain_digest_delivery_v1: payload => {
      submissions.push(payload)
      channel = payload.p_channel
      return { channel, updated_at: observedAt }
    },
  })
  await page.goto(`${base}/#/digest`)
  await expect(page.getByRole('button', { name: 'Push', exact: true })).toHaveAttribute('aria-pressed', 'true')
  await page.getByRole('button', { name: 'Email', exact: true }).click()
  expect(submissions).toEqual([])
  await page.getByRole('button', { name: 'Save delivery choice' }).click()
  await expect(page.getByText('Delivery choice saved as Email.')).toBeVisible()
  await expect(page.getByRole('button', { name: 'Email', exact: true })).toHaveAttribute('aria-pressed', 'true')
  expect(submissions).toEqual([{ p_channel: 'email' }])
})

test('Digest totals only the reported hours in each Sydney day', async ({ page }) => {
  await signIn(page, 6, { ...reads, admin_brain_digest_v1: [
    { hour: '2026-12-06T15:00:00Z', opened: 3, solved: 2, exceptions: 1, actual_usd: 1.25 },
    { hour: '2026-12-06T13:00:00Z', opened: 2, solved: 0, exceptions: 1, actual_usd: 0 },
    { hour: '2026-12-06T12:00:00Z', opened: 4, solved: 3, exceptions: 0, actual_usd: 1.75 },
  ] })
  await page.goto(`${base}/#/digest`)
  const daily = page.getByRole('region', { name: 'Daily totals' })
  const hours = page.getByRole('region', { name: 'Hourly reports' })
  await expect(daily.getByRole('row', { name: /^7 December 2026/ }).getByRole('cell'))
    .toHaveText(['7 December 2026', '2', '5', '2', '2', 'US$1.25'])
  await expect(daily.getByRole('row', { name: /^6 December 2026/ }).getByRole('cell'))
    .toHaveText(['6 December 2026', '1', '4', '3', '0', 'US$1.75'])
  await expect(hours.getByRole('row')).toHaveCount(4)
})

test('a retired exception control remains hidden on decision-capable data', async ({ page }) => {
  await signIn(page, 6, {
    ...reads,
    admin_brain_exceptions_v1: [{ ...sampleException, decision: null }],
    admin_control_state_v1: { objects: [{ name: 'public.admin_brain_exception_decide_v1', state: 'retired' }] },
  })
  await page.goto(`${base}/#/exceptions`)
  await expect(page.getByRole('heading', { name: 'Qualification dispatch blocked' })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Record a decision' })).toHaveCount(0)
})

test('Home and Exceptions fit at phone width @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThanOrEqual(480)
  await signIn(page, 6, { ...reads, admin_brain_streams_v1: streams, admin_brain_exceptions_v1: [{ ...sampleException, decision: null }] })
  await page.goto(base)
  await expect(page.getByText('Open exceptions', { exact: true })).toBeVisible()
  await expect(page.getByText('23 missing', { exact: true })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0)
  const exceptions = page.getByRole('link', { name: 'View exceptions' })
  expect((await exceptions.boundingBox()).height).toBeGreaterThanOrEqual(44)
  await exceptions.click()
  await expect(page.getByRole('heading', { name: 'Qualification dispatch blocked' })).toBeVisible()
  await page.getByRole('button', { name: 'Record a decision' }).click()
  await expect(page.getByLabel('Reason', { exact: true })).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0)
})
