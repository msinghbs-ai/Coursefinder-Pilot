// Guards: CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 section 1): a list row that carries only the university's own course code belongs to the one course whose own
// bound page prints that code beside its registry code. The page's pair and the count of the code on the list are read in the container and signed
// (release 484 section 2); the database checks the answers and searches no text. The container is run here on invented text; the rolled-back proof is supabase/tests/s2288_fee_schedule_own_code_tie.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { build } from 'esbuild'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const PARTS = 'tests/fixtures/migration-parts/reader_build_20261230b/', part = (n) => fs.readFileSync(PARTS + fs.readdirSync(PARTS).find((f) => f.includes(n)), 'utf8')
const M = part('_s2288_'), G = part('_s2238_'), BUILD = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('reader_build_20261230b'))}`, 'utf8')
const IDX = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const md5 = (t) => crypto.createHash('md5').update(t).digest('hex')
const before = G.match(/FUNCTION public\.svc_fee_schedule_apply_verified_v1\([\s\S]*?AS \$function\$([\s\S]*?)\$function\$/)[1]
const edits = (t) => [...t.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)]
const CUT = M.indexOf("d := pg_get_functiondef('public.svc_ondemand_submit_v1"), pairs = edits(M.slice(0, CUT)), submit = edits(M.slice(CUT))
let now = before
for (const [, a, b] of pairs) { expect(now.split(a).length).toBe(2); now = now.replace(a, () => b) }

test('the part is in the build file byte for byte; five places of the verified apply change and nothing else', () => {
  expect(BUILD).toContain(M); expect(BUILD).toContain(': 4 approved parts'); expect(pairs).toHaveLength(5)
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(before)); expect(M.slice(M.indexOf('do $post$'))).toContain(md5(now))
})

test('own-code rows only for such a list, checked again on the signed readings before the write, a list read that is on the reader\'s ledger, and the proof is on the receipt', () => {
  expect(now).toContain("v_own := reg.row_code = 'own_code';"); expect(now).toContain("'OWN_CODE_ROWS_NEED_OWN_CODE_LIST'"); expect(now).toContain("'OWN_CODE_MISSING_ON_ROW'")
  const prove = now.indexOf('security.fee_schedule_own_code_rows_v1(fee_source.provider_id, p_rows, true)'), write = now.indexOf('native_result:=')
  expect(prove).toBeGreaterThan(0); expect(write).toBeGreaterThan(prove)
  const ledger = now.indexOf("'OWN_CODE_LIST_READ_NOT_ON_LEDGER'"); expect(ledger).toBeGreaterThan(0); expect(ledger).toBeLessThan(prove)
  expect(now).toContain('or (v_own and v_own_proof ? x.course_cricos))'); expect(now).toContain("jsonb_build_object('own_code', (select p.value"); expect(now).toContain("jsonb_build_object('own_code_held', v_own_held)")
})

test('the pair: one per page, the registry code of this one active course, the bound page on the own host, the signed text of the stored bytes', () => {
  const f = M.slice(M.indexOf('function security.fee_schedule_own_code_pairs_v1'), M.indexOf('comment on function security.fee_schedule_own_code_pairs_v1'))
  for (const s of ["g.status = 'bound' and g.read_status = 'read'", "x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = e.content_hash", "= 'own' loop", "r.pair->'rule' is distinct from v_pats", "r.pair ? 'problem'", "jsonb_array_length(r.pair->'pairs') <> 1", "is distinct from v_p->>'quote'", 'is distinct from array[r.id]']) expect(f).toContain(s)
})

test('every refusal has its reason; nothing is matched by name', () => {
  for (const r of ['OWN_CODE_NOT_ON_A_COURSE_PAGE', 'OWN_CODE_ON_TWO_COURSES', 'OWN_CODE_OF_ANOTHER_COURSE', 'OWN_CODE_NOT_ON_ONE_LIST_ROW', 'REGISTRY_CODE_DIFFERS', 'OWN_CODE_NOT_IN_QUOTE']) expect(M).toContain(`'${r}'`)
  expect(M.replace(/^\s*--.*$/gm, '')).not.toMatch(/canonical_title|x->>'title'/)
})

test('the reader ties a core read only, before any preview or write, and refuses a list of named codes', () => {
  const at = IDX.indexOf('?.rowCode === "own_code"'); expect(at).toBeGreaterThan(IDX.indexOf('svc_fee_schedule_group_pick_v1')); expect(at).toBeLessThan(IDX.indexOf('rpc("svc_fee_schedule_source_register_v1"'))
  expect(IDX).toContain('"FEE_SCHEDULE_OWN_CODE_LIST_FORM"'); expect(IDX).toContain('rpc("svc_fee_schedule_own_code_rows_v1"')
})

test('housekeeping; no catalogue value; service role only', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|https?:\/\/|\.edu\b|\b\d{6}[A-Z]\b/i)
  expect(M).toMatch(/from public, anon, authenticated;/); expect(M).toMatch(/^-- Replaces: public\.svc_fee_schedule_apply_verified_v1 .* public\.svc_ondemand_submit_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})

test('the database searches no page or list text: no pattern function anywhere in the change (MANDATE-V743 section 2 rule 3)', () => {
  const code = M.replace(/^\s*--.*$/gm, '').replace(/'(?:[^']|'')*'/g, "''")
  expect(code).not.toMatch(/regexp_|\bsimilar to\b|!?~\*?\s/i)
})

test('the reading job carries the rule only where a university has one; the gateway and the container hand it on; a PDF copy is read as before', () => {
  expect(submit).toHaveLength(3); expect(submit[0][2]).toContain("'own_code_pairs', jsonb_object_agg(y.pid::text, y.pat)"); expect(submit[1][2]).toContain("- 'own_code_pairs')"); expect(submit[2][2]).toContain("'a12_own_code_pairs'")
  for (const [, a, b] of submit) expect(b).toContain(a.trimEnd().replace(/\)$/, ''))  // each place keeps what it had
  const sv = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8'), gw = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
  expect(sv).toContain('const pair = prepared && !isPdf ? ownCodePairs(prepared.text, j.own_code_pairs) : null'); expect(sv).toContain('...(pair ? { own_pair: pair } : {})')
  expect(gw).toContain('m.settings?.own_code_pairs?.[it.provider_id] ? { own_code_pairs: m.settings.own_code_pairs[it.provider_id] } : {}')
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('COPY cloudflare/reader-burst/container/ops/op-own-code-pair.ts ./reader/')
})

test('the container reads the pair whole and at its place, counted in characters; no rule gives no answer; each fault has its name', async () => {
  const t = fs.mkdtempSync(path.join(os.tmpdir(), 's2288-')), OPS = 'cloudflare/reader-burst/container/ops', SW = 'supabase/functions/coverage-sweep'
  for (const [d, f] of [[OPS, 'op-own-code-pair.ts'], [OPS, 'op-pg-regex.ts'], [SW, 'd74-proof.ts'], [SW, 'ondemand.ts'], [SW, 'page-text.ts'], [SW, 'page-meta.ts']]) fs.copyFileSync(`${d}/${f}`, path.join(t, f))
  await build({ entryPoints: [path.join(t, 'op-own-code-pair.ts')], bundle: true, format: 'esm', platform: 'neutral', outfile: path.join(t, 'o.mjs') })
  const { ownCodePairs: P } = await import(path.join(t, 'o.mjs')), RULE = ['Own code\\s+(Q[A-Z][0-9]{2})\\s+Register\\s+([0-9A-Z]{4})\\M']
  const text = 'A page \u{1F600} of one course\nOwn code QA01\nRegister A111\nRelated: Own code QB02', a = P(text, RULE)
  expect(a.pairs.map((x) => [x.own_code, x.registry_code])).toEqual([['QA01', 'A111']]); expect(a.rule).toEqual(RULE)
  expect([...text].slice(a.pairs[0].start, a.pairs[0].end).join('')).toBe(a.pairs[0].quote)
  expect([P(text, null), P(text, [])]).toEqual([null, null]); expect(P('nothing here', RULE).pairs).toEqual([])
  expect(P(`${text}\nOwn code QC03 Register C333\nOwn code QA01 Register A111`, RULE).pairs).toHaveLength(2)  // two different pairs, both told; the same pair once
  expect(P('Own code QA01 Register A1112', ['Own code (Q[A-Z][0-9]{2}) Register ([0-9A-Z]{4})']).problem).toBe('CODE_CUT')
  expect(P(text, ['Own code (Q[A-Z][0-9]{2})']).problem).toBe('RULE_NEEDS_TWO_GROUPS'); expect(P(text, ['([[:bogus:]]) (x)']).problem).toBe('RULE_NOT_TRANSLATED')
  expect(P(`Own code QA01 ${'x'.repeat(400)} Register A111`, ['Own code (Q[A-Z][0-9]{2}) x+ Register ([0-9A-Z]{4})']).problem).toBe('QUOTE_TOO_LONG')
})

test('the fee operation counts each own code over the whole list in its signed answer, and the worker hands the count on; another kind of list has no such count', async () => {
  const O = await loadOps(), sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
  const keys = { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, 'fees.schedule_own_code_cell_patterns': ['^Q[A-Z][0-9]{2}$'] }
  const md = (rows) => ['# 2027 International tuition fees per year', '', '| Course | Code | Annual fee |', '|---|---|---|', ...rows.map((r) => `| ${r.join(' | ')} |`)].join('\n')
  const run = (text, schedule) => { const rules = { field: 'fees', keys }; return O.ops.runOp({ op: 'fee_schedule_block', op_version: 1, job_id: 'j', item_id: 'i', evidence: { evidence_id: 'e', sha256: sha(text), content_type: 'text/markdown', bytes_b64: Buffer.from(text).toString('base64') },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 'reg', schedule: { fee_year: 2027, fee_period: 'year', ...schedule } } }, { build: 'b', maxBytes: 1 << 20, maxPages: 10 }) }
  const a = await run(md([['Bachelor of Alpha', 'QA01', '$31,000'], ['Bachelor of Beta', 'QB02', '$32,000']]) + '\n\nSee also QA01 below.\n', { row_code: 'own_code' })
  expect(a.result.rows.map((r) => [r.code, r.own_code_prints])).toEqual([['QA01', 2], ['QB02', 1]])
  const b = await run(md([['Bachelor of Alpha', '000001A', '$31,000']]), {})
  expect(b.result.rows[0].code).toBe('000001A'); expect(b.result.rows[0]).not.toHaveProperty('own_code_prints')
  const f = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 's2288d-')), 'd.mjs')
  await build({ entryPoints: ['supabase/functions/fee-schedule-etl/ops-dispatch.ts'], bundle: true, format: 'esm', platform: 'neutral', outfile: f })
  expect((await import(f)).mapAnswer(a).rows.map((r) => [r.course_cricos, r.own_code_prints])).toEqual([['QA01', 2], ['QB02', 1]])
})
