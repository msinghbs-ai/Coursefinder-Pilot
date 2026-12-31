// Guards: CF-247 s2346 FeeList-ChangedCopyQualify (COORD-S1 release 582 section 3): a changed copy of a list switched to the reader container is read by the container as a trial, under the
// switch's own registration, rules and build, and taken only when the one check of the database passes it. Today's parser never reads it; with the update cycle off it stays held.
// The worker's own handler runs here on an invented list: the database, the storage and the reader container are stand-ins, the answer is signed as the container signs it.
// Database half: supabase/tests/s2346_fee_list_changed_copy_qualify.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { build, buildSync } from 'esbuild'

const F = 'supabase/functions/fee-schedule-etl/index.ts', DISPATCH = 'supabase/functions/fee-schedule-etl/ops-dispatch.ts', W = fs.readFileSync(F, 'utf8')
const MIG = fs.readFileSync('supabase/migrations/20261217230883_cf247_s2346_fee_list_changed_copy_qualify.sql', 'utf8')
const BUILD = 'aaaabbbbcccc', CODE = '0123456789abcdef', KEY = 'a-test-signing-key-of-forty-characters-0', OWN = 'b'.repeat(64), EV = '11111111-1111-4111-8111-111111111111', PATHN = 'layer2/x/list.pdf'
const BYTES = Buffer.from('%PDF-1.4 the changed list'), SHA = crypto.createHash('sha256').update(BYTES).digest('hex')
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 's2346-'))
let handler, C, M, REG, RULESET
const RULES = { schedule_amount_cell_patterns: ['^\\$[0-9]{1,3}(?:,[0-9]{3})+$'], schedule_amount_range: [1000, 90000] }
const LIST = { url: 'https://uni.example.invalid/list.pdf', provider_cricos: '00000X', fee_year: 2027, fee_period: 'year', format: 'pdf', label: 'Invented list' }
const PAGE = ['International tuition fees 2027 per year', 'Bachelor of Paper | 000001A | $11,000', 'Bachelor of Glass | 000002B | $12,000']  // what today's parser would read
const SIGNED = [['000001A', 21000], ['000002B', 22000]]  // what the container read
test.beforeAll(async () => {
  const out = path.join(dir, 'w.mjs'), c = path.join(dir, 'c.mjs'), d = path.join(dir, 'd.mjs')
  buildSync({ entryPoints: ['cloudflare/reader-burst/container/ops/op-contract.ts'], bundle: true, format: 'esm', platform: 'neutral', outfile: c, logLevel: 'silent' }); C = await import(c)
  buildSync({ entryPoints: [DISPATCH], bundle: true, format: 'esm', platform: 'neutral', outfile: d, logLevel: 'silent' }); M = await import(d)
  await build({ entryPoints: [F], bundle: true, format: 'esm', platform: 'neutral', outfile: out, logLevel: 'silent', plugins: [{ name: 'stand-ins', setup(b) {
    b.onResolve({ filter: /^(jsr|npm):/ }, (a) => ({ path: a.path, namespace: 's' }))
    b.onLoad({ filter: /.*/, namespace: 's' }, (a) => ({ loader: 'js', contents: a.path.includes('supabase-js') ? 'export const createClient = () => globalThis.__s2346.client'
      : a.path.includes('unpdf') ? 'export const getDocumentProxy = async () => globalThis.__s2346.pdf' : '' })) } }] })
  globalThis.Deno = { env: { get: (k) => ({ SUPABASE_URL: 'https://db.example.invalid', SUPABASE_SERVICE_ROLE_KEY: 'k', READER_BURST_URL: 'https://reader.example.invalid', READER_BURST_SIGNING_KEY: KEY })[k] }, serve: (h) => { handler = h } }
  await import(out)
  REG = await M.registrationDigest(LIST)
  RULESET = await M.ruleDigestOf(Object.fromEntries(M.FEE_OP_KEYS.filter((k) => RULES[k.split('.').slice(1).join('.')]).map((k) => [k, RULES[k.split('.').slice(1).join('.')]])))
})

