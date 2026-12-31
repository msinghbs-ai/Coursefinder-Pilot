// Guards: CF-247 s2313 OpsAnswer-BuildIdentity (COORD-S1 release 502): the reader container signs its image code (16 hex characters), the platform confirms a reader build (12). Both callers of /ops-v1
// take an answer that names the confirmed build, or the image code recorded on that build's own confirmation, and nothing else. Here each caller meets an answer signed as the container signs it
// (server.ts passes the image code), which no earlier test did. Database half: supabase/tests/s2313_ops_answer_build_identity.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { buildSync } from 'esbuild'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const BUILD = 'aaaabbbbcccc', CODE = '0123456789abcdef', KEY = 'a-test-signing-key-of-forty-characters-0', EV = '11111111-1111-4111-8111-111111111111'
const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2313_'))}`, 'utf8')
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
const load = async (f) => { const o = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 's2313-')), 'm.mjs'); buildSync({ entryPoints: [f], bundle: true, format: 'esm', platform: 'neutral', outfile: o, logLevel: 'silent', external: ['npm:*', 'jsr:*'] }); return import(o) }
const env = (k) => ({ READER_BURST_URL: 'https://reader.example.invalid', READER_BURST_SIGNING_KEY: KEY })[k]

test('the container signs its image code, a form the confirmed build never has', () => {
  expect(fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')).toContain('runOp(body, { build: CODE_SHA,')
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('| sha256sum | cut -c1-16 > code.sha')
  expect(fs.readFileSync('.github/workflows/cloudflare-reader-deploy.yml', 'utf8')).toContain('READER_BUILD:${GITHUB_SHA:0:12}')
})

test('an answer is the confirmed build\'s by the build or by its recorded code; everything else is not', async () => {
  const { answerOfBuild: ok } = await load('supabase/functions/fee-schedule-etl/ops-verify.ts')
  expect([ok(BUILD, BUILD, null), ok(CODE, BUILD, CODE), ok(BUILD, BUILD, CODE)]).toEqual([true, true, true])
  for (const [a, b, c] of [[CODE, BUILD, null], [CODE, BUILD, undefined], [CODE, BUILD, ''], ['f'.repeat(16), BUILD, CODE], [undefined, BUILD, undefined], [null, BUILD, null], ['', '', ''], ['x', BUILD, 'x'], [CODE, '', CODE], [CODE.slice(0, 12), BUILD, CODE]]) expect(ok(a, b, c)).toBe(false)
})

test('the stored-reading caller: with the recorded code the answers of the real operation are stored; with none, or another, the run stops and stores nothing', async () => {
  const O = await loadOps(), { opsRead } = await load('supabase/functions/ondemand-reader-callback/ops-read.ts')
  const text = 'Intake T1 closes 3 May 2030', keys = { 'intakes.term_row_layout': ['row=Intake {term} closes {close}', 'term=T1', 'start=intake'], 'intakes.date_formats': ['FMDD FMMonth YYYY'],
    'all.month_names': ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'], 'all.month_abbreviations': ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'] }
  const due = { evidence_id: EV, text, field: 'intakes', op_version: 1, keys, input: { offering: 'o1', terms: ['T1'], year: 2030, start: '2030-06-01' }, ref: { kind: 'k', key: 'k1', registration: 'k1', copy: sha(text), rules: 'r1' } }
  const run = async (image_code, signs = CODE) => {
    const stored = []
    const rpc = async (fn, a) => { if (fn === 'svc_untether_op_requests_v1') return { data: { build: BUILD, image_code, due: 1, requests: [due] }, error: null }
      if (fn === 'svc_untether_op_answer_store_v1') { stored.push(a); return { data: { stored: true }, error: null } } return a.p_action === 'evidence_check' ? { data: { ok: true, passed: a.p_args.evidence_ids, refused: {} }, error: null } : { data: { ok: true, slot: 'reader-01', run_id: 'r' }, error: null } }
    const fetcher = async (_u, i) => { const a = await O.contract.sign(await O.ops.runOp(JSON.parse(i.body), { build: signs, maxBytes: 1 << 20, maxPages: 1 }), KEY); return { status: a.ok ? 200 : 422, json: async () => a } }
    return { ...(await opsRead({ rpc, body: { action: 'ops_read', operation: 'term_row_deadline', provider_id: EV }, env, fetcher })), stored }
  }
  const good = await run(CODE)
  expect(good.body).toMatchObject({ ok: true, build: BUILD, asked: 1, stored: 1, refused: {}, stopped: null }); expect(good.stored[0].p_answer.build).toBe(CODE)
  for (const r of [await run(null), await run(undefined), await run('f'.repeat(16)), await run(CODE, 'ddddeeeeffff')]) { expect(r.stored).toHaveLength(0); expect(r.body).toMatchObject({ ok: false, stopped: 'BUILD_NOT_CONFIRMED' }) }
})

test('the fee list caller: the same rule; the run ledger names the confirmed build, with the code beside it, so the writer\'s ledger check finds the read', async () => {
  const C = await load('cloudflare/reader-burst/container/ops/op-contract.ts'), F = await load('supabase/functions/fee-schedule-etl/ops-dispatch.ts')
  const run = async (image_code, signs = CODE) => {
    const calls = []
    const rpc = async (fn, a) => { calls.push([fn, a]); if (fn === 'svc_untether_read_route_v1') return { data: a.p_rule_set_version == null ? { candidate: true, route: 'old' } : { candidate: true, route: 'core', reader_build: BUILD, image_code }, error: null }
      if (fn === 'svc_reader_rule_v1') return { data: { value: null }, error: null }
      return { data: { ok: true, slot: 'reader-01', run_id: 'r1' }, error: null } }
    const fetcher = async (_u, i) => { const q = JSON.parse(i.body), cell = (id, col, t) => ({ id, page: 1, row: 1, col, start: 0, end: t.length, text: t })
      return new Response(JSON.stringify(await C.sign({ ok: true, op: q.op, op_version: q.op_version, evidence_sha256: q.evidence.sha256, rule_digest: q.rule_digest, build: signs, unbacked_values: [],
        request: { fingerprint: await C.requestFingerprint(q), job_id: q.job_id, item_id: q.item_id, evidence_id: q.evidence.evidence_id },
        result: { rows: [{ code: '000001A', title: 'Course A', amount: 31000, code_span: 'c0', span: 'a0' }], rejected: [], skipped: {} }, spans: [cell('c0', 0, '000001A'), cell('a0', 1, '$31,000')] }, KEY)), { status: 200 }) }
    const d = await F.feeDispatch({ rpc, schedule: 'list-key', reg: { fee_year: 2027, fee_period: 'year' }, providerCricos: 'P1', providerId: null, capture: { evidence_id: 'e1', storage_path: 's/x.pdf', content_hash: 'a'.repeat(64), kind: 'pdf' },
      bytes: new TextEncoder().encode('%PDF-1.4'), env, fetcher, by: 'spec' })
    return { d, record: calls.find((c) => c[1].p_action === 'record')[1].p_args.result }
  }
  const good = await run(CODE)
  expect(good.d).toMatchObject({ route: 'core', build: BUILD }); expect(good.d.refused).toBeUndefined(); expect(good.d.mapped.rows).toHaveLength(1)
  expect(good.record).toMatchObject({ build: BUILD, image_code: CODE, verdict: 'ok', rows: 1, request_id: good.d.request_id })
  for (const [c, s] of [[null, CODE], [undefined, CODE], ['f'.repeat(16), CODE], [CODE, 'ffffffffffff']]) { const r = await run(c, s); expect(r.d.refused).toBe('FEE_OPERATION_BUILD_MISMATCH'); expect(r.record).toMatchObject({ build: s, verdict: 'FEE_OPERATION_BUILD_MISMATCH' }) }
  expect((await run(CODE, BUILD)).record).toMatchObject({ build: BUILD, image_code: null, verdict: 'ok' })
})

test('the database: the code is empty until a person records it for the confirmed build, with the deploy run; the store checks it again; three functions change, in place', () => {
  expect(M).toContain("check (image_code is null or image_code ~ '^[0-9a-f]{16}$')"); expect(M).toContain('where c.superseded_at is null and c.build is not null'); expect(M).toContain("raise exception 's2313 read-back: a code is set by the migration'")
  expect(M).toContain("coalesce(security.reader_build_image_code_v1(), v_build)"); expect(M.match(/is not found exactly once/g)).toHaveLength(3); expect(M).not.toMatch(/\bdrop\b/i)
  expect(M).toContain('grant execute on function security.reader_build_image_code_v1() to service_role;'); expect(M).not.toContain('reader_build_image_code_set_v1(text, text, text, text) to service_role')
})
