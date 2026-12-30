// Guards: CF-247 s2317 FeeSchedule-RegisterOnCoreRead (COORD-S1 release 514 section 4): register_source of an exact stored copy asks the read pointer, as a dry run and an apply do. With a core
// pointer the signed answer's rows go to the registration, with no table block from today's parser; without one everything is as before, and a list only the container can read is still refused.
// The worker's own handler runs here on invented lists: the database, the storage and the reader container are stand-ins, the answer is signed as the container signs it.
// Database half: supabase/tests/s2317_fee_register_on_core_read.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { build, buildSync } from 'esbuild'

const F = 'supabase/functions/fee-schedule-etl/index.ts', W = fs.readFileSync(F, 'utf8')
const BUILD = 'aaaabbbbcccc', CODE = '0123456789abcdef', KEY = 'a-test-signing-key-of-forty-characters-0'
const BYTES = Buffer.from('%PDF-1.4 invented'), SHA = crypto.createHash('sha256').update(BYTES).digest('hex'), EV = '11111111-1111-4111-8111-111111111111', PATHN = 'layer2/x/list.pdf'
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 's2317-'))
let handler, C
test.beforeAll(async () => {
  const out = path.join(dir, 'w.mjs'), c = path.join(dir, 'c.mjs')
  buildSync({ entryPoints: ['cloudflare/reader-burst/container/ops/op-contract.ts'], bundle: true, format: 'esm', platform: 'neutral', outfile: c, logLevel: 'silent' }); C = await import(c)
  await build({ entryPoints: [F], bundle: true, format: 'esm', platform: 'neutral', outfile: out, logLevel: 'silent', plugins: [{ name: 'stand-ins', setup(b) {
    b.onResolve({ filter: /^(jsr|npm):/ }, (a) => ({ path: a.path, namespace: 's' }))
    b.onLoad({ filter: /.*/, namespace: 's' }, (a) => ({ loader: 'js', contents: a.path.includes('supabase-js') ? 'export const createClient = () => globalThis.__s2317.client'
      : a.path.includes('unpdf') ? 'export const getDocumentProxy = async () => globalThis.__s2317.pdf' : '' })) } }] })
  globalThis.Deno = { env: { get: (k) => ({ SUPABASE_URL: 'https://db.example.invalid', SUPABASE_SERVICE_ROLE_KEY: 'k', READER_BURST_URL: 'https://reader.example.invalid', READER_BURST_SIGNING_KEY: KEY })[k] }, serve: (h) => { handler = h } }
  await import(out)
})

const RULES = { schedule_amount_cell_patterns: ['^\\$[0-9]{1,3}(?:,[0-9]{3})+$'], schedule_amount_range: [1000, 90000] }
const PAGE = ['International tuition fees 2027 per year', 'Bachelor of Paper | 000001A | $11,000', 'Bachelor of Glass | 000002B | $12,000']  // what today's parser would read
const LIST = { url: 'https://uni.example.invalid/list.pdf', provider_cricos: '00000X', fee_year: 2027, fee_period: 'year', format: 'pdf', label: 'Invented list' }
const SIGNED = [['000001A', 21000], ['000002B', 22000]]  // what the container read: other amounts, so the two readers cannot be mistaken

