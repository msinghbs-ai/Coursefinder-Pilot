// Guards: UNTETHER-01 phase 5 (Untether-Cutover step 3, s2268; COORD-S1 releases 320 §3, 321 §2, 430 §3): a university's central key dates page takes the reader container's stored signed answer only where the read pointer says core for exactly that text, year and layout; otherwise today's reading runs unchanged, for both layouts; migrating switches nothing.
// The caller (ondemand-reader-callback/ops-read.ts) is run for this operation against the container's own operation code; no network, no database. Database proof: supabase/tests/s2268_untether_step3_central_deadline_join.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { pathToFileURL } from 'node:url'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const dir = 'supabase/migrations/', PARTS = 'tests/fixtures/migration-parts/reader_build_20261230/', file = (n) => { const d = fs.readdirSync(PARTS).some((f) => f.includes(n)) ? PARTS : dir; return fs.readFileSync(d + fs.readdirSync(d).find((f) => f.includes(n)), 'utf8') }
const sql = file('_s2268_'), before = file('_s2267_'), under = file('_s2265_')
const code = sql.replace(/^\s*--.*$/gm, '')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex'), sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
const bodyOf = (t, name) => t.match(new RegExp(`create or replace function ${name.replace('.', '\\.')}\\([\\s\\S]*?as \\$function\\$([\\s\\S]*?)\\$function\\$`, 'i'))[1]
const KEY = 'test-signing-key-'.padEnd(40, 'x'), BUILD = 'aaaabbbbcccc', PROVIDER = '11111111-1111-4111-8111-111111111111', EV = '22222222-2222-4222-8222-222222222222'
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']
const names = { 'all.month_names': MONTHS, 'all.month_abbreviations': MONTHS.map((m) => m.slice(0, 3)), 'intakes.date_formats': ['FMDD FMMonth YYYY'] }
const layout = ['block_heading={term}, {year}', 'line_order=date_label', 'separator= - ', 'deadline_label=Closes', 'start_label=Starts', 'term=Term A', 'term=Term B', 'audience_line=For visitors', 'stop=For locals']
const text = ['Key dates', 'For visitors', 'Term A, 2031', '1 February 2031 - Closes', '3 March 2031 - Starts', 'For locals', 'Term B, 2031', '1 June 2031 - Closes', '7 July 2031 - Starts'].join('\n')

test('the caller stores this operation\'s real answer: the terms of the configured part of the page only, and a year without dates as a hold', async () => {
  const O = await loadOps()
  const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 's2268-')), 'ops-read.mjs')
  execFileSync(path.resolve('node_modules/.bin/esbuild'), ['supabase/functions/ondemand-reader-callback/ops-read.ts', '--bundle', '--format=esm', '--platform=neutral', `--outfile=${out}`], { stdio: 'pipe' })
  const { opsRead } = await import(pathToFileURL(out).href)
  const due = (year) => ({ evidence_id: EV, text, field: 'intakes', op_version: 1, keys: { ...names, 'intakes.central_term_layout': layout }, input: { year }, ref: { kind: 'central_page_year', key: 'k' + year, registration: 'r', copy: sha(text), rules: 'x' } })
  const stored = []
  const rpc = async (fn, a) => fn === 'svc_untether_op_requests_v1' ? { data: { build: BUILD, due: 2, requests: [due(2031), due(2032)] }, error: null }
    : fn === 'svc_untether_op_answer_store_v1' ? (stored.push(a), { data: { stored: true }, error: null }) : a.p_action === 'evidence_check' ? { data: { ok: true, passed: a.p_args.evidence_ids, refused: {} }, error: null } : { data: { ok: true, slot: 'reader-01', run_id: 'run' }, error: null }
  const fetcher = async (_u, i) => { const a = await O.contract.sign(await O.ops.runOp(JSON.parse(i.body), { build: BUILD, maxBytes: 1 << 20, maxPages: 1 }), KEY); return { status: 200, json: async () => a } }
  const r = await opsRead({ rpc, body: { action: 'ops_read', operation: 'central_deadline_join', provider_id: PROVIDER }, env: (k) => (k === 'READER_BURST_URL' ? 'https://gateway.invalid' : KEY), fetcher })
  expect(r.body).toMatchObject({ ok: true, asked: 2, stored: 2, refused: {} })
  const a = stored[0].p_answer
  expect(a.result.dated.map((d) => [d.term, d.start_date, d.deadline])).toEqual([['Term A', '2031-03-03', '2031-02-01']])
  for (const id of Object.values(a.result.dated[0].spans)) expect(a.spans.some((s) => s.id === id)).toBe(true)
  expect(stored[1].p_answer.result).toMatchObject({ hold: 'no_dated_terms', dated: [] })
})

test('the reading function: with the marked lines out it is the definition of s2265; the core answer comes only with a core pointer, ahead of both layouts', () => {
  const fn = bodyOf(sql, 'security.central_term_dates_v1')
  const live = fn.replace(/  v_core jsonb;  -- CF-247 s2268\n/, '').replace(/  -- CF-247 s2268 Untether-Cutover step 3[\s\S]*?\n  end if;\n/, '')
  expect(live).toBe(bodyOf(under, 'security.central_term_dates_v1'))
  expect(code.slice(code.indexOf('$pre$'), code.lastIndexOf('$pre$'))).toContain(md5(live))
  expect(code.slice(code.indexOf('$post$'))).toContain(md5(fn))
  expect(fn).toContain("p.operation = 'central_deadline_join' and p.route = 'core'")
  expect(fn.indexOf('v_core :=')).toBeLessThan(fn.indexOf("p_layout ? 'relative_terms'"))
})

test('the four lists gain this operation and lose none', () => {
  for (const f of ['cases', 'shape', 'reads_rows', 'version']) {
    const now = bodyOf(sql, `security.untether_op_${f}_v1`), was = bodyOf(before, `security.untether_op_${f}_v1`), ops = (t) => [...t.matchAll(/when '(\w+)' then/g)].map((m) => m[1])
    expect(ops(now)).toEqual([...ops(was), 'central_deadline_join'])
    expect(code.slice(code.indexOf('$pre$'), code.lastIndexOf('$pre$'))).toContain(md5(was))
  }
})

test('it switches nothing, drops nothing, touches no consumer function and writes no catalogue value; the new functions are closed to the browser roles', () => {
  expect(code).not.toMatch(/(insert\s+into|update|delete\s+from)\s+pipeline\.untether_read_pointers/i)
  expect(code).not.toMatch(/untether_cutover_switch_v1\s*\(/)
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+temp/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|\bapi\.|cron\.(schedule|unschedule|alter_job)|platform_toolset_settings/)
  expect(code).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/)
  const revoked = code.slice(code.lastIndexOf('revoke all on function'), code.indexOf('$post$'))
  for (const m of sql.matchAll(/^create or replace function (security\.untether_\w+)\(/gm)) if (!before.includes(`function ${m[1]}(`)) expect(revoked).toContain(m[1] + '(')
})
