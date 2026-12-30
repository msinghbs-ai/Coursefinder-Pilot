// Guards: CF-247 s2197 Untether-Cutover step 2 (fee) dispatcher (COORD-S1 releases 320 §2 (a) to (c), 321 §2, 324 §2 (b)): a stored-copy read of a registered fee list goes to the container's fee_schedule_block only on a core pointer proved on the same copy, registration, rule set and confirmed reader build; the signed answer is checked and mapped one to one; anything else is today's parser or a typed refusal that writes nothing; the caller's verifier (moved from ondemand-reader-callback) gives the container contract's verdict, and the stop (b) test mode is removed (release 260 §1, last condition); the 23 rule-key names are registered rows (release 330 §1 (ii)); every verified apply receipt names the read that wrote it: route, operation, build, rule digest and stored copy (release 332 §2)
import fs from 'node:fs'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { buildSync } from 'esbuild'
import { test, expect } from '@playwright/test'

const DIR = 'supabase/functions/fee-schedule-etl/'
const W = fs.readFileSync(DIR + 'index.ts', 'utf8')
const D = fs.readFileSync(DIR + 'ops-dispatch.ts', 'utf8')
const MIG = fs.readFileSync('supabase/migrations/20261217229840_cf247_s2197_untether_cutover.sql', 'utf8')
async function load(file) {
  const out = join(mkdtempSync(join(tmpdir(), 's2197d-')), 'm.mjs')
  buildSync({ entryPoints: [file], bundle: true, format: 'esm', platform: 'neutral', outfile: out, logLevel: 'silent', external: ['npm:*', 'jsr:*'] })
  return import(out)
}
const SIGN_KEY = 'k'.repeat(40), BUILD = 'ab12cd34ef56'

test('the dispatcher reads exactly the operation\'s rule keys and builds its period proof as the container\'s request builder does', async () => {
  const M = await load(DIR + 'ops-dispatch.ts'), F = await load('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts')
  const R = await load('cloudflare/reader-burst/container/ops/op-request.ts')
  expect(M.FEE_OP_KEYS).toEqual(F.KEYS.map((k) => k.key))
  // COORD-S1 release 330 §1 (ii): the rolled-back route test checks the same 23 names against pipeline.reader_rule_keys
  const sql = fs.readFileSync('supabase/tests/s2197_untether_cutover_route_entry.sql', 'utf8')
  const listed = [...sql.split('fee_op_keys text[] := array[')[1].split('];')[0].matchAll(/'([a-z_]+\.[a-z_]+)'/g)].map((m) => m[1])
  expect(listed).toEqual(M.FEE_OP_KEYS)
  expect(sql).toMatch(/from pipeline\.reader_rule_keys rk where rk\.field = split_part\(n, '\.', 1\) and rk\.rule_key = substr\(n, position\('\.' in n\) \+ 1\)/)
  expect(M.FEE_OP).toBe(F.OP)
  expect(M.FEE_OP_VERSION).toBe(F.OP_VERSION)
  const sc = M.opSchedule({ fee_year: 2027, fee_period: 'semester', codes: ['X'], amountHeader: 'Fee', header: 'Code', bareAmounts: true, url: 'u' })
  expect(sc).toEqual({ fee_year: 2027, fee_period: 'semester', codes: ['X'], amount_header: 'Fee', header: 'Code', bare_amounts: true })
  expect(await M.feeOpInput('list-key', sc)).toEqual(await R.feeScheduleInput('list-key', sc))
  const noPeriod = M.opSchedule({ fee_year: 2027 })
  expect(await M.feeOpInput('list-key', noPeriod)).toEqual(await R.feeScheduleInput('list-key', noPeriod))
})

const span = (id, row, col, text, kind = 'cell') => ({ id, kind, stream: 'rows', row, ...(kind === 'cell' ? { col } : {}), text })
const answerBody = (rows, spans, extra = {}) => ({ ok: true, rows_digest: 'd'.repeat(64), spans, unbacked_values: [],
  result: { rows, excluded: [{ code: 'Z', row: 9, reason: 'OTHER_YEAR' }], rejected: [{ row: 4, text: 'bad row' }], skipped: { ranges: [], differing_fees: [] }, parked: [],
    year_context: '2027 international tuition fees', table: 't', amount_header: 'Annual fee', period: 'year' }, ...extra })

