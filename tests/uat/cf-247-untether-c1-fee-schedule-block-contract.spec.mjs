// Guards: UNTETHER-01 C1 (COORD-S1 UI-6 B, release 56 and 60; PC 06:16; QA-1 06:07 and 07:06): the container's fee-schedule block operation reads only by reader rule keys, holds no catalogue value (RULE 0 §5 and §7), binds its signed result to the exact request, never reads a document in part, gives the code and the amount their own spans, binds every row to its own proven heading, and takes the period only from print or a pinned proof; its reading half reads what today's fee-schedule-etl reads (rolled-back comparison)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadBaseline, loadOps, EQUIVALENCE_RULES, NEW_KEYS_FROM_TODAYS_LITERALS, FEES_SCOPED_CODE_PATTERNS, baselineRead, opRead, diff, fakePdf, opRequest, qualifyAnswer } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { generate, S3_FEE } from '../../cloudflare/reader-burst/test/c1/fee-corpus.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
const BUILD = 'test-build-0001'
let O, B
test.beforeAll(async () => { O = await loadOps(); B = await loadBaseline() })

// ---- S3-Build QA-1 C1 draft (registerC1), fee_schedule_block case, adopted as written -------------------------------------------------------------
const cases = [['fee_schedule_block', 'shared-header', [['A', 13000, 'semester', 2027], ['B', 13000, 'semester', 2027]], 'conflicting-A']]
// independently pinned expectations (written by hand from the fixture rows, not taken from the operation)
const PINNED = {
  'shared-header': { spans: [{ id: 'c0', kind: 'cell', stream: 'rows', row: 3, col: 1, text: '990001A', page: 1 }, { id: 'a0', kind: 'cell', stream: 'rows', row: 3, col: 2, text: '$13,000', page: 1 },
    { id: 'h0', kind: 'line', stream: 'headings', row: 0, text: 'Fee schedule\n2027 International tuition fees per semester' },
    { id: 'c1', kind: 'cell', stream: 'rows', row: 4, col: 1, text: '990002B', page: 1 }, { id: 'a1', kind: 'cell', stream: 'rows', row: 4, col: 2, text: '$13,000', page: 1 },
    { id: 'year', kind: 'line', stream: 'headings', row: 0, text: 'Fee schedule\n2027 International tuition fees per semester' }], refusals: [] },
  'conflicting-A': { spans: [{ id: 'c0', kind: 'cell', stream: 'rows', row: 4, col: 1, text: '990002B', page: 1 }, { id: 'a0', kind: 'cell', stream: 'rows', row: 4, col: 2, text: '$13,000', page: 1 },
    { id: 'h0', kind: 'line', stream: 'headings', row: 0, text: 'Fee schedule\n2027 International tuition fees per semester' },
    { id: 'year', kind: 'line', stream: 'headings', row: 0, text: 'Fee schedule\n2027 International tuition fees per semester' }],
    negativeOracle: { values: [['B', 13000, 'semester', 2027]], refusals: [['A', 'differing_fees']] } },
}
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const hmac = (m) => crypto.createHmac('sha256', KEY).update(m).digest('hex')

async function request(fixture, keysOver = {}) {
  const doc = S3_FEE[fixture].doc
  const text = doc.rows.join('\n')
  const rules = { field: 'fees', keys: { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...keysOver } }
  return { op: 'fee_schedule_block', op_version: 1, job_id: 'job-1', item_id: 'item-' + fixture,
    evidence: { evidence_id: 'ev-' + fixture, sha256: sha(text), content_type: 'application/pdf', text }, rules,
    rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 'reg-' + fixture, schedule: doc.schedule } }
}
// the container's answer (PDF rows handed in as text items, the way ops/op-rows.ts pdfRows reads them), signed as the gateway signs it
async function answer(req, { perPage = 1000, maxPages = 10 } = {}) {
  const r = await O.ops.runOp({ ...req, evidence: { ...req.evidence, text: undefined, bytes_b64: Buffer.from(req.evidence.text).toString('base64') } },
    { build: BUILD, maxBytes: 1 << 20, maxPages, pdf: async () => fakePdf(req.evidence.text.split('\n'), perPage) })
  return O.contract.sign(r, KEY)
}
const withText = (req, text) => ({ ...req, evidence: { ...req.evidence, text, sha256: sha(text) } })
const verified = (a) => { const { signature, ...rest } = a; return signature === hmac('ss-reader-op-result-v1\n' + O.contract.canonicalJson(rest)) }

