// Guards: CF-247 s2399 UI-University-OnDemand (Platform Admin PA-2027-01-02-2216): one panel on a university's row, from finding pages to live values; each step calls its existing route, a test writes and switches on nothing, and no one can pass a version there
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { asRole } from './support/role-fixtures.mjs'
import { sampleView, toggleOnDemand } from './support/university-ondemand-mock.mjs'

const sql = readFileSync('supabase/migrations/20261217231116_cf247_s2399_university_ondemand.sql', 'utf8').replace(/^\s*--.*$/gm, '')
const ui = readFileSync('src/UniversityOnDemand.jsx', 'utf8')
const entry = sql.slice(sql.indexOf('create function public.admin_university_ondemand_v1'))
const RPC = 'https://example.supabase.co/rest/v1/rpc/'
const UNI = { id: 'u1', name: 'Example University' }
const DRAFT = { version: 3, state: 'draft', at: '2027-01-02T00:00:00Z', by: 'author', reason: 'x', fields: ['fees', 'intakes'] }
const line = (field, over) => ({ field, module: field, on_version: null, on_since: null, saved: { version: 3, state: 'draft', at: DRAFT.at, by: 'author' }, tested: null, checked: null, may_switch_on: false, ...over })
const tested = { at: DRAFT.at, job: 'j0', state: 'done', pages: 12 }

