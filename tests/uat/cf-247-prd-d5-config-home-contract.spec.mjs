// Guards: v7.2 PR-D D5 (Platform Admin 9 Dec 2026 17:45, PR-D approved by name; Rule 0 item 2: university, course and field settings are rows, never code): the new Admin has one home for configuration (Universities & mappings, Rules, Sources & editions, Routes & builds, Jobs, Workflow & automations, Layer 4 inbox); Rules reads every reader rule live and the Platform Admin changes one with a reason through public.admin_reader_rule_set_v1; a screen goes live only when its read is live
import { expect, test } from '@playwright/test'
import fs from 'node:fs'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'
import { SCREENS, SECTIONS } from '../../admin/src/lib/screens.js'
import { controlById, controlVisible } from '../../admin/src/lib/controls.js'
import { editorFor, toDraft, fromDraft, valueText, groupRules, fieldTitle } from '../../admin/src/lib/rulesView.js'

const read = (p) => fs.readFileSync(p, 'utf8')
const M = read('supabase/migrations/20261214040400_cf247_prd_d5_admin_reader_rule_set.sql')

test('one home: the Configuration section holds its page and the seven homes, in order; placeholders stay until their read is live', () => {
  expect(SECTIONS).toContain('Configuration')
  expect(SCREENS.filter((s) => s.section === 'Configuration').map((s) => s.id)).toEqual(['configuration', 'mappings', 'rules', 'sources', 'routes', 'jobs', 'workflow', 'layer4'])
  expect(SCREENS.find((s) => s.id === 'rules')).toMatchObject({ state: 'built', reads: ['admin_reader_rules_v1'], path: '/rules' })
  expect(SCREENS.find((s) => s.id === 'configuration')).toMatchObject({ state: 'built', path: '/configuration' })
  for (const id of ['sources', 'routes']) expect(SCREENS.find((s) => s.id === id).state, id).not.toBe('built')  // no read is live yet
  const shell = read('admin/src/screens/Shell.jsx')
  expect(shell).toContain('configuration: Configuration, rules: Rules')
  expect(shell).not.toMatch(/\bsources: |\broutes: /)
})

test('the rule editor: kinds from the database, values checked in plain words before the server checks them again', () => {
  expect(editorFor('enum')).toBe('choice'); expect(editorFor('regex_list')).toBe('lines'); expect(editorFor('number_pair')).toBe('pair'); expect(editorFor('campus_map')).toBe('json')
  expect(toDraft('text_list', ['IELTS', 'PTE'])).toBe('IELTS\nPTE')
  expect(fromDraft({ kind: 'text_list', min_items: 1 }, 'IELTS\n\n PTE ')).toEqual({ value: ['IELTS', 'PTE'] })
  expect(fromDraft({ kind: 'enum_list', allowed: ['quote', 'url_path'], min_items: 1 }, 'quote\nheading').error).toContain('Not an allowed value: heading')
  expect(fromDraft({ kind: 'enum', allowed: ['hold', 'supersede_if_differs'] }, 'hold')).toEqual({ value: 'hold' })
  expect(fromDraft({ kind: 'number_pair' }, ['9', '4']).error).toContain('must not be above')
  expect(fromDraft({ kind: 'number_pair' }, ['4', '9'])).toEqual({ value: [4, 9] })
  expect(fromDraft({ kind: 'campus_map' }, '{"a": "b"}')).toEqual({ value: { a: 'b' } })
  expect(valueText('number_pair', [4, 9])).toBe('4 to 9')
  expect(groupRules([{ field: 'fees', key: 'a' }, { field: 'english', key: 'b' }, { field: 'fees', key: 'c' }]).map((g) => [g.field, g.rules.length])).toEqual([['fees', 2], ['english', 1]])
  expect(fieldTitle('all')).toBe('Every field')
})

test('the write: a signed entry point that passes everything to security.reader_rule_set_v1, Platform Admin and a reason; the control is formalised', () => {
  expect(M).toContain('create or replace function public.admin_reader_rule_set_v1(p_scope text, p_provider uuid, p_field text, p_key text, p_value jsonb, p_reason text)')
  expect(M).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then")
  expect(M).toContain("raise exception 'INVALID_INPUT: a reason is required'")
  expect(M).toContain('return security.reader_rule_set_v1(p_scope, p_provider, p_field, p_key, p_value, btrim(p_reason));')
  expect(M).toContain('revoke all on function public.admin_reader_rule_set_v1(text, uuid, text, text, jsonb, text) from public, anon;')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|insert|update)\b/im)  // no rule row is written by the migration (Rule 0)
  expect(controlById('rules.set')).toMatchObject({ screen: 'rules', drives: { name: 'security.reader_rule_set_v1' }, via: { rpc: 'admin_reader_rule_set_v1' }, minRank: 6 })
  expect(controlVisible('rules.set', { allowed: true, rank: 6 }, null)).toBe(true)
  expect(controlVisible('rules.set', { allowed: true, rank: 5 }, null)).toBe(false)
  expect(controlVisible('rules.set', { allowed: true, rank: 6 }, { 'security.reader_rule_set_v1': 'retiring' })).toBe(false)
})