async function run({ reg = {}, pointer = 'core', body = {}, signed = SIGNED, answerBuild = CODE, tie = null, registered = true } = {}) {
  const calls = [], list = { ...LIST, ...reg }
  let asked = 0
  const rpc = async (fn, a) => {
    calls.push([fn, a]); const ok = (data) => ({ data, error: null })
    if (fn === 'svc_pilot_consume_nonce') return ok(true)
    if (fn === 'svc_fee_schedule_registrations_v2') return ok({ invented_list: list })
    if (fn === 'svc_reader_rule_v1') return ok({ value: RULES[a.p_key] ?? null })
    if (fn === 'svc_fee_schedule_stored_capture_v1') return ok({ evidence_id: EV, storage_path: PATHN, content_hash: SHA, captured_at: '2026-01-01' })
    if (fn === 'svc_fee_schedule_rules_digest_v1') return ok({ digest: 'd' })
    if (fn === 'svc_untether_read_route_v1') return ok(pointer === 'none' ? { candidate: false } : a.p_rule_set_version == null ? { candidate: true, route: 'old' } : pointer === 'lapsed' ? { candidate: true, route: 'old', why: 'PROOF_CHANGED' } : { candidate: true, route: 'core', reader_build: BUILD, image_code: CODE })
    if (fn === 'svc_cloudflare_reader_v1') return ok({ ok: true, slot: 'reader-01', run_id: 'r1' })
    if (fn === 'svc_fee_schedule_own_code_rows_v1') return ok(tie)
    if (fn === 'svc_fee_schedule_source_register_v1') return ok({ registered, source_id: 's1' })
    return ok(null)
  }
  globalThis.__s2317 = { client: { rpc, storage: { from: () => ({ download: async () => ({ data: new Blob([BYTES]), error: null }) }) } },
    pdf: { numPages: 1, getPage: async () => ({ getTextContent: async () => ({ items: PAGE.flatMap((l, i) => l.split(' | ').map((str, x) => ({ str, transform: [1, 0, 0, 1, 40 + x * 200, 800 - i * 20] }))) }) }) } }
  const real = globalThis.fetch
  globalThis.fetch = async (_u, i) => {
    asked++; const q = JSON.parse(i.body), spans = signed.flatMap(([code, amount], r) => { const m = '$' + amount.toLocaleString('en-US'); return [[`c${r}`, 0, code], [`a${r}`, 1, m]].map(([id, col, t]) => ({ id, page: 1, row: r + 1, col, kind: 'cell', start: 0, end: t.length, text: t })) })
    const a = await C.sign({ ok: true, op: q.op, op_version: q.op_version, evidence_sha256: q.evidence.sha256, rule_digest: q.rule_digest, build: answerBuild, unbacked_values: [],
      request: { fingerprint: await C.requestFingerprint(q), job_id: q.job_id, item_id: q.item_id, evidence_id: q.evidence.evidence_id }, spans,
      result: { rows: signed.map(([code, amount], r) => ({ code, title: 'Course ' + r, amount, code_span: `c${r}`, span: `a${r}` })), rejected: [], skipped: {}, year_context: 'Invented heading 2027' } }, KEY)
    return new Response(JSON.stringify(a), { status: 200 })
  }
  try {
    const res = await handler(new Request('https://w.example.invalid', { method: 'POST', headers: { 'x-cf-run-nonce': 'n' },
      body: JSON.stringify({ mode: 'register_source', schedule: 'invented_list', retained_only: true, storage_path: PATHN, expected_sha256: SHA, ...body }) }))
    const sent = calls.filter((c) => c[0] === 'svc_fee_schedule_source_register_v1').map((c) => c[1])
    return { status: res.status, answer: await res.json(), sent, calls: calls.map((c) => c[0]), asked }
  } finally { globalThis.fetch = real }
}
const pairs = (rows) => rows.map((r) => [r.course_cricos, r.amount])

test('a list only the container reads, with its pointer: the signed rows are registered, whole, and the answer names the read', async () => {
  const r = await run({ reg: { amountByHeader: true, amountHeader: 'Fee' } })
  expect([r.status, r.answer.ok, r.asked, r.sent.length]).toEqual([200, true, 1, 1])
  expect(pairs(r.sent[0].p_rows)).toEqual(SIGNED); expect(r.sent[0]).toMatchObject({ p_schedule: 'invented_list', p_evidence: EV, p_sha256: SHA })
  for (const x of r.sent[0].p_rows) for (const k of ['raw', 'quote', 'table_block', 'table_block_proved']) expect(x).not.toHaveProperty(k)
  expect(r.answer.read_route).toMatchObject({ route: 'core', build: BUILD }); expect(r.answer.read_route.request_id).toMatch(/^[0-9a-f-]{36}$/); expect(r.answer.year_context).toBe('Invented heading 2027')
  expect(r.calls).not.toContain('svc_fee_schedule_apply_verified_v1'); expect(r.calls).not.toContain('svc_fee_schedule_dry_run_record_v1')
})

