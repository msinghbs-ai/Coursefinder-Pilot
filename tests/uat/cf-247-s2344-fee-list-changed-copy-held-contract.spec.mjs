// Guards: CF-247 s2344 FeeList-ChangedCopyHeld (COORD-S1 release 582 section 3): a list switched to the reader container is switched for one stored copy. Other bytes of that list are held by
// name before any row is read, in every mode that reads rows; today's parser never reads them, and nothing is registered or written.
// The worker's own handler runs here on an invented list: the database, the storage and the reader container are stand-ins. Database half: supabase/tests/s2344_fee_list_changed_copy_held.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { build } from 'esbuild'

const F = 'supabase/functions/fee-schedule-etl/index.ts', W = fs.readFileSync(F, 'utf8'), D = fs.readFileSync('supabase/functions/fee-schedule-etl/ops-dispatch.ts', 'utf8')
const MIG = fs.readFileSync('supabase/migrations/20261217230882_cf247_s2344_fee_list_changed_copy_held.sql', 'utf8')
const BYTES = Buffer.from('%PDF-1.4 the changed list'), SHA = crypto.createHash('sha256').update(BYTES).digest('hex'), OWN = 'b'.repeat(64), EV = '11111111-1111-4111-8111-111111111111', PATHN = 'layer2/x/list.pdf'
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 's2344-'))
let handler, M
test.beforeAll(async () => {
  const out = path.join(dir, 'w.mjs'), d = path.join(dir, 'd.mjs')
  const plugins = [{ name: 'stand-ins', setup(b) {
    b.onResolve({ filter: /^(jsr|npm):/ }, (a) => ({ path: a.path, namespace: 's' }))
    b.onLoad({ filter: /.*/, namespace: 's' }, (a) => ({ loader: 'js', contents: a.path.includes('supabase-js') ? 'export const createClient = () => globalThis.__s2344.client'
      : a.path.includes('unpdf') ? 'export const getDocumentProxy = async () => { globalThis.__s2344.parsed++; return globalThis.__s2344.pdf }' : '' })) } }]
  await build({ entryPoints: ['supabase/functions/fee-schedule-etl/ops-dispatch.ts'], bundle: true, format: 'esm', platform: 'neutral', outfile: d, logLevel: 'silent', plugins }); M = await import(d)
  await build({ entryPoints: [F], bundle: true, format: 'esm', platform: 'neutral', outfile: out, logLevel: 'silent', plugins })
  globalThis.Deno = { env: { get: (k) => ({ SUPABASE_URL: 'https://db.example.invalid', SUPABASE_SERVICE_ROLE_KEY: 'k' })[k] }, serve: (h) => { handler = h } }
  await import(out)
})

const PAGE = ['International tuition fees 2027 per year', 'Bachelor of Paper | 000001A | $11,000', 'Bachelor of Glass | 000002B | $12,000']
const LIST = { url: 'https://uni.example.invalid/list.pdf', provider_cricos: '00000X', fee_year: 2027, fee_period: 'year', format: 'pdf', label: 'Invented list' }
// the database's answer: a switched list, asked about a copy (s2344), or one that was never switched
const answerOf = (switched, a) => !switched ? { candidate: false, route: 'old', why: 'NO_CORE_POINTER' } : a.p_copy_digest && a.p_copy_digest !== switched
  ? { candidate: true, route: 'old', why: 'COPY_CHANGED', copy_changed: true, switched_copy: switched } : { candidate: true, route: 'old', why: 'PROOF_CHANGED' }
async function run(body, { switched = OWN, routeError = null } = {}) {
  const calls = []
  const rpc = async (fn, a) => {
    calls.push([fn, a]); const ok = (data) => ({ data, error: null })
    if (fn === 'svc_pilot_consume_nonce') return ok(true)
    if (fn === 'svc_fee_schedule_registrations_v2') return ok({ invented_list: LIST })
    if (fn === 'svc_reader_rule_v1') return ok({ value: { schedule_amount_cell_patterns: ['^\\$[0-9]{1,3}(?:,[0-9]{3})+$'], schedule_amount_range: [1000, 90000] }[a.p_key] ?? null })
    if (fn === 'svc_fee_schedule_stored_capture_v1') return ok({ evidence_id: EV, storage_path: PATHN, content_hash: SHA, captured_at: '2026-01-01' })
    if (fn === 'svc_fee_schedule_rules_digest_v1') return ok({ digest: 'd' })
    if (fn === 'svc_untether_read_route_v1') return routeError ? { data: null, error: { message: routeError } } : ok(answerOf(switched, a))
    if (fn === 'svc_fee_schedule_source_register_v1') return ok({ registered: true, source_id: 's1' })
    return ok(null)
  }
  globalThis.__s2344 = { parsed: 0, client: { rpc, storage: { from: () => ({ download: async () => ({ data: new Blob([BYTES]), error: null }) }) } },
    pdf: { numPages: 1, getPage: async () => ({ getTextContent: async () => ({ items: PAGE.flatMap((l, i) => l.split(' | ').map((str, x) => ({ str, transform: [1, 0, 0, 1, 40 + x * 200, 800 - i * 20] }))) }) }) } }
  const res = await handler(new Request('https://w.example.invalid', { method: 'POST', headers: { 'x-cf-run-nonce': 'n' },
    body: JSON.stringify({ schedule: 'invented_list', retained_only: true, storage_path: PATHN, expected_sha256: SHA, ...body }) }))
  return { status: res.status, answer: await res.json(), calls: calls.map((c) => c[0]), parsed: globalThis.__s2344.parsed }
}
const WRITERS = /source_register|apply|dry_run_record|preview|enqueue|own_code_rows|cloudflare_reader/