test('rows map one to one; each quote is the answer\'s own spans; a missing or differing span or an unbacked value refuses the whole answer', async () => {
  const M = await load(DIR + 'ops-dispatch.ts')
  const a = answerBody([{ code: '000001A', title: 'Course A', amount: 31000, code_span: 'c0', span: 'a0', period_source: 'heading' },
    { code: '000002B', title: 'Course B', amount: 29500, code_span: 'c1', span: 'a1', period_source: 'pinned' }],
  [span('c0', 3, 0, '000001A'), span('a0', 3, 2, '$31,000'), span('c1', 7, 0, '000002B', 'line'), span('a1', 8, 0, 'Annual fee $29,500', 'line')])
  const m = M.mapAnswer(a)
  expect(m.ok).toBe(true)
  expect(m.rows).toEqual([{ course_cricos: '000001A', title: 'Course A', amount: 31000, raw: '000001A | $31,000', period_source: 'heading' },
    { course_cricos: '000002B', title: 'Course B', amount: 29500, raw: '000002B\nAnnual fee $29,500', period_source: 'pinned' }])
  expect(m.rejected).toEqual(['bad row'])
  expect(m.year_context).toBe('2027 international tuition fees')
  expect(m.amount_header).toBe('Annual fee')
  expect(m.skipped.excluded).toEqual([{ code: 'Z', row: 9, reason: 'OTHER_YEAR' }])
  expect(M.mapAnswer({ ...a, unbacked_values: [{ code: 'x' }] })).toEqual({ ok: false, reason: 'FEE_OPERATION_UNBACKED_VALUE' })
  expect(M.mapAnswer({ ...a, spans: a.spans.slice(1) })).toEqual({ ok: false, reason: 'FEE_OPERATION_SPAN_MISSING' })
  expect(M.mapAnswer({ ...a, spans: [span('c0', 3, 0, '000001A'), span('a0', 3, 2, '$31,001'), ...a.spans.slice(2)] })).toEqual({ ok: false, reason: 'FEE_OPERATION_SPAN_DIFFERS' })
  expect(M.mapAnswer({ ok: false, refusal: 'NO_MATCH' })).toEqual({ ok: false, reason: 'FEE_OPERATION_NO_RESULT' })
})

// a stand-in for the database and the gateway: the route answers, the rule reads, the gate and the signed /ops-v1 answer (signed with the container's contract)
async function harness({ candidate = true, route = 'core', build = BUILD, answerBuild = BUILD, gateOk = true, tamper = false, answer } = {}) {
  const C = await load('cloudflare/reader-burst/container/ops/op-contract.ts')
  const calls = []
  const rpc = async (fn, args) => {
    calls.push([fn, args])
    if (fn === 'svc_untether_read_route_v1') return { data: args.p_rule_set_version == null ? { candidate, route: candidate ? 'old' : 'old', why: candidate ? 'PROOF_CHANGED' : 'NO_CORE_POINTER' }
      : { candidate, route, reader_build: route === 'core' ? build : null }, error: null }
    if (fn === 'svc_reader_rule_v1') return { data: { value: args.p_key === 'schedule_amount_range' ? [10000, 90000] : null }, error: null }
    if (fn === 'svc_cloudflare_reader_v1') return { data: args.p_action === 'gate' ? (gateOk ? { ok: true, slot: 'reader-01', run_id: 'r1' } : { ok: false, held: 'HELD:ROUTE_OFF' }) : { ok: true }, error: null }
    throw Error('unexpected rpc ' + fn)
  }
  const fetcher = async (_url, init) => {
    const req = JSON.parse(init.body)
    const body = { op: req.op, op_version: req.op_version, evidence_sha256: req.evidence.sha256, rule_digest: req.rule_digest, build: answerBuild,
      request: { fingerprint: await C.requestFingerprint(req), job_id: req.job_id, item_id: req.item_id, evidence_id: req.evidence.evidence_id },
      ...(answer ?? answerBody([{ code: '000001A', title: 'Course A', amount: 31000, code_span: 'c0', span: 'a0' }], [span('c0', 1, 0, '000001A'), span('a0', 1, 1, '$31,000')])) }
    const signed = await C.sign(body, SIGN_KEY)
    return new Response(JSON.stringify(tamper ? { ...signed, build: 'f'.repeat(12) } : signed), { status: 200 })
  }
  const M = await load(DIR + 'ops-dispatch.ts')
  const run = () => M.feeDispatch({ rpc, schedule: 'list-key', reg: { fee_year: 2027, fee_period: 'year', url: 'https://example.invalid/x.pdf' }, providerCricos: 'P1', providerId: null,
    capture: { evidence_id: 'e1', storage_path: 's/x.pdf', content_hash: 'A'.repeat(64), kind: 'pdf' }, bytes: new TextEncoder().encode('%PDF-1.4'),
    env: (k) => ({ READER_BURST_URL: 'https://reader.example.invalid', READER_BURST_SIGNING_KEY: SIGN_KEY })[k], fetcher, by: 'spec' })
  return { run, calls }
}

