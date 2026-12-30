// Guards: UNTETHER-01 phase 5 (Untether-Cutover step 3, s2264; COORD-S1 releases 320 §3, 321 §2, 430 §3): the term date reading takes the reader container's stored signed answer only where the read pointer says core for exactly that text, question, rule set and build; otherwise today's reading runs unchanged; storing or migrating switches nothing.
// The caller (ondemand-reader-callback/ops-read.ts) is run against the container's own operation code and contract; no network, no database. Database proof: supabase/tests/s2264_untether_step3_term_date_join.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { pathToFileURL } from 'node:url'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const sql = fs.readFileSync('tests/fixtures/migration-parts/reader_build_20261230/20261217230601_cf247_s2264_untether_step3_term_date_join.sql', 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')
const KEY = 'test-signing-key-'.padEnd(40, 'x'), BUILD = 'aaaabbbbcccc', PROVIDER = '11111111-1111-4111-8111-111111111111', EV = '22222222-2222-4222-8222-222222222222'
let O, opsRead
test.beforeAll(async () => {
  O = await loadOps()
  const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 's2264-')), 'ops-read.mjs')
  execFileSync(path.resolve('node_modules/.bin/esbuild'), ['supabase/functions/ondemand-reader-callback/ops-read.ts', '--bundle', '--format=esm', '--platform=neutral', `--outfile=${out}`], { stdio: 'pipe' })
  opsRead = (await import(pathToFileURL(out).href)).opsRead
})
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
const text = ['Section for students', 'Start table', 'Term A - 3 March 2031', 'Term B - 7 July 2031', 'Code label', 'XY123', 'Section end'].join('\n')
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']
const keys = { 'intakes.course_section_layout': ['open=Section for', 'close=Section end', 'identity=Code label', 'table=Start table', 'separator= - ', 'row_order=term_date', 'term=Term A', 'term=Term B'],
  'intakes.date_formats': ['FMDD FMMonth YYYY'], 'all.month_names': MONTHS, 'all.month_abbreviations': MONTHS.map((m) => m.slice(0, 3)) }
const due = (over = {}) => ({ evidence_id: EV, text, field: 'intakes', op_version: 1, keys, input: { offering: 'o1', code: 'XY123', terms: ['Term A'], start: '2031-03-03' }, ref: { kind: 'course_section_term', key: 'k1', registration: 'k1', copy: sha(text), rules: 'r1' }, ...over })
async function run(requests, { bend = (a) => a, build = BUILD, body = {} } = {}) {
  const stored = [], records = [], sent = []
  const rpc = async (fn, a) => {
    if (fn === 'svc_untether_op_requests_v1') return { data: { build: BUILD, due: requests.length, requests }, error: null }
    if (fn === 'svc_untether_op_answer_store_v1') { stored.push(a); return { data: { stored: true }, error: null } }
    if (a.p_action === 'record') records.push(a.p_args)
    if (a.p_action === 'evidence_check') return { data: { ok: true, passed: a.p_args.evidence_ids, refused: {} }, error: null }  // s2328: every copy passes the gate's test here
    return { data: { ok: true, slot: 'reader-01', run_id: 'run' }, error: null }
  }
  const fetcher = async (_u, i) => { sent.push(JSON.parse(i.body)); const a = bend(await O.contract.sign(await O.ops.runOp(JSON.parse(i.body), { build, maxBytes: 1 << 20, maxPages: 1 }), KEY)); return { status: a.ok ? 200 : 422, json: async () => a } }
  const r = await opsRead({ rpc, body: { action: 'ops_read', operation: 'term_date_join', provider_id: PROVIDER, ...body }, env: (k) => (k === 'READER_BURST_URL' ? 'https://gateway.invalid' : KEY), fetcher })
  return { ...r, stored, records, sent }
}

test('the caller stores a verified answer of the real operation, once for each due reading, under one gate run', async () => {
  const r = await run([due(), due({ input: { offering: 'o2', code: 'XY123', terms: ['Term B'], start: '2031-07-07' } })])
  expect(r.status).toBe(200)
  expect(r.body).toMatchObject({ ok: true, asked: 2, stored: 2, refused: {}, stopped: null })
  expect(r.stored[0].p_answer.result).toMatchObject({ hold: null, code: 'XY123', rows: [{ term: 'Term A', day: 3 }] })
  expect(r.records).toHaveLength(1)
  expect(JSON.stringify(r.body) + JSON.stringify(r.records)).not.toMatch(/Term A|signature|test-signing-key/)
})

test('nothing is stored from a changed answer, another build, a refusal or a text that is not the one named; a missing rule key stops the run', async () => {
  const changed = await run([due()], { bend: (a) => ({ ...a, result: { ...a.result, code: 'ZZ999' } }) })
  expect(changed.stored).toHaveLength(0)
  expect(changed.body.refused).toEqual({ 'UNVERIFIED:SIGNATURE': 1 })
  const other = await run([due(), due()], { build: 'ddddeeeeffff' })
  expect(other.stored).toHaveLength(0)
  expect(other.body).toMatchObject({ ok: false, stopped: 'BUILD_NOT_CONFIRMED', asked: 1 })
  const { 'all.month_names': _m, ...few } = keys
  const missing = await run([due({ keys: few }), due()])
  expect(missing.stored).toHaveLength(0)
  expect(missing.body).toMatchObject({ ok: false, stopped: 'RULE_KEY_MISSING', asked: 1 })
  expect((await run([due({ ref: { ...due().ref, copy: sha('other') } })])).body).toMatchObject({ asked: 0, stored: 0, refused: { TEXT_DIGEST_DIFFERS: 1 } })
  expect((await run([due()], { body: { url: 'x' } })).status).toBe(400)
})

test('the reading function: the core answer only with a core pointer, first; with those lines out it is the live definition; today\'s reading stays', () => {
  const fn = sql.match(/CREATE OR REPLACE FUNCTION security\.course_section_term_proof_v1\([\s\S]*?AS \$function\$([\s\S]*?)\$function\$/)[1]
  const live = fn.replace(/  v_core jsonb;  -- CF-247 s2264\n/, '').replace(/  -- CF-247 s2264 Untether-Cutover step 3[\s\S]*?\n  end if;\n/, '')
  expect(code.slice(code.indexOf('$pre$'), code.lastIndexOf('$pre$'))).toContain(md5(live))
  expect(code.slice(code.indexOf('$post$'))).toContain(md5(fn))
  expect(fn).toContain("p.operation = 'term_date_join' and p.route = 'core'")
  expect(fn).toContain('if v_core is not null then return v_core; end if;')
  expect(code).toMatch(/untether_read_route_v1\(p_operation, p_ref ->> 'kind', p_ref ->> 'key', p_ref ->> 'copy', p_ref ->> 'registration', p_ref ->> 'rules', b\.build\) = 'core'/)
})

test('it switches nothing, drops nothing, touches no consumer function and writes no catalogue value; the store and the entry points are closed to the browser roles', () => {
  expect(code).not.toMatch(/(insert\s+into|update|delete\s+from)\s+pipeline\.untether_read_pointers/i)
  expect(code).not.toMatch(/untether_cutover_switch_v1\s*\(/)
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+temp/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|\bapi\.|cron\.(schedule|unschedule|alter_job)|platform_toolset_settings/)
  expect(code).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(code).toMatch(/revoke all on table pipeline\.untether_op_answers from public, anon, authenticated/)
  expect(code).toMatch(/enable row level security/)
  expect(code.match(/raise exception 'service_role required'/g)).toHaveLength(2)
  expect(fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')).toMatch(/b\.action === "ops_read"/)
})