test('a list of named codes on a core read: only its codes, and no table block from today\'s parse', async () => {
  const r = await run({ reg: { amountByHeader: true, amountHeader: 'Fee', codes: ['000001A'] } })
  expect(r.status).toBe(200); expect(pairs(r.sent[0].p_rows)).toEqual([SIGNED[0]]); expect(r.sent[0].p_rows[0]).not.toHaveProperty('table_block_proved')
})

test('a list keyed by the university\'s own code: the rows the database tied are registered, the held ones are not', async () => {
  const r = await run({ reg: { rowCode: 'own_code', amountByHeader: true, amountHeader: 'Fee' }, signed: [['QQ11', 21000], ['QQ22', 22000]],
    tie: { rows: [{ course_cricos: '000001A', own_code: 'QQ11', title: 'Course 0', amount: 21000, quote: 'QQ11 | $21,000' }], held: [{ code: 'QQ22', reason: 'OWN_CODE_NOT_ON_A_COURSE_PAGE' }] } })
  expect(r.status).toBe(200); expect(r.sent[0].p_rows).toEqual([{ course_cricos: '000001A', own_code: 'QQ11', title: 'Course 0', amount: 21000 }])
})

test('with no pointer, or one that has lapsed: today\'s parser registers as before; a list it may not read is refused and nothing is sent', async () => {
  for (const pointer of ['none', 'lapsed']) {
    const old = await run({ pointer }); expect([old.status, old.asked]).toEqual([200, 0]); expect(pairs(old.sent[0].p_rows)).toEqual([['000001A', 11000], ['000002B', 12000]]); expect(old.answer.read_route.route).toBe('old')
    const scoped = await run({ pointer, reg: { codes: ['000001A'] } }); expect(scoped.sent[0].p_rows[0]).toMatchObject({ amount: 11000, table_block: PAGE[0], table_block_proved: true })
    const only = await run({ pointer, reg: { amountByHeader: true, amountHeader: 'Fee' } }); expect([only.status, only.answer.reason, only.sent.length]).toEqual([422, 'FEE_SCHEDULE_OPERATION_ONLY', 0])
  }
})

test('refused, nothing registered: an answer of another build; named codes in the request; not an exact stored copy', async () => {
  const other = await run({ reg: { amountByHeader: true }, answerBuild: 'ffffffffffffffff' })
  expect([other.status, other.answer.reason, other.answer.operation.refusal, other.sent.length]).toEqual([422, 'FEE_OPERATION_REFUSED', 'FEE_OPERATION_BUILD_MISMATCH', 0])
  const codes = await run({ body: { codes: ['000001A'] } }); expect([codes.answer.ok === true, codes.sent.length, codes.asked]).toEqual([false, 0, 0])
  const loose = await run({ reg: { amountByHeader: true }, body: { retained_only: false } }); expect([loose.status, loose.answer.reason, loose.sent.length, loose.asked]).toEqual([422, 'FEE_SCHEDULE_OPERATION_ONLY', 0, 0])
  const no = await run({ reg: { amountByHeader: true }, registered: false }); expect([no.status, no.answer.ok]).toEqual([409, false])
})

test('one condition, one line of provenance; a preview overlay never reaches the pointer', () => {
  expect(W.match(/\(mode === "dry_run" \|\| mode === "apply" \|\| registerSource\) && reg\[/g)).toHaveLength(1); expect(W).toContain('if (retainedOnly && capture && !overlayMode && (')
  expect(W.match(/const prov = core \|\| split \|\| groupMode \? null/g)).toHaveLength(1)
  expect(Number(W.match(/const VERSION = "fee-schedule-etl-v0\.9\.(\d+)"/)?.[1])).toBeGreaterThanOrEqual(43)
})