test('no core pointer: today\'s parser, and no rule key or gateway is read', async () => {
  const h = await harness({ candidate: false })
  expect(await h.run()).toEqual({ route: 'old', why: 'NO_CORE_POINTER' })
  expect(h.calls.map((c) => c[0])).toEqual(['svc_untether_read_route_v1'])
  expect(h.calls[0][1]).toMatchObject({ p_operation: 'fee_schedule_block', p_subject_kind: 'fee_schedule_registration', p_subject_key: 'list-key', p_copy_digest: 'a'.repeat(64) })
})

test('a core pointer whose proof changed: today\'s parser, nothing sent to the gateway', async () => {
  const h = await harness({ route: 'old' })
  expect((await h.run()).route).toBe('old')
  expect(h.calls.some((c) => c[0] === 'svc_cloudflare_reader_v1')).toBe(false)
})

test('a core pointer on its proof: the signed answer is checked and its rows mapped', async () => {
  const h = await harness()
  const d = await h.run()
  expect(d.route).toBe('core')
  expect(d.refused).toBeUndefined()
  expect(d.build).toBe(BUILD)
  expect(d.mapped.rows).toEqual([{ course_cricos: '000001A', title: 'Course A', amount: 31000, raw: '000001A | $31,000' }])
  const record = h.calls.find((c) => c[0] === 'svc_cloudflare_reader_v1' && c[1].p_action === 'record')
  expect(JSON.stringify(record)).not.toContain(SIGN_KEY)
  expect(record[1].p_args.result).toMatchObject({ route: 'fee_schedule_block', build: BUILD, verdict: 'ok', rows: 1 })
  // release 332 §2: the rule digest the answer was read under comes back with it, for the apply receipt
  expect(d.rule_digest).toMatch(/^[0-9a-f]{64}$/)
})

test('an answer from another build, a broken signature, a refusal or a closed gate refuses the list', async () => {
  expect((await (await harness({ answerBuild: 'ffffffffffff' })).run()).refused).toBe('FEE_OPERATION_BUILD_MISMATCH')
  expect((await (await harness({ tamper: true })).run()).refused).toBe('FEE_OPERATION_UNVERIFIED:SIGNATURE')
  expect((await (await harness({ answer: { ok: false, refusal: 'NO_MATCH', detail: 'TABLE_END' } })).run()).refused).toBe('FEE_OPERATION_REFUSED:NO_MATCH:TABLE_END')
  expect((await (await harness({ gateOk: false })).run()).refused).toBe('FEE_OPERATION_GATE:HELD:ROUTE_OFF')
  const unbacked = answerBody([{ code: '000001A', title: 'A', amount: 31000, code_span: 'c0', span: 'a0' }], [span('c0', 1, 0, '000001A'), span('a0', 1, 1, '$31,000')], { unbacked_values: [{ code: '000001A' }] })
  expect((await (await harness({ answer: unbacked })).run()).refused).toBe('FEE_OPERATION_UNBACKED_VALUE')
})