test('the entry asks the roles of the routes it calls, and passes and switches on nothing', () => {
  expect(entry).toContain("if auth.uid() is null or v_rank < 4 then raise exception")
  expect(entry).toContain("if v_rank < 5 then raise exception 'PIM Admin role required to test settings'")
  expect(entry).toContain("p_mapping => jsonb_build_object('by_provider', jsonb_build_object(v_p::text, v_map))")
  expect(entry).toContain('v_r := public.svc_ondemand_submit_v1(')
  expect(entry.match(/public\.admin_basic_admit_now_v1\(/g)).toHaveLength(2)
  for (const no of ['mapping_module_activate', 'svc_mapping_qualify', 'mapping_module_qualifications', 'svc_admit_now_pass']) expect(entry).not.toContain(no)
  expect(sql).not.toMatch(/\b(drop|truncate|delete from|update\s+\w+\.\w+\s+set)\b/i)
  expect(sql).not.toMatch(/insert into (catalogue|scholarship)\./i)
  expect(sql).toMatch(/revoke all on function [^;]*public\.admin_university_ondemand_v1\(text, jsonb\) from public, anon, authenticated;/)
  expect(sql).toContain('grant execute on function public.admin_university_ondemand_v1(text, jsonb) to authenticated, service_role;')
})

test('a version may be switched on only when it is qualified and its own field passed', () => {
  expect(sql).toContain("'may_switch_on', coalesce(x.st = 'qualified' and (x.checked->>'passed')::boolean, false)")
})

test('the screen names no university or country, and has no way to pass a version', () => {
  expect(ui).not.toMatch(/p_action:'(qualify|pass|review|approve)'/)
  expect(ui).not.toMatch(/\b(Canada|Australia|New Zealand)\b/)
  expect(ui).toContain("call('admin_mapping_modules_v1',{p_action:'activate'")
})

async function open(page, { rank = 6, view = {}, results = [], activate } = {}) {
  await asRole(page, rank)
  const calls = []
  await page.route(`${RPC}admin_university_ondemand_v1`, (r) => {
    const b = r.request().postDataJSON(); calls.push(b)
    if (b.p_action === 'view') return r.fulfill({ json: sampleView(UNI, { versions: [DRAFT], settings: [line('fees'), line('intakes')], can: { test: rank >= 5, switch_on: rank >= 6, admit: true, find: rank >= 6 }, ...(typeof view === 'function' ? view(calls) : view) }) })
    if (b.p_action === 'test') return r.fulfill({ json: { jobs: ['j1'], pages: 12, version: 3, read: 12, reused: 0 } })
    if (b.p_action === 'test_result') return r.fulfill({ json: results.length > 1 ? results.shift() : results[0] })
    return r.fulfill({ json: { bundle: 'b1', requests: [] } })
  })
  await page.route(`${RPC}admit_now_university_status_v1`, (r) => r.fulfill({ json: { bundle: 'b1', found: true, settled: true, created_at: DRAFT.at, fields: {
    english: { read: 12, filled: 4, replaced: 1, unchanged: 2, failed: 0, held: { NOT_PROVED: 3 }, not_on_this_page: 2 } } } }))
  await page.route(`${RPC}admin_mapping_modules_v1`, (r) => { const b = r.request().postDataJSON(); calls.push(b); return r.fulfill({ json: activate ? activate(b) : { activated: true } }) })
  await page.goto('/#reader-workbench?tab=universities')
  await toggleOnDemand(page, UNI.id)
  return { calls, panel: page.locator(`[data-university-ondemand-panel="${UNI.id}"]`) }
}
const RUNNING = { jobs: [{ job: 'j1', state: 'running', version: 3 }], settled: false, pages: 12, read: 5, failed: 0, nothing_found: 1, fields: {}, listed: 0, lines: [] }
const FINISHED = { jobs: [{ job: 'j1', state: 'done', version: 3 }], settled: true, pages: 12, read: 11, failed: 1, nothing_found: 4, listed: 2,
  fields: { fees: { pages: 7, not_proved: 0 }, intakes: { pages: 5, not_proved: 1 } },
  lines: [{ evidence_id: 'e1', url: 'https://example.edu/a', course: 'Course A', status: 'ok', found: [] },
    { evidence_id: 'e2', url: 'https://example.edu/b', course: 'Course B', status: 'ok', found: [{ field: 'intakes', values: ['2027-09-07'], period: null, proved: true, quote: 'Starts 7 September 2027' }] }] }

test('the eight steps show where the university stands; a test reads the draft and shows pages, values and the pages without one', async ({ page }) => {
  await page.clock.install()
  const { calls, panel } = await open(page, { results: [RUNNING, FINISHED] })
  for (const n of [1, 2, 3, 4, 5, 6, 7]) await expect(panel.locator(`[data-university-step="${n}"]`)).toBeVisible()
  await expect(panel.locator('[data-university-role="course"]')).toContainText('14 found, 10 stored, 3 missing, 1 could not be fetched')
  await expect(panel.locator('[data-university-setting="fees"]')).toContainText('Saved, not tested')
  await panel.locator('[data-university-test-btn]').click()
  await expect(panel.locator('[data-university-test-result]')).toContainText('5 of 12 pages read')
  await expect(panel.locator('[data-university-test-btn]')).toBeDisabled()
  await page.clock.runFor(11000)
  await expect(panel.locator('[data-university-test-settled="true"]')).toContainText('Version 3: 11 of 12 pages read, 1 could not be read.')
  await expect(panel.locator('[data-university-test-field="intakes"]')).toContainText('a value on 5 pages, and on 1 more that still needs a second proof')
  await expect(panel.locator('[data-university-test-nothing="4"]')).toBeVisible()
  await panel.getByText('Page by page').click()
  await expect(panel.locator('[data-university-test-page="e2"]')).toContainText('2027-09-07')
  await expect(panel.locator('[data-university-test-page="e1"]')).toContainText('nothing found')
  expect(calls.filter((c) => c.p_action === 'test')).toEqual([{ p_action: 'test', p_args: { provider_id: 'u1', version: 3 } }])
  expect(calls.filter((c) => c.p_action === 'activate')).toEqual([])
})

test('only a passed version is offered to switch on, with a reason; the database\'s refusal is shown and nothing else follows', async ({ page }) => {
  const passed = { passed: true, at: DRAFT.at, by: 'someone', cases: 5, matched: 5, why: null }
  const { calls, panel } = await open(page, { view: { settings: [line('fees', { saved: { ...DRAFT, state: 'qualified' }, tested, checked: passed, may_switch_on: true }), line('intakes', { tested })] }, activate: () => ({ activated: false, refused: 'version is draft, not qualified' }) })
  await expect(panel.locator('[data-university-check="fees"]')).toContainText('passed, 5 of 5 checked pages right')
  await expect(panel.locator('[data-university-check-waits="intakes"]')).toContainText('waits for the independent check')
  await expect(panel.locator('[data-university-switch]')).toHaveCount(1)
  await panel.locator('[data-po-action="university-switch-fees"]').click()
  await panel.getByLabel('Reason: Switch on').fill('passed its check')
  await panel.locator('[data-po-confirm="university-switch-fees"]').click()
  await expect(panel.locator('[data-university-switch="fees"]')).toContainText('Not switched on: version is draft, not qualified')
  expect(calls.filter((c) => c.p_action === 'activate')).toEqual([{ p_action: 'activate', p_args: { provider_id: 'u1', module: 'fees', version: 3, reason: 'passed its check', switch_off_legacy: false } }])
})

test('Admit offers every field of the server; one that is not switched on is shown and cannot be ticked; the result tells live, held and not on the page', async ({ page }) => {
  const { calls, panel } = await open(page, { rank: 4, view: { admit_fields: [{ field: 'links', ready: null }, { field: 'fees', ready: false }, { field: 'english', ready: true }] } })
  await expect(panel.locator('[data-university-test-btn]')).toBeDisabled()
  await expect(panel.locator('[data-university-test-role]')).toBeVisible()
  await expect(panel.locator('[data-admit-now-field-option="fees"]')).toContainText('not switched on here')
  await expect(panel.locator('[data-admit-now-field-option="fees"] input')).toBeDisabled()
  await panel.locator('[data-admit-now-btn]').click()
  const row = panel.locator('[data-admit-now-field="english"]')
  await expect(row).toContainText('5 receipts for the university')
  await expect(row.locator('[data-admit-now-held="3"]')).toContainText('Not proved: 3')
  await expect(row.locator('td[data-label="Not on the page"]')).toHaveText('2')
  expect(calls.filter((c) => c.p_action === 'admit')).toEqual([{ p_action: 'admit', p_args: { provider_id: 'u1', fields: ['links', 'english'] } }])
})

test('a result of an earlier call is found again when the panel is opened', async ({ page }) => {
  const { calls, panel } = await open(page, { view: { last_admit: { bundle: 'b1', at: DRAFT.at } } })
  await expect(panel.locator('[data-admit-now-result="b1"]')).toHaveAttribute('data-admit-now-state', 'done')
  expect(calls.some((c) => c.p_action === 'admit')).toBe(false)
})

test('phone width: every step fits, and a draft is tested and its result read without sideways scroll @responsive', async ({ page }) => {
  expect(page.viewportSize().width).toBeLessThan(500)
  const { panel } = await open(page, { results: [FINISHED] })
  await panel.locator('[data-university-test-btn]').click()
  await expect(panel.locator('[data-university-test-settled="true"]')).toBeVisible()
  await panel.getByText('Page by page').click()
  const wide = await panel.evaluate((el) => [...el.querySelectorAll('.uod-step')].filter((x) => x.scrollWidth > x.clientWidth + 1 || x.getBoundingClientRect().right > window.innerWidth + 1).length)
  expect(wide).toBe(0)
  await panel.screenshot({ path: 'test-results/uod-phone.png' })
})