async function runPinned(op, fixture) {
  const names = Object.fromEntries(Object.entries(S3_FEE[fixture].names).map(([k, v]) => [v, k]))
  const sideEffects = []
  const realFetch = globalThis.fetch, realWrite = fs.writeFileSync
  globalThis.fetch = (...a) => { sideEffects.push(['fetch', String(a[0])]); throw Error('no network') }
  fs.writeFileSync = (...a) => { sideEffects.push(['write', String(a[0])]); throw Error('no writes') }
  try {
    const req = await request(fixture)
    const a = await answer(req)
    const signedBytes = Buffer.from(O.contract.canonicalJson(a))
    const replayBytes = Buffer.from(O.contract.canonicalJson(await answer(req)))
    const pinnedBinding = { op, evidenceDigest: req.evidence.sha256, ruleDigest: req.rule_digest, build: BUILD }
    const actualBinding = { op: a.op, evidenceDigest: a.evidence_sha256, ruleDigest: a.rule_digest, build: a.build }
    // the seven probes: each must be refused or fail verification
    const probes = []
    const changedEvidence = await request(fixture); changedEvidence.evidence.text = changedEvidence.evidence.text.replace('13,000', '13,500')
    if ((await answer(changedEvidence)).refusal === 'EVIDENCE_HASH_MISMATCH') probes.push('changed-evidence')
    const changedRules = await request(fixture); changedRules.rules.keys['fees.schedule_amount_range'] = [1, 2]
    if ((await answer(changedRules)).refusal === 'RULE_DIGEST_MISMATCH') probes.push('changed-rules')
    if (a.result?.rows?.length) { const m = structuredClone(a); m.result.rows[0].amount += 1; if (!verified(m)) probes.push('changed-result') }
    if (a.spans?.length) { const m = structuredClone(a); m.spans[0].row += 1; if (!verified(m)) probes.push('changed-span') }
    { const m = structuredClone(a); m.build = 'another-build'; if (!verified(m) && m.build !== pinnedBinding.build) probes.push('wrong-build') }
    const unknown = await request(fixture, { 'fees.not_a_registered_key': ['x'] })
    if ((await answer(unknown)).refusal === 'RULE_KEY_UNKNOWN') probes.push('unknown-key')
    const missingReq = await request(fixture); delete missingReq.rules.keys['fees.schedule_amount_range']; missingReq.rule_digest = sha(O.contract.canonicalJson(missingReq.rules))
    if ((await answer(missingReq)).refusal === 'RULE_KEY_MISSING') probes.push('missing-key')
    // invalid inputs: every one must be refused
    const invalidInputsAccepted = []
    for (const [name, mutate] of [['op-version', (r) => { r.op_version = 2 }], ['content-type', (r) => { r.evidence.content_type = 'image/png' }],
      ['rule-not-a-list', (r) => { r.rules.keys['fees.schedule_heading_fee_patterns'] = 'tuition'; r.rule_digest = sha(O.contract.canonicalJson(r.rules)) }],
      ['bad-pattern', (r) => { r.rules.keys['fees.schedule_heading_fee_patterns'] = ['(']; r.rule_digest = sha(O.contract.canonicalJson(r.rules)) }],
      ['range-not-a-pair', (r) => { r.rules.keys['fees.schedule_amount_range'] = [1]; r.rule_digest = sha(O.contract.canonicalJson(r.rules)) }],
      ['no-job', (r) => { delete r.job_id }], ['no-item', (r) => { r.item_id = ' ' }], ['no-evidence-id', (r) => { delete r.evidence.evidence_id }],
      ['no-registration-identity', (r) => { delete r.input.identity }],
      ['wrong-field', (r) => { r.rules.field = 'intakes'; r.rule_digest = sha(O.contract.canonicalJson(r.rules)) }]]) {
      const r = await request(fixture); mutate(r)
      if ((await answer(r)).ok) invalidInputsAccepted.push(name)
    }
    const lines = req.evidence.text.split('\n')
    const cell = (s) => s.kind === 'cell' ? lines[s.row]?.split(' | ')[s.col] : lines[s.row]
    return { pinnedBinding, actualBinding, signedBytes, replayBytes, signatureVerified: verified(a), sideEffects, probes, invalidInputsAccepted,
      pinnedSpans: PINNED[fixture].spans, actualSpans: a.spans ?? [],
      // a value is backed when its own span, re-sliced from the row stream, prints it: the code in the code span, the amount in the amount span
      unbackedValues: [...(a.unbacked_values ?? []), ...(a.result?.rows ?? []).filter((v) => {
        const cs = a.spans.find((x) => x.id === v.code_span), as = a.spans.find((x) => x.id === v.span)
        return !cs || !as || cell(cs) !== cs.text || cell(as) !== as.text || !cs.text.includes(v.code) || !as.text.replace(/,/g, '').includes(String(v.amount)) }).map((v) => v.code)],
      values: (a.result?.rows ?? []).map((v) => [names[v.code], v.amount, v.period, v.year]),
      refusals: (a.result?.skipped?.differing_fees ?? []).map((c) => [names[c], 'differing_fees']),
      negativeOracle: PINNED[fixture].negativeOracle ?? { values: [], refusals: [] } }
  } finally { globalThis.fetch = realFetch; fs.writeFileSync = realWrite }
}
function registerC1(test, expect, runPinned) {
  for (const [op, good, expected, negative] of cases) {
    test(op + ' preserves binding and refuses unsupported values', async () => {
      for (const name of [good, negative]) {
        const x = await runPinned(op, name)
        expect(x.pinnedBinding.op).toBe(op)
        expect(x.pinnedBinding.evidenceDigest).toBeTruthy()
        expect(x.pinnedBinding.ruleDigest).toBeTruthy()
        expect(x.pinnedBinding.build).toBeTruthy()
        expect(x.signedBytes.length).toBeGreaterThan(0)
        if (name === good) expect(x.pinnedSpans.length).toBeGreaterThan(0)
        expect(x.signatureVerified).toBe(true)
        expect(x.actualBinding).toStrictEqual(x.pinnedBinding)
        expect(x.actualSpans).toStrictEqual(x.pinnedSpans)
        expect(x.unbackedValues).toEqual([])
        expect(x.sideEffects).toEqual([])
        expect(x.replayBytes).toStrictEqual(x.signedBytes)
        expect(x.probes).toStrictEqual(['changed-evidence', 'changed-rules', 'changed-result', 'changed-span', 'wrong-build', 'unknown-key', 'missing-key'])
        expect(x.invalidInputsAccepted).toEqual([])
        expect(x.values).toStrictEqual(name === good ? expected : x.negativeOracle.values)
        expect(x.refusals).toStrictEqual(name === good ? [] : x.negativeOracle.refusals)
      }
    })
  }
}
registerC1(test, expect, runPinned)