test('the fee function dispatches only a stored-copy dry run, registration or apply; a refused core read writes nothing; old is today\'s parser unchanged', () => {
  expect(W).toContain('import { feeDispatch, FEE_OP, FEE_OP_VERSION, operationOnly, type Dispatch } from "./ops-dispatch.ts";')
  expect(W).toContain('let dispatch: Dispatch = { route: "old", why: "NOT_A_STORED_COPY_READ" };')
  expect(W).toContain('if (retainedOnly && capture && !overlayMode && (mode === "dry_run" || mode === "apply" || registerSource) && reg[t(body.schedule)]) {')  // s2317: the registration too
  const refused = W.indexOf('reason: "FEE_OPERATION_REFUSED"'), apply = W.indexOf('svc_fee_schedule_apply_verified_v1'), preview = W.indexOf('c.rpc("svc_fee_schedule_preview"')
  expect(refused).toBeGreaterThan(0)
  expect(refused).toBeLessThan(preview)
  expect(refused).toBeLessThan(apply)
  expect(W.indexOf('let dispatch: Dispatch')).toBeGreaterThan(W.indexOf('const readRules = await scheduleReadRules('))
  // with no core answer every old proof runs as before: split block, audience companion, table scope and the printed amount header
  expect(W).toContain('const split = !core && retainedOnly && splitBlockConfigured')
  expect(W).toContain('if (!core && !split && retainedOnly && !retainedScheduleYearContext(headingRows')
  expect(W).toContain('if (!core && !split && !groupMode && retainedOnly && sc.codes?.length && yearContext) {')  // s2238: a group-row list is scoped by its group rows
  expect(W).toContain(': split ? scheduleRules({ rows: split.rows, rejected: split.rejected, held: split.held }, sc) : scheduleRules(parseRows(pageRows, readRules), sc);')
  expect(W).toMatch(/read_route: readRoute/)
  // no reader logic in the dispatcher: it parses no page and holds no catalogue value
  expect(D).not.toMatch(/parseRows|htmlRows|pdfRows|markdownRows|splitBlockRead|scheduleTableScope/)
  expect(D).not.toMatch(/https?:\/\/(?!\/)[a-z]/i)
})

test('the route entry point is service role only, writes nothing, and reads the confirmed intended reader build', () => {
  const at = MIG.indexOf('create or replace function public.svc_untether_read_route_v1(')
  expect(at).toBeGreaterThan(0)
  const fn = MIG.slice(at, MIG.indexOf('$function$;', at))
  expect(fn).toContain("security.reader_build_intended_v1() ->> 'build'")
  expect(fn).toContain("raise exception 'service_role required'")
  expect(fn).toContain('stable security definer')
  expect(fn).not.toMatch(/\b(insert|update|delete)\b/i)
  expect(MIG).toContain('revoke all on function public.svc_untether_read_route_v1(text, text, text, text, text, text) from public, anon, authenticated;')
  expect(MIG).toContain('grant execute on function public.svc_untether_read_route_v1(text, text, text, text, text, text) to service_role;')
})

// COORD-S1 release 260 §1, last condition: the step 2 PR removes the stop (b) test mode; its verifier moved here with the dispatcher (from s2204)
test('the caller\'s verifier gives the container contract\'s digest, fingerprint and verdict', async () => {
  const C = await load('cloudflare/reader-burst/container/ops/op-contract.ts'), V = await load(DIR + 'ops-verify.ts')
  const key = 'spec-only-key', rules = { field: 'aer', keys: {} }
  const req = { job_id: '11111111-2222-4333-8444-555555555555', item_id: '66666666-7777-4888-9999-000000000000', op: 'pdf_cell_grid', op_version: 1,
    evidence: { evidence_id: '66666666-7777-4888-9999-000000000000', sha256: 'a'.repeat(64), content_type: 'application/pdf', bytes_b64: 'JVBERg==' }, rules, rule_digest: await C.ruleDigest(rules) }
  expect(await V.ruleDigest(rules)).toBe(await C.ruleDigest(rules))
  expect(await V.requestFingerprint(req)).toBe(await C.requestFingerprint(req))
  const answer = await C.sign({ ok: false, op: req.op, op_version: 1, evidence_sha256: req.evidence.sha256, rule_digest: req.rule_digest, build: 'b'.repeat(16),
    request: { fingerprint: await C.requestFingerprint(req), job_id: req.job_id, item_id: req.item_id, evidence_id: req.evidence.evidence_id }, refusal: 'NO_MATCH' }, key)
  expect(await C.verifyFor(answer, req, key)).toEqual({ ok: true })
  expect(await V.verifyAnswer(answer, req, key)).toEqual({ ok: true, reason: null })
  expect((await V.verifyAnswer({ ...answer, build: 'c'.repeat(16) }, req, key)).reason).toBe('SIGNATURE')
  expect((await V.verifyAnswer(answer, req, 'another-key')).reason).toBe('SIGNATURE')
  expect((await V.verifyAnswer(answer, { ...req, item_id: 'x' }, key)).reason).toBe('REQUEST_MISMATCH')
  expect((await V.verifyAnswer({ ok: false, error: 'UNAUTHENTICATED' }, req, key)).reason).toBe('UNSIGNED')
  const src = fs.readFileSync(DIR + 'ops-verify.ts', 'utf8')
  expect(src).toContain('const DOMAIN = "ss-reader-op-result-v1\\n";')
  expect(src).not.toMatch(/console\./)
  expect(src).not.toMatch(/^import /m)
})