test('a changed copy of a switched list: held by name in the preview, the registration and the apply; no row is read and no writer is called', async () => {
  for (const mode of ['dry_run', 'register_source', 'apply']) {
    const r = await run({ mode })
    expect([mode, r.status, r.answer.ok, r.answer.reason, r.answer.held]).toEqual([mode, 409, false, 'FEE_SCHEDULE_COPY_CHANGED', true])
    expect(r.answer).toMatchObject({ mode, schedule: 'invented_list', sha256: SHA, switched_copy: OWN, evidence_id: EV })
    expect([mode, r.parsed, r.calls.filter((c) => WRITERS.test(c))]).toEqual([mode, 0, []])
  }
})

test('the switch\'s own copy, and a list that is not switched, go on as before', async () => {
  for (const switched of [SHA, null]) {
    const r = await run({ mode: 'register_source' }, { switched })
    expect([r.status, r.answer.ok, r.parsed, r.calls.filter((c) => c === 'svc_fee_schedule_source_register_v1').length]).toEqual([200, true, 1, 1])
  }
})

test('a route that cannot be read stops the work: it is never "not changed"', async () => {
  const r = await run({ mode: 'register_source' }, { routeError: 'boom' })
  expect(r.answer.ok).not.toBe(true); expect(JSON.stringify(r.answer)).toContain('untether read route: boom')
  expect([r.parsed, r.calls.filter((c) => WRITERS.test(c))]).toEqual([0, []])
  await expect(M.changedCopyHeld(async () => ({ data: {}, error: null }), 'x', 'not a digest')).rejects.toThrow(/no SHA-256/)
})

test('the dispatcher itself never answers "old" for a changed copy, also when the switch moves between its two questions', async () => {
  const d = (answers) => M.feeDispatch({ rpc: async (fn) => ({ data: fn === 'svc_untether_read_route_v1' ? answers.shift() : { value: null }, error: null }), schedule: 'l', reg: { fee_year: 2027 }, providerCricos: 'P', providerId: null,
    capture: { evidence_id: 'e', storage_path: 's', content_hash: SHA, kind: 'pdf' }, bytes: BYTES, env: () => undefined, by: 'spec' })
  const moved = { candidate: true, route: 'old', why: 'COPY_CHANGED', copy_changed: true, switched_copy: OWN }, lapsed = { candidate: true, route: 'old', why: 'PROOF_CHANGED' }
  expect(await d([moved])).toEqual({ route: 'core', refused: 'FEE_SCHEDULE_COPY_CHANGED' })
  expect(await d([lapsed, moved])).toEqual({ route: 'core', refused: 'FEE_SCHEDULE_COPY_CHANGED' })
  expect(await d([lapsed, lapsed])).toEqual({ route: 'old', why: 'PROOF_CHANGED' })  // the same copy under another registration, rules or build: as before
})

test('one check, before the parse, for every mode of the block; a capture still stores the changed copy', () => {
  const at = W.indexOf('await changedCopyHeld('); expect(W.split('await changedCopyHeld(')).toHaveLength(2)
  expect(at).toBeGreaterThan(W.indexOf('if (mode === "dry_run" || mode === "apply" || mode === "register_source" || mode === "preview_overlay") {'))
  expect(at).toBeLessThan(W.indexOf('const d: any = isMd ?')); expect(at).toBeGreaterThan(W.indexOf('if (mode === "capture") {'))
  expect(W.slice(at - 140, at)).toContain('if (reg[t(body.schedule)]) {'); expect(W.slice(W.indexOf('if (mode === "capture") {'), W.indexOf('if (mode === "dry_run" || mode === "apply"'))).not.toContain('changedCopyHeld')
  expect(D).toContain('export const COPY_CHANGED = "FEE_SCHEDULE_COPY_CHANGED";'); expect(Number(W.match(/const VERSION = "fee-schedule-etl-v0\.9\.(\d+)"/)?.[1])).toBeGreaterThanOrEqual(45)
})

test('the migration: the copy is compared first; each caller keeps the reason; nothing else is touched', () => {
  const fn = MIG.slice(MIG.indexOf('create or replace function public.svc_untether_read_route_v1('), MIG.indexOf('do $edit$'))
  expect(fn.indexOf("'COPY_CHANGED'")).toBeGreaterThan(0); expect(fn.indexOf("'COPY_CHANGED'")).toBeLessThan(fn.indexOf("'NO_CONFIRMED_READER_BUILD'")); expect(fn).toContain('p_copy_digest is not null and v_copy is distinct from lower(p_copy_digest)')
  expect(MIG.match(/create or replace function/g)).toHaveLength(1); expect(MIG).toContain('is not found exactly once in %')
  const body = MIG.replace(/^\s*--.*$/gm, '')
  expect(body).not.toMatch(/\b(drop|delete|truncate|insert into|cron\.(schedule|alter_job|unschedule))\b/i); expect(MIG).not.toMatch(/https?:\/\//)
})