async function run(body, { trialAnswer, cycle = false, take = { passed: true, taken: true, cutover: 9 }, answerBuild = CODE, changed = true } = {}) {
  const calls = []
  let asked = 0
  const rpc = async (fn, a) => {
    calls.push([fn, a]); const ok = (data) => ({ data, error: null })
    if (fn === 'svc_pilot_consume_nonce') return ok(true)
    if (fn === 'svc_fee_schedule_registrations_v2') return ok({ invented_list: LIST })
    if (fn === 'svc_reader_rule_v1') return ok({ value: RULES[a.p_key] ?? null })
    if (fn === 'svc_fee_schedule_stored_capture_v1') return ok({ evidence_id: EV, storage_path: PATHN, content_hash: SHA, captured_at: '2026-01-01' })
    if (fn === 'svc_fee_schedule_rules_digest_v1') return ok({ digest: 'd' })
    if (fn === 'svc_untether_read_route_v1') return ok(changed ? { candidate: true, route: 'old', why: 'COPY_CHANGED', copy_changed: true, switched_copy: OWN } : { candidate: true, route: 'old', why: 'PROOF_CHANGED' })
    if (fn === 'svc_fee_list_copy_trial_v1') return ok(trialAnswer ?? { ok: true, build: BUILD, image_code: CODE, registration: REG, rule_set_version: RULESET, cycle_on: cycle })
    if (fn === 'svc_fee_list_copy_take_v1') return ok(a.p_take ? take : { ...take, taken: false })
    if (fn === 'svc_cloudflare_reader_v1') return ok({ ok: true, slot: 'reader-01', run_id: 'r1' })
    if (fn === 'svc_fee_schedule_preview') return ok({ rows: a.p_rows.length, bound: a.p_rows.length })
    return ok(null)
  }
  globalThis.__s2346 = { client: { rpc, storage: { from: () => ({ download: async () => ({ data: new Blob([BYTES]), error: null }) }) } },
    pdf: { numPages: 1, getPage: async () => ({ getTextContent: async () => ({ items: PAGE.flatMap((l, i) => l.split(' | ').map((str, x) => ({ str, transform: [1, 0, 0, 1, 40 + x * 200, 800 - i * 20] }))) }) }) } }
  const real = globalThis.fetch
  globalThis.fetch = async (_u, i) => {
    asked++; const q = JSON.parse(i.body), spans = SIGNED.flatMap(([code, amount], r) => { const m = '$' + amount.toLocaleString('en-US'); return [[`c${r}`, 0, code], [`a${r}`, 1, m]].map(([id, col, t]) => ({ id, page: 1, row: r + 1, col, kind: 'cell', start: 0, end: t.length, text: t })) })
    const a = await C.sign({ ok: true, op: q.op, op_version: q.op_version, evidence_sha256: q.evidence.sha256, rule_digest: q.rule_digest, build: answerBuild, unbacked_values: [],
      request: { fingerprint: await C.requestFingerprint(q), job_id: q.job_id, item_id: q.item_id, evidence_id: q.evidence.evidence_id }, spans,
      result: { rows: SIGNED.map(([code, amount], r) => ({ code, title: 'Course ' + r, amount, code_span: `c${r}`, span: `a${r}` })), rejected: [], skipped: {}, year_context: 'International tuition fees 2027' } }, KEY)
    return new Response(JSON.stringify(a), { status: 200 })
  }
  try {
    const res = await handler(new Request('https://w.example.invalid', { method: 'POST', headers: { 'x-cf-run-nonce': 'n' },
      body: JSON.stringify({ schedule: 'invented_list', retained_only: true, storage_path: PATHN, expected_sha256: SHA, ...body }) }))
    return { status: res.status, answer: await res.json(), asked, calls: calls.map((c) => c[0]), took: calls.filter((c) => c[0] === 'svc_fee_list_copy_take_v1').map((c) => c[1]), previewed: calls.filter((c) => c[0] === 'svc_fee_schedule_preview').map((c) => c[1]) }
  } finally { globalThis.fetch = real }
}
const WRITERS = /source_register|apply|dry_run_record|enqueue/

test('asked for by name: the container reads the copy, the database compares its signed rows, and nothing is taken unless take is true', async () => {
  for (const take of [undefined, false, 'true', true]) {
    const r = await run({ mode: 'qualify_copy', take })
    expect([r.status, r.answer.ok, r.asked, r.took.length, r.took[0].p_take]).toEqual([200, true, 1, 1, take === true])
    expect(r.took[0]).toMatchObject({ p_schedule: 'invented_list', p_evidence: EV, p_sha256: SHA, p_year_context: 'International tuition fees 2027', p_read: { build: BUILD, rule_digest: RULESET, registration: REG, rows: 2 } })
    expect(r.took[0].p_rows.map((x) => [x.course_cricos, x.amount, x.quote])).toEqual([['000001A', 21000, '000001A | $21,000'], ['000002B', 22000, '000002B | $22,000']])
    expect(r.calls.filter((c) => WRITERS.test(c))).toEqual([])
  }
  const no = await run({ mode: 'qualify_copy', take: true }, { take: { passed: false, taken: false, why: ['AMOUNT_MOVED_TOO_FAR'] } })
  expect([no.status, no.answer.ok, no.answer.reason, no.answer.held, no.answer.trial.why]).toEqual([409, false, 'FEE_SCHEDULE_COPY_CHANGED', true, ['AMOUNT_MOVED_TOO_FAR']])
})