test('the stop (b) test mode is gone: no ops_probe action, no probe file, and the dispatcher imports its own verifier', () => {
  const CB = 'supabase/functions/ondemand-reader-callback/'
  expect(fs.existsSync(CB + 'ops-probe.ts')).toBe(false)
  expect(fs.existsSync(CB + 'ops-verify.ts')).toBe(false)
  const cb = fs.readFileSync(CB + 'index.ts', 'utf8')
  expect(cb).not.toContain('b.action === "ops_probe"')
  expect(cb).not.toContain('opsProbe')
  expect(cb).toMatch(/const VERSION = "ondemand-reader-callback-v1\.5\.1[0-9]";/)  // s2313 (release 502): the image code of the confirmed build; s2264 (Untether-Cutover step 3) added action ops_read; s2253 hands it the stored copy
  expect(fs.readFileSync(DIR + 'ops-dispatch.ts', 'utf8')).toContain('from "./ops-verify.ts";')
  for (const f of fs.readdirSync('supabase/functions', { recursive: true }).filter((x) => /\.(ts|js|mjs)$/.test(String(x))))
    expect(fs.readFileSync(`supabase/functions/${f}`, 'utf8')).not.toContain('ondemand-reader-callback/ops-verify')
})

// COORD-S1 release 332 §2: each apply leaves a receipt naming the operation, build, rule digest and stored copy, so the rollback and the audit can
// tell which build wrote a value.
test('every verified apply row names its read, and the verified apply keeps it on each receipt or refuses the list', () => {
  // the edge function: one read for every verified row, core with the operation, build, its rule digest and request; old with the worker build
  expect(W).toMatch(/rules_digest: rulesDigest\?\.digest \?\? null \}\)\)  \/\/ CF-247 s2042\n\s+\.map\(\(x\) => \(\{ \.\.\.x, read_route: receiptRead\(rulesDigest\?\.digest \?\? null\) \}\)\)/)
  expect(W).toMatch(/route: "core", operation: FEE_OP, op_version: FEE_OP_VERSION, build: core\.build, rule_digest: core\.rule_digest, request_id: core\.request_id, evidence_id: capture\.evidence_id, sha256: capture\.content_hash/)
  expect(W).toMatch(/route: "old", operation: "fee-schedule-etl", build: VERSION, rule_digest: rulesDigestOld, why: [^,]+, evidence_id: capture\.evidence_id, sha256: capture\.content_hash/)
  expect(D).toMatch(/return \{ route: "core", mapped, build, request_id: rid, rule_digest \}/)
  // the database: replaced only from the exact live definition, then one read for all rows, complete, naming the copy the apply cites
  const tail = fs.readFileSync('supabase/migrations/20261217229850_cf247_s2197_apply_receipt_read.sql', 'utf8').split('COORD-S1 release 332 §2 (inside step 1')[1]
  expect(tail).toBeTruthy()
  expect(tail).toMatch(/if md5\(pg_get_functiondef\('public\.svc_fee_schedule_apply_verified_v1\(text,integer,text,uuid,text,text,jsonb\)'::regprocedure\)\) <> '[0-9a-f]{32}' then\s+raise exception/)
  expect(tail).toMatch(/having count\(distinct x->'read_route'\) = 1 and count\(x->'read_route'\) = count\(\*\)/)
  for (const k of ['operation', 'build', 'rule_digest']) expect(tail).toContain(`coalesce(btrim(v_read->>'${k}'),'') = ''`)
  expect(tail).toContain(`(v_read->>'evidence_id') is distinct from p_evidence_id::text or lower(v_read->>'sha256') is distinct from lower(p_sha256)`)
  expect(tail).toContain(`'reason','FEE_READ_ROUTE_INCOMPLETE'`)
  // both receipts the apply writes keep it: the new value and the evidence refresh
  expect(tail).toContain(`'rules_digest', v_rules_digest, 'read', v_read,`)
  expect(tail).toContain(`'rules_digest',v_rules_digest,'read',v_read,`)  // the rolled-back test of the read check (R1 to R7)
  const t = fs.readFileSync('supabase/tests/s2197_untether_cutover_receipt_read.sql', 'utf8')
  for (const m of ['(R1)', '(R2)', '(R3)', '(R4)', '(R5)', '(R6)', '(R7)', "'FEE_READ_ROUTE_INCOMPLETE'", 'CF-DBTEST-PASSED s2197 receipt read']) expect(t).toContain(m)
})