const root = fileURLToPath(new URL('../../admin/', import.meta.url))
let server, base
test.beforeAll(async () => {
  server = await createServer({ root, logLevel: 'silent', define: { 'import.meta.env.VITE_SUPABASE_URL': JSON.stringify('https://example.supabase.co'), 'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY': JSON.stringify('sb_publishable_coursefinder_test') }, server: { host: '127.0.0.1', port: 0, hmr: false } })
  await server.listen()
  base = `http://127.0.0.1:${server.httpServer.address().port}`
})
test.afterAll(async () => { await server?.close() })

const RULES = { can_manage: true, rules: [
  { field: 'english', key: 'tests', label: 'English tests a quote may name', help: 'A reader quote must name one of these tests as a whole word.', kind: 'text_list', allowed: null, min_items: 1, unit: 'tests', used_by: 'english reader',
    global: { value: ['IELTS', 'PTE'], reason: 'set', set_at: '2026-12-08T01:00:00Z' }, providers: [] },
  { field: 'fees', key: 'on_filled', label: 'When the fee is already filled', help: 'hold or supersede_if_differs', kind: 'enum', allowed: ['hold', 'supersede_if_differs'], unit: 'choice', used_by: 'D74',
    global: { value: 'hold', reason: 'set', set_at: '2026-12-08T01:00:00Z' }, providers: [{ provider_id: 'p1', provider: 'Example University (synthetic)', value: 'supersede_if_differs', reason: 'own list', set_at: '2026-12-08T02:00:00Z' }] }] }

async function signIn(page, rank, responses) {
  const user = { id: '00000000-0000-0000-0000-000000000010', email: 'admin@example.test', aud: 'authenticated', role: 'authenticated', app_metadata: {}, user_metadata: {} }
  const session = { user, access_token: 'mock-token', refresh_token: 'mock-refresh', token_type: 'bearer', expires_in: 360000, expires_at: Math.floor(Date.now() / 1000) + 360000 }
  const calls = []
  await page.addInitScript((value) => localStorage.setItem('studysearch-admin-auth', JSON.stringify(value)), session)
  await page.route('https://example.supabase.co/**', (route) => {
    const path = new URL(route.request().url()).pathname
    if (path.startsWith('/auth/v1/')) return route.fulfill({ json: user })
    const name = path.split('/').at(-1)
    if (name === 'admin_read') return route.fulfill({ json: { authenticated: true, role_rank: rank, role: rank >= 6 ? 'platform_admin' : 'curator' } })
    let body = {}; try { body = route.request().postDataJSON() || {} } catch { body = {} }
    calls.push({ name, body })
    if (Object.hasOwn(responses, name)) return route.fulfill({ json: typeof responses[name] === 'function' ? responses[name](body) : responses[name] })
    return route.fulfill({ status: 404, json: { code: 'PGRST202', message: 'Could not find the function' } })
  })
  return calls
}

test('mocked browser: the Configuration page lists each home with whether it is live', async ({ page }) => {
  await signIn(page, 6, {})
  await page.goto(`${base}/#/configuration`)
  const homes = page.locator('[data-config-homes] [data-config-home]')
  await expect(homes).toHaveCount(7)
  await expect(page.locator('[data-config-home="rules"]')).toContainText('Live')
  await expect(page.locator('[data-config-home="routes"]')).toContainText('Planned')
  await expect(page.locator('[data-config-home="rules"] a')).toHaveAttribute('href', '#/rules')
})

test('mocked browser: the Platform Admin changes a rule for every university with a reason; the call carries the scope, key, value and reason', async ({ page }) => {
  const calls = await signIn(page, 6, { admin_reader_rules_v1: RULES, admin_reader_rule_set_v1: { ok: true } })
  await page.goto(`${base}/#/rules`)
  const row = page.locator('[data-rule="english.tests"]')
  await expect(row).toContainText('IELTS · PTE')
  await expect(page.locator('[data-rule="fees.on_filled"]')).toContainText('Example University (synthetic)')
  await row.locator('[data-rule-edit="global"]').click()
  const drawer = page.locator('[data-drawer="rule"]')
  await drawer.locator('[data-rule-input]').fill('IELTS\nPTE\nTOEFL')
  await expect(drawer.locator('[data-rule-save]')).toBeDisabled()  // no reason yet
  await drawer.locator('[data-rule-reason]').fill('TOEFL printed on the course pages')
  await drawer.locator('[data-rule-save]').click()
  await expect.poll(() => calls.find((c) => c.name === 'admin_reader_rule_set_v1')?.body).toEqual({ p_scope: 'global', p_provider: null, p_field: 'english', p_key: 'tests', p_value: ['IELTS', 'PTE', 'TOEFL'], p_reason: 'TOEFL printed on the course pages' })
})

test('mocked browser: a Curator reads the rules but has no Change control', async ({ page }) => {
  const calls = await signIn(page, 3, { admin_reader_rules_v1: { ...RULES, can_manage: false } })
  await page.goto(`${base}/#/rules`)
  await expect(page.locator('[data-rule="english.tests"]')).toContainText('IELTS · PTE')
  await expect(page.locator('[data-rule-edit]')).toHaveCount(0)
  expect(calls.some((c) => c.name === 'admin_reader_rule_set_v1')).toBe(false)
})