// ---- the shared contract (C1 spec draft §0) -------------------------------------------------------------------------------------------------------
const FORBIDDEN = [/international/i, /tuition/i, /semester/i, /trimester/i, /annual/i, /annum/i, /domestic/i, /overseas/i, /eftsl/i, /cricos/i, /\bAUD\b/,
  /\\\$(?:\\s|\?|\\d)/, /"\$"/, /\\d\{6\}/, /\[0-9\]\{6\}/]
// the code without comments, with the rule key names themselves blanked (they are allowed): what is left carries no domain word, code scheme or currency
function catalogueLiterals(source) {
  const code = source.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').map((l) => l.replace(/(^|[^:"'\\])\/\/.*$/, '$1')).join('\n').replace(/"(?:fees|all)\.[a-z_.]+"/g, '""')
  return FORBIDDEN.filter((w) => w.test(code)).map(String)
}
test('C0: no catalogue value in the operation code (RULE 0 §5 and §7): wordings, code schemes, currencies and periods are rule keys', () => {
  for (const f of ['op-contract.ts', 'op-fee-schedule-block.ts', 'op-rows.ts', 'op-index.ts']) expect(catalogueLiterals(fs.readFileSync(`${OPS}/${f}`, 'utf8')), f).toEqual([])
  // the scan is live: one planted literal is caught
  expect(catalogueLiterals(fs.readFileSync(`${OPS}/op-fee-schedule-block.ts`, 'utf8') + '\nconst planted = /\\bInternational\\b/;\n')).toEqual(['/international/i'])
})
test('C0: the operation\'s key set is closed and S1-Build registers the NEW keys before qualification', () => {
  const keys = O.fee.KEYS.map((k) => k.key)
  for (const k of Object.keys(NEW_KEYS_FROM_TODAYS_LITERALS)) expect(keys).toContain(k)
  expect(new Set(keys).size).toBe(keys.length)
  expect(O.ops.OPERATIONS.fee_schedule_block.keys).toStrictEqual(O.fee.KEYS)
})
test('C0: the container route and the gateway are wired: /ops-v1 answers, the gateway signs with its own key, the image hashes the operations', () => {
  const server = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  const gateway = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(server).toMatch(/url\.pathname === "\/ops-v1"[\s\S]*?runOp\(body, \{ build: CODE_SHA/)
  expect(gateway).toContain('const isOp = req.method === "POST" && url.pathname === "/ops-v1";')
  expect(gateway).toContain('if (!isStatus && !isRestart && !isOp && (req.method !== "POST"')
  // the gateway signs only an answer that names the request it forwarded (PC 06:16)
  expect(gateway).toMatch(/route === "\/ops-v1"\) \{[\s\S]*?requestFingerprint\(JSON\.parse\(new TextDecoder\(\)\.decode\(body\)\)\)[\s\S]*?OP_REQUEST_MISMATCH[\s\S]*?sign\(answer, this\.env\.READER_BURST_SIGNING_KEY\)/)
  // the operations are copied beside the readers, so the image's own code hash (s1999) covers them
  for (const f of ['op-contract.ts', 'op-fee-schedule-block.ts', 'op-rows.ts', 'op-index.ts']) expect(docker).toContain(`cloudflare/reader-burst/container/ops/${f}`)
  expect(docker).toMatch(/container\/ops\/op-index\.ts [^\n]*\.\/reader\/\n/)
  expect(server).toContain('import { runOp } from "./reader/op-index.ts"')
  expect(server).not.toMatch(/READER_BURST_SIGNING_KEY/)  // the container holds no key
})

// ---- the rolled-back comparison with today's parser ------------------------------------------------------------------------------------------------
test('equivalence: with the rule keys set to the values today\'s code holds, the operation reads every corpus document exactly as fee-schedule-etl does', () => {
  const docs = [...Object.entries(S3_FEE).map(([id, f]) => ({ id, keys: {}, doc: f.doc })), ...generate()]
  const outcomes = { read: 0, refused: 0 }, differences = []
  for (const d of docs) {
    const keys = { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...d.keys }
    const a = baselineRead(B, keys, d.doc), b = opRead(O.fee, O.rows, keys, d.doc)
    a.ok ? outcomes.read++ : outcomes.refused++
    const dd = diff(a, b)
    if (dd.length) differences.push({ id: d.id, dd })
  }
  expect(differences).toEqual([])
  expect(outcomes.read).toBeGreaterThan(150)
  expect(outcomes.refused).toBeGreaterThan(150)
})
test('UI-9: the 29 class (a) differences are only the global code row; with the fees-scoped row (today\'s pattern) there are none', () => {
  let globalDiffs = 0, scopedDiffs = 0
  for (const d of generate()) {
    const live = { ...EQUIVALENCE_RULES, ...d.keys }, scoped = { ...live, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS }
    if (diff(baselineRead(B, live, d.doc), opRead(O.fee, O.rows, live, d.doc)).length) { globalDiffs++; expect(JSON.stringify(d.doc), d.id).toMatch(/\b\d{6}[a-z]\b/) }
    if (diff(baselineRead(B, scoped, d.doc), opRead(O.fee, O.rows, scoped, d.doc)).length) scopedDiffs++
  }
  expect(globalDiffs).toBe(29)
  expect(scopedDiffs).toBe(0)
})
// The operation keeps a row of today's reading only when it is bound to its own proof (QA-1 07:06); every row today returns is either kept unchanged
// or excluded with a typed reason, and nothing is added or changed.
test('binding ledger: on the 442 documents the operation keeps a subset of today\'s rows, every other row excluded with a typed reason', async () => {
  const docs = [...Object.entries(S3_FEE).map(([id, f]) => ({ id, keys: {}, doc: f.doc })), ...generate()]
  const REASONS = new Set(['NO_PROVEN_HEADING', 'OTHER_AUDIENCE', 'OTHER_YEAR', 'OTHER_PERIOD', 'TABLE_END', 'ROW_CONTRADICTS_HEADING', 'PERIOD_CONTRADICTION',
    'AMBIGUOUS_AMOUNT', 'PERIOD_NOT_PRINTED_OR_PINNED', 'CROSS_BLOCK_BINDING'])
  const tally = {}
  for (const d of docs) {
    const keys = { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...d.keys }
    const legacy = baselineRead(B, keys, d.doc)
    const a = await answer(opRequest(O.contract, keys, d.doc, d.id))
    if (!legacy.ok) { expect(a.ok, d.id).toBe(false); continue }
    if (d.doc.type === 'text/html') { if (!a.ok) continue }  // HTML is read from its own tables only
    expect(a.ok, d.id).toBe(true)
    const today = legacy.rows.map((r) => `${r.code}|${r.amount}`)
    const kept = a.result.rows.map((r) => `${r.code}|${r.amount}`)
    for (const k of kept) expect(today, d.id).toContain(k)
    for (const r of legacy.rows) if (!kept.includes(`${r.code}|${r.amount}`)) {
      const x = a.result.excluded.find((e) => e.code === r.code)
      expect(x, `${d.id} ${r.code}`).toBeTruthy(); expect(REASONS.has(x.reason)).toBe(true); tally[x.reason] = (tally[x.reason] ?? 0) + 1
    }
    expect(a.unbacked_values, d.id).toEqual([])
  }
  console.log('binding exclusions on the corpus', JSON.stringify(tally))
})

// ---- PC 06:16 and QA-1 06:07 / 07:06 counterexamples --------------------------------------------------------------------------------------------------
test('PC 06:16: the signed answer is bound to the exact request; another job, item, evidence id or input gives another answer, and verifyFor refuses a crossed item', async () => {
  const req = await request('shared-header'), a = await answer(req)
  expect(await O.contract.verifyFor(a, req, KEY, BUILD)).toEqual({ ok: true })
  expect(await O.contract.verifyFor(await answer(req), req, KEY, BUILD)).toEqual({ ok: true })  // the same item replayed
  for (const mutate of [(r) => { r.job_id = 'job-2' }, (r) => { r.item_id = 'item-other' }, (r) => { r.evidence.evidence_id = 'ev-other' },
    (r) => { r.input.identity = 'reg-other' }, (r) => { r.input.schedule = { ...r.input.schedule, fee_year: 2028 } }]) {
    const other = structuredClone(req); mutate(other)
    const b = await answer(other)
    expect(O.contract.canonicalJson(b)).not.toBe(O.contract.canonicalJson(a))
    expect((await O.contract.verifyFor(a, other, KEY)).ok).toBe(false)  // the first answer cannot be claimed for the other request
  }
  expect((await O.contract.verifyFor(a, req, KEY, 'another-build')).reason).toBe('BUILD_MISMATCH')
})
test('PC 06:16: no silent page cap: a document longer than the page allowance is a typed TRUNCATED hold, never a partial signed read', async () => {
  const lines = ['2027 International tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Example Studies | 990001A | $13,000',
    'Bachelor of Sample Arts | 990002B | $13,000', 'Bachelor of Example Studies | 990001A | $14,500']
  const req = withText(await request('shared-header'), lines.join('\n')); req.input.schedule = { fee_year: 2027, fee_period: 'semester' }
  const one = await answer(req, { perPage: 4, maxPages: 1 })
  expect([one.ok, one.refusal, one.detail]).toEqual([false, 'TRUNCATED', 'pages 2, allowance 1'])
  const both = await answer(req, { perPage: 4, maxPages: 2 })
  expect(both.result.rows.map((r) => [r.code, r.amount])).toEqual([['990002B', 13000]])
  expect(both.result.skipped.differing_fees).toEqual(['990001A'])
  expect(both.spans.filter((x) => x.id === 'a0')[0].page).toBe(1)
})
// the digest a pinned period proof carries (QA-1 11:14): the dispatcher computes it from the stored registration, the operation recomputes it
const proofDigest = (source, identity, fee_year, period) => sha(O.contract.canonicalJson({ fee_year, identity, period, source }))
test('QA-1 06:07: split-2 binds the correct opener even when a neighbour has the same price; the code and the amount have their own spans', async () => {
  const { doc, keys } = generate().find((x) => x.id === 'split-2')
  const proof = { source: 'registration', digest: proofDigest('registration', 'reg-split-2', 2027, 'year'), period: 'year' }
  const req = withText(await request('shared-header', keys), doc.rows.join('\n')); req.input = { identity: 'reg-split-2', schedule: doc.schedule, period_proof: proof }
  req.rule_digest = sha(O.contract.canonicalJson(req.rules))
  const a = await answer(req)
  const row = a.result.rows.find((r) => r.code === '9960237')
  expect(row).toMatchObject({ code: '9960237', amount: 31500, year: 2027, period: 'year', period_source: 'pinned', period_proof: proof })
  const span = (id) => a.spans.find((s) => s.id === id)
  expect(span(row.code_span)).toMatchObject({ stream: 'rows', row: 10, text: doc.rows[10] })
  expect(span(row.span)).toMatchObject({ stream: 'rows', row: 11, text: doc.rows[11] })
  expect(a.unbacked_values).toEqual([])
})
test('PC 06:16: a split block prints no period, so without a pinned proof no fee is signed, whatever period the registration names', async () => {
  const { doc, keys } = generate().find((x) => x.id === 'split-2')
  for (const fee_period of ['year', 'semester']) {
    const req = withText(await request('shared-header', keys), doc.rows.join('\n')); req.input = { identity: 'reg-split-2', schedule: { ...doc.schedule, fee_period } }
    req.rule_digest = sha(O.contract.canonicalJson(req.rules))
    const a = await answer(req)
    expect(a.result.rows).toEqual([])
    expect(a.result.excluded.every((x) => x.reason === 'PERIOD_NOT_PRINTED_OR_PINNED')).toBe(true)
  }
  // a proof for another period than the registration's is no proof
  const req = withText(await request('shared-header', keys), doc.rows.join('\n'))
  req.input = { identity: 'reg-split-2', schedule: { ...doc.schedule, fee_period: 'semester' }, period_proof: { source: 'registration', digest: proofDigest('registration', 'reg-split-2', 2027, 'year'), period: 'year' } }
  req.rule_digest = sha(O.contract.canonicalJson(req.rules))
  expect((await answer(req)).result.rows).toEqual([])
})
// Guards: release 82 §3 and GOLD2 (S3-Build QA 21 Dec 2026 03:27, adopted): a pinned period stands only on the registration's own nonblank period;
// with it omitted, blank or whitespace, even a correct year proof signs no fee (an annual basis is never inferred from missing metadata)
test('QA 03:27: no registered period, no pinned period: omitted, blank and whitespace fee_period sign no split fee; each explicit period restores only its own', async () => {
  const { doc, keys } = generate().find((x) => x.id === 'split-2')
  const { fee_period: _drop, ...bare } = doc.schedule
  const run = async (schedule, period) => {
    const r = withText(await request('shared-header', keys), doc.rows.join('\n'))
    r.input = { identity: 'reg-split-2', schedule, ...(period ? { period_proof: { source: 'registration', digest: proofDigest('registration', 'reg-split-2', schedule.fee_year, period), period } } : {}) }
    r.rule_digest = sha(O.contract.canonicalJson(r.rules))
    return answer(r)
  }
  for (const schedule of [bare, { ...bare, fee_period: '' }, { ...bare, fee_period: '   ' }]) {
    for (const period of ['year', 'semester', null]) {
      const a = await run(schedule, period)
      expect(a.result.rows, `${JSON.stringify(schedule)} ${period}`).toEqual([])
      expect(a.result.excluded).toContainEqual(expect.objectContaining({ code: '9960237', reason: 'PERIOD_NOT_PRINTED_OR_PINNED' }))
    }
  }
  for (const period of ['year', 'semester']) {
    const a = await run({ ...bare, fee_period: period }, period)
    const row = a.result.rows.find((r) => r.code === '9960237')
    expect(row).toMatchObject({ amount: 31500, year: 2027, period, period_source: 'pinned' })
    expect(a.result.rows.every((r) => r.period === period)).toBe(true)
    const span = (id) => a.spans.find((s) => s.id === id)
    expect(span(row.span)).toMatchObject({ stream: 'rows', row: 11, text: doc.rows[11] })
  }
  // the qualifier never takes a pinned row on the year default
  const q = qualifyAnswer({ today: { ok: true, rows: [] }, answer: { ok: true, unbacked_values: [], result: { rows: [{ code: 'X', amount: 1, year: 2027, period: 'year', period_source: 'pinned', period_proof: { source: 'registration', digest: 'd', period: 'year' } }] }, spans: [] }, schedule: { fee_year: 2027 } })
  expect(q.blocks).toContain('PINNED_PERIOD_NOT_REGISTERED:X')
})
// Guards: UI-6 B C1 fees, a split period needs a named proof source (S3-Build QA-1 11:14, adopted and extended)
test('QA-1 11:14: a digest alone cannot prove a period: no source, a blank or unknown source, or a digest made for another registration, year or period', async () => {
  const { doc, keys } = generate().find((x) => x.id === 'split-2')
  const good = proofDigest('registration', 'reg-split-2', 2027, 'year')
  for (const period_proof of [
    { digest: sha('registration split-2 period'), period: 'year' },                     // QA-1's draft: no source
    { source: '', digest: good, period: 'year' }, { source: '   ', digest: good, period: 'year' },
    { source: 'manual', digest: proofDigest('manual', 'reg-split-2', 2027, 'year'), period: 'year' },
    { source: 'registration', digest: proofDigest('registration', 'reg-other', 2027, 'year'), period: 'year' },
    { source: 'registration', digest: proofDigest('registration', 'reg-split-2', 2026, 'year'), period: 'year' },
    { source: 'registration', digest: proofDigest('registration', 'reg-split-2', 2027, 'semester'), period: 'year' },
    { source: 'registration', digest: good.toUpperCase(), period: 'year' }]) {
    const r = withText(await request('shared-header', keys), doc.rows.join('\n'))
    r.input = { identity: 'reg-split-2', schedule: doc.schedule, period_proof }
    r.rule_digest = sha(O.contract.canonicalJson(r.rules))
    const a = await answer(r)
    expect(a.result.rows, JSON.stringify(period_proof)).toEqual([])
    expect(a.result.excluded).toContainEqual(expect.objectContaining({ code: '9960237', reason: 'PERIOD_NOT_PRINTED_OR_PINNED' }))
  }
})
// Guards: UI-6 B C1 fees, conflicts are decided within one proven scope (S3-Build QA-1 11:14)
test('QA-1 11:14: scope before conflicts: a code printed again under another audience is bound away, not a conflict; a same-scope conflict is still held', async () => {
  const keysOver = { 'fees.schedule_other_audience_patterns': ['domestic'] }
  const head = ['Fee schedule', '2027 International tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Example Studies | 990001A | $13,000', 'Bachelor of Sample Arts | 990002B | $13,000']
  const r = withText(await request('shared-header', keysOver), [...head, '2027 Domestic tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Sample Arts | 990002B | $27,000'].join('\n'))
  r.input = { identity: 'reg-qa', schedule: { fee_year: 2027, fee_period: 'semester' } }
  const a = await answer(r)
  expect(a.result.rows.map((x) => [x.code, x.amount])).toEqual([['990001A', 13000], ['990002B', 13000]])
  expect(a.result.excluded).toEqual([{ code: '990002B', row: 7, reason: 'OTHER_AUDIENCE' }])
  expect(a.result.skipped.differing_fees).toEqual([])
  expect(a.unbacked_values).toEqual([])
  // today's reading (kept for the comparison) still holds B as differing: the difference is returned for classification, never hidden
  const today = O.fee.readSchedule(O.fee.compileRules(r.rules.keys), [...head, '2027 Domestic tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Sample Arts | 990002B | $27,000'], [...head, '2027 Domestic tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Sample Arts | 990002B | $27,000'], r.input.schedule, true)
  expect(today.skipped.differing_fees).toEqual(['990002B'])
  // the same code with two amounts under one proven heading stays held
  const same = withText(await request('shared-header', keysOver), [...head, 'Bachelor of Example Studies | 990001A | $14,500'].join('\n'))
  same.input = { identity: 'reg-qa', schedule: { fee_year: 2027, fee_period: 'semester' } }
  const b = await answer(same)
  expect(b.result.rows.map((x) => x.code)).toEqual(['990002B'])
  expect(b.result.skipped.differing_fees).toEqual(['990001A'])
})
// QA-1 07:06 F1/F6/F11: fee year, audience and period belong to the same block, in every format
const SECOND = ['2027 Domestic tuition fees per semester', '2026 International tuition fees per semester', '2027 International tuition fees per year']
const asMarkdown = (lines) => lines.map((x) => (x.includes(' | ') ? `| ${x} |` : x)).join('\n')
const asHtml = (blocks) => '<html><body>' + blocks.map(([h, rows]) => `<p>${h}</p><table><tr><th>Course</th><th>CRICOS</th><th>Fee</th></tr>` +
  rows.map((r) => '<tr>' + r.split(' | ').map((c) => `<td>${c}</td>`).join('') + '</tr>').join('') + '</table>').join('') + '</body></html>'
for (const heading of SECOND) {
  for (const form of ['pdf', 'markdown', 'html']) {
    test(`QA-1 07:06: exclude a second fee block labelled "${heading}" (${form})`, async () => {
      const req = await request('shared-header', { 'fees.schedule_other_audience_patterns': ['domestic'] })
      const head = '2027 International tuition fees per semester', A = 'Bachelor of Example Studies | 990001A | $13,000', Bx = 'Bachelor of Sample Arts | 990002B | $27,000'
      const pdfLines = ['Fee schedule', head, 'Course | CRICOS | Fee', A, heading, 'Course | CRICOS | Fee', Bx]
      let r = withText(req, form === 'html' ? asHtml([[head, [A]], [heading, [Bx]]]) : form === 'markdown' ? asMarkdown(pdfLines) : pdfLines.join('\n'))
      r.evidence.content_type = form === 'html' ? 'text/html' : form === 'markdown' ? 'text/markdown' : 'application/pdf'
      r.input = { identity: 'reg-qa', schedule: { fee_year: 2027, fee_period: 'semester', ...(form === 'html' ? { header: 'CRICOS' } : {}) } }
      const a = await answer(r)
      expect(a.ok).toBe(true)
      expect(a.result.rows.map((x) => [x.code, x.amount, x.year, x.period])).toEqual([['990001A', 13000, 2027, 'semester']])
      expect(a.result.excluded.map((x) => x.code)).toEqual(['990002B'])
    })
  }
}
test('QA-1 07:06: an amount printed with another period\'s unit, and a row with two unlabelled amounts, are held, never read as the heading\'s period', async () => {
  const base = ['Fee schedule', '2027 International tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Example Studies | 990001A | $13,000']
  for (const [row, reason] of [['Bachelor of Sample Arts | 990002B | $27,000 / year', 'PERIOD_CONTRADICTION'], ['Bachelor of Sample Arts | 990002B | $27,000 | $42,000', 'AMBIGUOUS_AMOUNT']]) {
    const r = withText(await request('shared-header'), [...base, row].join('\n')); r.input = { identity: 'reg-qa', schedule: { fee_year: 2027, fee_period: 'semester' } }
    const a = await answer(r)
    expect(a.result.rows.map((x) => x.code)).toEqual(['990001A'])
    expect(a.result.excluded).toEqual([{ code: '990002B', row: 4, reason }])
  }
  // the registration's own amount header names the column: the amount read from that column is kept
  // (a column header naming another period than the registration's is itself a boundary, so this table is a per-year one)
  const r = withText(await request('shared-header'), ['2027 International tuition fees per year', 'Course | CRICOS | Annual fee | Total fee', 'Bachelor of Sample Arts | 990002B | $27,000 | $42,000'].join('\n'))
  r.input = { identity: 'reg-qa', schedule: { fee_year: 2027, fee_period: 'year', amount_header: 'Annual fee' } }
  expect((await answer(r)).result.rows.map((x) => [x.code, x.amount])).toEqual([['990002B', 27000]])
  r.input = { identity: 'reg-qa', schedule: { fee_year: 2027, fee_period: 'year', amount_header: 'Total fee' } }  // the header names the other column: held, never switched
  expect((await answer(r)).result.excluded).toEqual([{ code: '990002B', row: 2, reason: 'AMBIGUOUS_AMOUNT' }])
})
test('pinned stored evidence: the manifest pins the 36 registration and evidence pairs (34 copies), and the runner is exact, read-only and fails closed', () => {
  const m = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/fee_schedule_block/manifest.json', 'utf8'))
  expect(m.op).toBe('fee_schedule_block')
  expect(m.evidence.length).toBe(34)
  for (const e of m.evidence) { expect(Object.keys(e).sort()).toEqual(['evidence_id', 'sha256']); expect(e.sha256).toMatch(/^[0-9a-f]{64}$/) }
  expect(m.pairs.length).toBe(36)
  const ids = new Set(m.evidence.map((e) => e.evidence_id))
  const keyOf = (p) => `${p.evidence_id}|${p.registration}`
  expect(new Set(m.pairs.map(keyOf)).size).toBe(36)
  for (const p of m.pairs) {
    expect(ids.has(p.evidence_id)).toBe(true); expect(p.registration).toMatch(/^[0-9a-f]{64}$/)
    expect(m.evidence.find((e) => e.evidence_id === p.evidence_id).sha256).toBe(p.sha256)
  }
  expect(new Set(m.pairs.map((p) => p.evidence_id)).size).toBe(34)
  const runner = fs.readFileSync('cloudflare/reader-burst/test/c1/pinned-fee-compare.ts', 'utf8')
  for (const forbidden of [/\.insert\(/, /\.update\(/, /\.upsert\(/, /\.delete\(/, /\.upload\(/, /_apply|_register|_set_v1/]) expect(runner).not.toMatch(forbidden)
  // exact coverage and fail-closed exits stay; qualification is decided by qualifyAnswer on the operation's own answer (behaviour tested below)
  for (const must of ['coverage: "FAILED"', 'NOT_RUN: a format today\'s parser does not read', 'an error is never read as a missing value', 'await runOp(req',
    'qualifyAnswer({ today: a, answer: ans, legacyDiff: d, unregistered, schedule, source })', 'if (failures) Deno.exit(1)']) expect(runner).toContain(must)
  expect(runner).not.toContain('FORMAT_NOT_READ')
  expect(runner).not.toContain('spansBacked')
})
// Guards: UI-6 B C1 proof of the actual operation (S3-Build QA-1 11:14 evidence gate; G4 reason: the source-string check of the runner is replaced by behaviour)
test('QA-1 11:14 evidence gate: the final answer decides; a helper equal to today never qualifies a different final answer, a refusal or a missing proof', async () => {
  const lines = ['Fee schedule', '2027 International tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Example Studies | 990001A | $13,000', 'Bachelor of Sample Arts | 990002B | $13,000']
  const keysOver = { 'fees.schedule_other_audience_patterns': ['domestic'] }
  const doc = { type: 'application/pdf', schedule: { fee_year: 2027, fee_period: 'semester' } }
  const run = async (rowsIn) => { const r = withText(await request('shared-header', keysOver), rowsIn.join('\n')); r.input = { identity: 'reg-qa', schedule: doc.schedule }; return answer(r) }
  const todayOf = (rowsIn) => baselineRead(B, { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...keysOver }, { ...doc, rows: rowsIn })
  // equal: today and the operation keep the same two rows, every span is in the stored rows
  const a = await run(lines)
  expect(qualifyAnswer({ today: todayOf(lines), answer: a, schedule: doc.schedule, source: { rows: lines } })).toMatchObject({ qualifying: true, class: 'EQUAL', blocks: [] })
  // helper equal (no legacy difference), final answer different: a row today kept is missing with no typed exclusion: UNCLASSIFIED, never qualifying
  const dropped = { ...a, result: { ...a.result, rows: a.result.rows.slice(0, 1), excluded: [] } }
  expect(qualifyAnswer({ today: todayOf(lines), answer: dropped, legacyDiff: [], schedule: doc.schedule, source: { rows: lines } }))
    .toMatchObject({ qualifying: false, class: 'UNCLASSIFIED', deltas: [{ code: '990002B', today: 13000, c1: null, class: null }] })
  // an amount changed in the final answer is unclassified too
  const changed = { ...a, result: { ...a.result, rows: [a.result.rows[0], { ...a.result.rows[1], amount: 14000 }] } }
  expect(qualifyAnswer({ today: todayOf(lines), answer: changed, schedule: doc.schedule, source: { rows: lines } }).qualifying).toBe(false)
  // an unexpected refusal never qualifies, even with the helper equal; only a held read that today also did not read is the same outcome
  for (const refusal of ['RULE_KEY_MISSING', 'TRUNCATED', 'REQUEST_IDENTITY_MISSING', 'CONTENT_TYPE_UNSUPPORTED'])
    expect(qualifyAnswer({ today: todayOf(lines), answer: { ok: false, refusal }, legacyDiff: [], schedule: doc.schedule })).toMatchObject({ qualifying: false, class: 'REFUSED' })
  expect(qualifyAnswer({ today: { ok: false, reason: 'NO_TABLE_ROWS' }, answer: { ok: false, refusal: 'NO_MATCH' }, schedule: doc.schedule })).toMatchObject({ qualifying: true, class: 'BOTH_HELD' })
  // a missing proof, a span not in the stored copy, an unbacked value, an unregistered key or a differing helper port each block
  const noHeading = { ...a, result: { ...a.result, rows: a.result.rows.map((r) => ({ ...r, heading_span: undefined })) } }
  expect(qualifyAnswer({ today: todayOf(lines), answer: noHeading, schedule: doc.schedule, source: { rows: lines } }).blocks).toContain('MISSING_PROOF:990001A')
  expect(qualifyAnswer({ today: todayOf(lines), answer: a, schedule: doc.schedule, source: { rows: lines.map((l) => l.replace('$13,000', '$31,000')) } }).blocks).toContain('SPAN_NOT_IN_EVIDENCE:990001A')
  expect(qualifyAnswer({ today: todayOf(lines), answer: { ...a, unbacked_values: undefined }, schedule: doc.schedule, source: { rows: lines } }).blocks).toContain('UNBACKED_VALUES')
  expect(qualifyAnswer({ today: todayOf(lines), answer: a, unregistered: ['fees.x'], schedule: doc.schedule, source: { rows: lines } }).qualifying).toBe(false)
  expect(qualifyAnswer({ today: todayOf(lines), answer: a, legacyDiff: [{ path: '$.rows' }], schedule: doc.schedule, source: { rows: lines } }).blocks).toContain('LEGACY_HELPER_DIFFERS')
  // typed differences are classified for COORD-S1 and PC: a scope-before-conflict rescue, and a row the operation excludes with its reason
  const scoped = [...lines, '2027 Domestic tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Sample Arts | 990002B | $27,000']
  expect(qualifyAnswer({ today: todayOf(scoped), answer: await run(scoped), schedule: doc.schedule, source: { rows: scoped } }))
    .toMatchObject({ qualifying: true, class: 'CLASSIFIED', deltas: [{ code: '990002B', today: null, c1: 13000, class: 'SCOPE_BEFORE_CONFLICT' }] })
  const unit = [...lines.slice(0, 4), 'Bachelor of Sample Arts | 990002B | $13,000 / year']
  const u = qualifyAnswer({ today: todayOf(unit), answer: await run(unit), schedule: doc.schedule, source: { rows: unit } })
  expect(u.deltas).toEqual([{ code: '990002B', today: 13000, c1: null, class: 'EXCLUDED:PERIOD_CONTRADICTION' }])
})
