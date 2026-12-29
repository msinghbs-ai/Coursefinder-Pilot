// Guards: UNTETHER-01 phase 5 (Untether-Cutover step 3, s2253; COORD-S1 releases 320 §3, 321 §2, 436 §1): a course's official link proof takes the reader container's stored signed answer only where the read pointer says core for exactly that copy, those facts and those rule keys; otherwise today's reading runs, and the two halves of the split proof are the live definition byte for byte; migrating switches nothing.
// The caller (ondemand-reader-callback/ops-read.ts) is run for this operation against the container's own operation code on a stored file; no network, no database. Database proof: supabase/tests/s2253_untether_step3_official_link.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { pathToFileURL } from 'node:url'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const dir = 'supabase/migrations/', file = (n) => fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes(n)), 'utf8')
const sql = file('_s2253_'), code = sql.replace(/^\s*--.*$/gm, '')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex'), sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
const bodyOf = (name) => sql.match(new RegExp(`create or replace function ${name.replace('.', '\\.')}\\([\\s\\S]*?as \\$function\\$([\\s\\S]*?)\\$function\\$`, 'i'))[1]
const KEY = 'test-signing-key-'.padEnd(40, 'x'), BUILD = 'aaaabbbbcccc', PROVIDER = '11111111-1111-4111-8111-111111111111', EV = '22222222-2222-4222-8222-222222222222'
const COURSE = '33333333-3333-4333-8333-333333333333', OTHER = '44444444-4444-4444-8444-444444444444', CODE = '0' + '12345A', CODE2 = '0' + '54321B'
const URL_ = 'https://www.example.invalid/courses/example-course'
const pageOf = (c, h = 'Example Course') => `<!doctype html><html><head><title>${h} | Example</title></head><body><main><h1>${h}</h1><p>CRICOS code: ${c}</p><p>Caf\u00e9 \u2013 words</p></main></body></html>`
const keys = { 'all.official_link_bases': ['cricos_code', 'exact_title'] }
const facts = (owners) => ({ kind: 'no_link', source_url: URL_, year: 2031, course: { id: COURSE, codes: [CODE], title: 'examplecourse' }, code_owners: owners, title_owners: { examplecourse: COURSE },
  identifiers: {}, code_pattern: null, hosts: ['example.invalid'], views: [], international_views: [], max_codes: 3, head_chars: 1500 })

let O, opsRead
test.beforeAll(async () => {
  O = await loadOps()
  const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 's2253-')), 'ops-read.mjs')
  execFileSync(path.resolve('node_modules/.bin/esbuild'), ['supabase/functions/ondemand-reader-callback/ops-read.ts', '--bundle', '--format=esm', '--platform=neutral', `--outfile=${out}`], { stdio: 'pipe' })
  opsRead = (await import(pathToFileURL(out).href)).opsRead
})
async function run(files, requests, readCopy = async (p) => { if (!(p in files)) throw Error('gone'); return new TextEncoder().encode(files[p]) }) {
  const stored = [], asked = []
  const rpc = async (fn, a) => fn === 'svc_untether_op_requests_v1' ? { data: { build: BUILD, due: requests.length, requests }, error: null }
    : fn === 'svc_untether_op_answer_store_v1' ? (stored.push(a), { data: { stored: true }, error: null }) : { data: { ok: true, slot: 'reader-01', run_id: 'run' }, error: null }
  const fetcher = async (_u, i) => { asked.push(JSON.parse(i.body)); const a = await O.contract.sign(await O.ops.runOp(JSON.parse(i.body), { build: BUILD, maxBytes: 1 << 20, maxPages: 1 }), KEY); return { status: 200, json: async () => a } }
  const r = await opsRead({ rpc, body: { action: 'ops_read', operation: 'official_link_identity', provider_id: PROVIDER }, env: (k) => (k === 'READER_BURST_URL' ? 'https://gateway.invalid' : KEY), fetcher, readCopy })
  return { r, stored, asked }
}
const due = (p, text, owners, copy) => ({ evidence_id: EV, text: null, copy_file: { path: p, content_type: 'text/html' }, field: 'all', op_version: 1, keys, input: facts(owners), ref: { kind: 'official_link', key: 'k', registration: 'r', copy: copy ?? sha(text), rules: 'x' } })

test('the caller hands the container the stored file\'s own bytes and stores its real answer', async () => {
  const files = { a: pageOf(CODE), b: pageOf(CODE2) }
  const { r, stored, asked } = await run(files, [due('a', files.a, { [CODE]: COURSE }), due('b', files.b, { [CODE]: COURSE, [CODE2]: OTHER }), due('b', files.b, { [CODE]: COURSE })])
  expect(r.body).toMatchObject({ ok: true, asked: 3, stored: 3, refused: {} })
  expect(asked[0].evidence).toMatchObject({ content_type: 'text/html', sha256: sha(files.a) })
  expect(asked[0].evidence.text).toBeUndefined()
  expect(Buffer.from(asked[0].evidence.bytes_b64, 'base64').toString('utf8')).toBe(files.a)
  expect(stored[0].p_answer.result).toMatchObject({ hold: null, link_url: URL_, basis: 'cricos_code', refusal: null, quote: CODE })
  // another course's code on the page proves nothing; a printed code the case's own facts do not name holds, so it can never be switched
  expect(stored[1].p_answer.result).toMatchObject({ hold: null, basis: null })
  expect(stored[2].p_answer.result).toMatchObject({ hold: 'OWNERSHIP_FACTS_INCOMPLETE' })
})