test('a dry run that meets a changed copy: with the cycle off it stays held and the container is not asked; with it on, a copy that is taken is previewed with the same signed rows', async () => {
  const off = await run({ mode: 'dry_run' })
  expect([off.status, off.answer.reason, off.answer.trial.reason, off.asked, off.took.length]).toEqual([409, 'FEE_SCHEDULE_COPY_CHANGED', 'UPDATE_CYCLE_OFF', 0, 0])
  const on = await run({ mode: 'dry_run' }, { cycle: true })
  expect([on.status, on.answer.ok, on.asked, on.took[0].p_take]).toEqual([200, true, 1, true]); expect(on.answer.read_route.route).toBe('core')
  expect(on.previewed[0].p_rows.map((x) => [x.course_cricos, x.amount])).toEqual(SIGNED)
  const held = await run({ mode: 'dry_run' }, { cycle: true, take: { passed: false, taken: false, why: ['COURSES_MISSING_FROM_COPY'] } })
  expect([held.status, held.answer.reason, held.previewed.length]).toEqual([409, 'FEE_SCHEDULE_COPY_CHANGED', 0])
})

test('a registration or an apply never starts a trial, also with the cycle on; nor does a dry run of named codes', async () => {
  for (const body of [{ mode: 'register_source' }, { mode: 'apply' }, { mode: 'dry_run', codes: ['000001A'] }]) {
    const r = await run(body, { cycle: true })
    expect([body.mode, r.status, r.answer.reason, r.asked, r.took.length, r.calls.filter((c) => WRITERS.test(c)).length]).toEqual([body.mode, 409, 'FEE_SCHEDULE_COPY_CHANGED', 0, 0, 0])
  }
})

test('refused by name, nothing taken: the database allows no trial; another registration or other rules; an answer of another build; an unchanged copy; not one stored copy', async () => {
  const cases = [[{ trialAnswer: { ok: false, reason: 'A_NEWER_COPY_IS_STORED' } }, 'A_NEWER_COPY_IS_STORED', 0], [{ trialAnswer: { ok: true, build: BUILD, image_code: CODE, registration: 'c'.repeat(64), rule_set_version: 'd'.repeat(64) } }, 'TRIAL_REGISTRATION_CHANGED', 0],
    [{ trialAnswer: { ok: true, build: BUILD, image_code: CODE, registration: REG, rule_set_version: 'd'.repeat(64) } }, 'TRIAL_RULES_CHANGED', 0], [{ answerBuild: 'ffffffffffffffff' }, 'FEE_OPERATION_BUILD_MISMATCH', 1]]
  for (const [o, why, asked] of cases) { const r = await run({ mode: 'qualify_copy', take: true }, o); expect([why, r.status, r.answer.reason, r.answer.trial.reason, r.asked, r.took.length]).toEqual([why, 409, 'FEE_SCHEDULE_COPY_CHANGED', why, asked, 0]) }
  const same = await run({ mode: 'qualify_copy', take: true }, { changed: false }); expect([same.status, same.answer.reason, same.took.length, same.asked]).toEqual([409, 'FEE_SCHEDULE_COPY_NOT_CHANGED', 0, 0])
  for (const body of [{ retained_only: false }, { codes: ['000001A'] }]) { const r = await run({ mode: 'qualify_copy', take: true, ...body }); expect([r.answer.ok === true, r.took.length, r.asked]).toEqual([false, 0, 0]) }
})

test('the migration: every check has its name, the switch goes through the one governed route, no fee is written and nothing is open', () => {
  for (const why of ['READ_UNDER_ANOTHER_PROOF', 'READ_NOT_ON_LEDGER', 'YEAR_FEE_OR_AUDIENCE_NOT_PRINTED', 'ROW_NOT_BOUND_BY_CODE', 'COURSES_MISSING_FROM_COPY', 'AMOUNT_MOVED_TOO_FAR', 'MOST_AMOUNTS_CHANGED', 'NOTHING_LIVE_TO_COMPARE', 'COPY_TAKEN_BACK_BEFORE', 'A_NEWER_COPY_IS_STORED']) expect(MIG).toContain(`'${why}'`)
  const body = MIG.replace(/--.*$/gm, '')
  expect(body).not.toMatch(/\b(drop|delete|truncate)\b/i); expect(body).not.toMatch(/(update|insert into)\s+(catalogue|pipeline\.untether_read_pointers|cron)/i); expect(MIG).not.toMatch(/https?:\/\//)
  expect(body.match(/insert into [a-z_.]+/g)).toEqual(['insert into pipeline.platform_toolset_settings', 'insert into pipeline.admin_control_events', 'insert into pipeline.component_register']); expect(body.match(/untether_cutover_switch_v1\(jsonb_build_object/g)).toHaveLength(1)
  expect(MIG).toContain("security.pipeline_num_v1('cycle.fee_change_max_percent', 25)"); expect(MIG).toContain("greatest(0.95, security.pipeline_num_v1('mapping.activate_min_agree', 0.95))")
  expect(MIG).toContain("security.pipeline_num_v1('cycle.fee_changed_max_share', 0.5)"); expect(MIG).toMatch(/'cycle\.fee_changed_max_share', '[^']+',[\s\S]*?'number', '0\.5'::jsonb, 0, 1, 'share'/)
  expect(MIG.match(/from public, anon, authenticated;/g)).toHaveLength(1); expect(Number(W.match(/const VERSION = "fee-schedule-etl-v0\.9\.(\d+)"/)?.[1])).toBeGreaterThanOrEqual(46)
})
