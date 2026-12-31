// Guards: UNTETHER-01 phase 5 (Untether-Cutover step 3, s2267; COORD-S1 releases 320 §3, 321 §2, 430 §3): a course page's term row closing date takes the reader container's stored signed answer only where the read pointer says core for exactly that text, terms, year, start and layout; otherwise today's two reading functions run unchanged; migrating switches nothing.
// The caller (ondemand-reader-callback/ops-read.ts) is run for this operation against the container's own operation code; no network, no database. Database proof: supabase/tests/s2267_untether_step3_term_row_deadline.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { pathToFileURL } from 'node:url'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const dir = 'supabase/migrations/', PARTS = 'tests/fixtures/migration-parts/reader_build_20261230/', file = (n) => { const d = fs.readdirSync(PARTS).some((f) => f.includes(n)) ? PARTS : dir; return fs.readFileSync(d + fs.readdirSync(d).find((f) => f.includes(n)), 'utf8') }
const sql = file('_s2267_'), before = file('_s2264_')
const code = sql.replace(/^\s*--.*$/gm, '')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex'), sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
const bodyOf = (t, name) => t.match(new RegExp(`create or replace function ${name.replace('.', '\\.')}\\([\\s\\S]*?as \\$function\\$([\\s\\S]*?)\\$function\\$`, 'i'))[1]
const KEY = 'test-signing-key-'.padEnd(40, 'x'), BUILD = 'aaaabbbbcccc', PROVIDER = '11111111-1111-4111-8111-111111111111', EV = '22222222-2222-4222-8222-222222222222'
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']
const keys = { 'intakes.term_row_layout': ['row={term} {year}: {close}', 'scope=Closing dates', 'term=Term A', 'term=Term B', 'start=intake'], 'intakes.date_formats': ['FMDD FMMonth YYYY'],
  'all.month_names': MONTHS, 'all.month_abbreviations': MONTHS.map((m) => m.slice(0, 3)) }
const text = ['Course page', 'Closing dates', 'Term A 2031:  1 February 2031', 'Term B 2031: 1 June 2031', 'Other'].join('\n')

test('the caller stores this operation\'s real answer, and a hold as a hold', async () => {
  const O = await loadOps()
  const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 's2267-')), 'ops-read.mjs')
  execFileSync(path.resolve('node_modules/.bin/esbuild'), ['supabase/functions/ondemand-reader-callback/ops-read.ts', '--bundle', '--format=esm', '--platform=neutral', `--outfile=${out}`], { stdio: 'pipe' })
  const { opsRead } = await import(pathToFileURL(out).href)
  const due = (terms, start) => ({ evidence_id: EV, text, field: 'intakes', op_version: 1, keys, input: { offering: 'o' + terms, terms, year: 2031, start }, ref: { kind: 'course_page_term_row', key: 'k', registration: 'r', copy: sha(text), rules: 'x' } })
  const requests = [due(['Term A'], '2031-03-03'), due(['Term A', 'Term B'], '2031-03-03')], stored = []
  const rpc = async (fn, a) => fn === 'svc_untether_op_requests_v1' ? { data: { build: BUILD, due: 2, requests }, error: null }
    : fn === 'svc_untether_op_answer_store_v1' ? (stored.push(a), { data: { stored: true }, error: null }) : a.p_action === 'evidence_check' ? { data: { ok: true, passed: a.p_args.evidence_ids, refused: {} }, error: null } : { data: { ok: true, slot: 'reader-01', run_id: 'run' }, error: null }
  const fetcher = async (_u, i) => { const a = await O.contract.sign(await O.ops.runOp(JSON.parse(i.body), { build: BUILD, maxBytes: 1 << 20, maxPages: 1 }), KEY); return { status: 200, json: async () => a } }
  const r = await opsRead({ rpc, body: { action: 'ops_read', operation: 'term_row_deadline', provider_id: PROVIDER }, env: (k) => (k === 'READER_BURST_URL' ? 'https://gateway.invalid' : KEY), fetcher })
  expect(r.body).toMatchObject({ ok: true, asked: 2, stored: 2, refused: {} })
  expect(stored[0].p_answer.result).toMatchObject({ hold: null, deadline: '2031-02-01', start_source: 'intake', rows: [{ term: 'Term A', close: '1 February 2031', year: '2031', span: 't0' }] })
  expect(stored[0].p_answer.spans.find((s) => s.id === 't0')).toMatchObject({ row: 2, text: 'Term A 2031:  1 February 2031' })
  expect(stored[1].p_answer.result.hold).toBe('conflict')
})

test('the proof function: with the marked lines out it is the live definition; the core answer comes only with a core pointer and today\'s reading stays behind it', () => {
  const fn = bodyOf(sql, 'security.d74_deadline_term_row_proofs_v1')
  const live = fn.replace(/  v_core boolean := [^\n]*-- CF-247 s2267\n/, '').replace('p.source_url, p.printed,\n', 'p.source_url,\n')
    .replace(/ {15}-- CF-247 s2267 Untether-Cutover step 3[\s\S]*?else coalesce\([\s\S]*?end,\n\s*(security\.term_rows_select_v1\(r\.rd, v_lay, r\.parts, r\.start_date\))\) end tp,/, '               else $1 end tp,')
  expect(code.slice(code.indexOf('$pre$'), code.lastIndexOf('$pre$'))).toContain(md5(live))
  expect(code.slice(code.indexOf('$post$'))).toContain(md5(fn))
  expect(fn).toContain("p.operation = 'term_row_deadline' and p.route = 'core'")
  expect(fn).toMatch(/case when v_core then security\.untether_op_reading_v1\('term_row_deadline'/)
})

test('the shared store functions change only from one operation to a list; the first family keeps its own three functions', () => {
  for (const name of ['public.svc_untether_op_requests_v1', 'public.svc_untether_op_answer_store_v1', 'security.untether_op_compare_v1']) {
    expect(code.slice(code.indexOf('$pre$'), code.lastIndexOf('$pre$'))).toContain(md5(bodyOf(before, name)))
    const back = bodyOf(sql, name).replace(/security\.untether_op_version_v1\(p_operation\) is null/, "p_operation is distinct from 'term_date_join'")
      .replace(/'op_version', security\.untether_op_version_v1\(p_operation\)/, "'op_version', 1").replace(/security\.untether_op_cases_v1\(p_operation, p_provider\)/g, 'security.untether_term_date_join_requests_v1(p_provider)')
      .replace(/security\.untether_op_shape_v1\(p_operation, (\S+?)\)/g, 'security.untether_term_date_join_shape_v1($1)').replace(/security\.untether_op_reads_rows_v1\(p_operation, c\.core\)/g, "jsonb_typeof(c.core -> 'proof') = 'object'")
    expect(back).toBe(bodyOf(before, name))
  }
  for (const fn of ['cases', 'shape', 'reads_rows', 'version']) for (const op of ['term_date_join', 'term_row_deadline']) expect(bodyOf(sql, `security.untether_op_${fn}_v1`)).toContain(`when '${op}' then`)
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