test('a file that is gone, a file that is another copy and a request with nothing to read are refused by name; nothing is stored', async () => {
  const files = { a: pageOf(CODE) }, o = { [CODE]: COURSE }
  const none = { ...due('a', files.a, o), copy_file: null }
  const { r, stored, asked } = await run(files, [due('missing', files.a, o), due('a', files.a, o, 'f'.repeat(64)), none])
  expect(r.body).toMatchObject({ asked: 0, stored: 0, refused: { COPY_NOT_READ: 1, TEXT_DIGEST_DIFFERS: 1, NOTHING_TO_READ: 1 } })
  expect(asked).toHaveLength(0); expect(stored).toHaveLength(0)
})

test('the full owner lists and the case\'s own facts give the operation the same answer', async () => {
  const text = pageOf(CODE), many = Object.fromEntries(Array.from({ length: 40 }, (_, i) => [String(900000 + i) + 'C', OTHER]))
  const own = await run({ a: text }, [due('a', text, { [CODE]: COURSE })]), all = await run({ a: text }, [due('a', text, { ...many, [CODE]: COURSE })])
  expect(own.stored[0].p_answer.result).toEqual(all.stored[0].p_answer.result)
})

test('the two halves joined are the live definition; the stored answer is taken only behind the core pointer and only for the same address', () => {
  let one = bodyOf('security.d74_link_candidates_v1'), two = bodyOf('security.d74_link_proofs_v1')
  one = one.slice(0, one.indexOf('\n  -- CF-247 s2253: each candidate with')).replace('where p_all or not exists (', 'where not exists (').replace('  -- CF-247 s2253: p_all\n', '\n')
    .replace('limit case when p_all then null else greatest(0, coalesce(p_limit, 0)) end),  -- CF-247 s2253: p_all', 'limit greatest(0, coalesce(p_limit, 0))),')
  const route = two.slice(0, two.indexOf('  reasons as ('))
  two = two.slice(two.indexOf('  reasons as (')).replace(/case when j\.core is not null then j\.core->>'refusal' else {2}-- CF-247 s2253\n\s+(security\.d74_link_page_refusal_v1\([^\n]*\), p_year\)) end,/, '$1,')
    .replace("         case when r.core is not null and r.core->>'quote' is not null then r.core->>'quote' else  -- CF-247 s2253\n", '').replace("else coalesce(r.title, r.o->>'title') end end,", "else coalesce(r.title, r.o->>'title') end,")
  expect(code.slice(code.indexOf('$pre$'), code.lastIndexOf('$pre$'))).toContain(md5(one + ',\n' + two))
  expect(code.slice(code.indexOf('$post$'))).toContain(md5(bodyOf('security.d74_link_proofs_v1')))
  expect(route).toContain("p.operation = 'official_link_identity' and p.route = 'core'")
  expect(route).toMatch(/where \(select core_on from sw\) and c\.o is not null/)
  expect(route).toContain("s.core->>'hold' is null and s.core->>'link_url' = c.link_url")
})

test('the operation\'s own rule keys are the ones asked with, and each shared list gains one line whatever other families it holds', async () => {
  const src = fs.readFileSync('cloudflare/reader-burst/container/ops/op-official-link.ts', 'utf8')
  const own = [...src.slice(src.indexOf('export const KEYS'), src.indexOf('export const BASES')).matchAll(/key: "all\.(\w+)"/g)].map((m) => m[1]).sort()
  expect([...bodyOf('security.untether_official_link_identity_keys_v1').matchAll(/'(\w+)'/g)].map((m) => m[1]).filter((x) => own.includes(x)).sort()).toEqual(own)
  for (const f of ['version_v1(text)', 'cases_v1(text,uuid)', 'shape_v1(text,jsonb)', 'reads_rows_v1(text,jsonb)']) expect(sql).toContain(`('security.untether_op_${f}', $a$`)
  expect(sql).toContain('<> 1 then raise exception')
})

test('it switches nothing, drops nothing, touches no consumer function and writes no catalogue value; the new functions are closed to the browser roles', () => {
  expect(code).not.toMatch(/(insert\s+into|update|delete\s+from)\s+pipeline\./i)
  expect(code).not.toMatch(/untether_cutover_switch_v1\s*\(/)
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+temp/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|\bapi\.|cron\.(schedule|unschedule|alter_job)/)
  expect(code).not.toMatch(/https?:\/\/[a-z]|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/)
  const revoked = code.slice(code.lastIndexOf('revoke all on function'), code.indexOf('$post$'))
  for (const m of sql.matchAll(/^create or replace function (security\.(?:untether_\w+|d74_link_candidates_v1))\(/gm)) expect(revoked).toContain(m[1] + '(')
})
