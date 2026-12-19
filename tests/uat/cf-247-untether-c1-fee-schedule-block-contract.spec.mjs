// Guards: UNTETHER-01 C1 (COORD-S1 UI-6 B, release 56): the container's fee-schedule block operation reads only by reader rule keys, holds no catalogue value (RULE 0 §5 and §7), returns a signed typed result whose every value has a source span, and reads what today's fee-schedule-etl reads (rolled-back comparison)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadBaseline, loadOps, EQUIVALENCE_RULES, NEW_KEYS_FROM_TODAYS_LITERALS, baselineRead, opRead, diff } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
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
  'shared-header': { spans: [{ id: 'r0', kind: 'line', stream: 'rows', row: 3, text: 'Bachelor of Example Studies | 990001A | $13,000' },
    { id: 'r1', kind: 'line', stream: 'rows', row: 4, text: 'Bachelor of Sample Arts | 990002B | $13,000' },
    { id: 'year', kind: 'line', stream: 'headings', row: 0, text: 'Fee schedule\n2027 International tuition fees per semester' }], refusals: [] },
  'conflicting-A': { spans: [{ id: 'r0', kind: 'line', stream: 'rows', row: 4, text: 'Bachelor of Sample Arts | 990002B | $13,000' },
    { id: 'year', kind: 'line', stream: 'headings', row: 0, text: 'Fee schedule\n2027 International tuition fees per semester' }],
    negativeOracle: { values: [['B', 13000, 'semester', 2027]], refusals: [['A', 'differing_fees']] } },
}
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const hmac = (m) => crypto.createHmac('sha256', KEY).update(m).digest('hex')

async function request(fixture, keysOver = {}) {
  const doc = S3_FEE[fixture].doc
  const text = doc.rows.join('\n')
  const rules = { field: 'fees', keys: { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': ['^[0-9]{6}[0-9A-Z]$'], ...keysOver } }
  return { op: 'fee_schedule_block', op_version: 1, evidence: { sha256: sha(text), content_type: 'application/pdf', text }, rules,
    rule_digest: sha(O.contract.canonicalJson(rules)), input: { schedule: doc.schedule } }
}
// the container's answer (PDF rows handed in as the row stream, the way ops/op-rows.ts pdfRows gives them), signed as the gateway signs it
async function answer(req) {
  const rowsDoc = { numPages: 1, getPage: async () => ({ getTextContent: async () => ({ items: req.evidence.text.split('\n').flatMap((line, i) =>
    line.split(' | ').map((s, x) => ({ str: s, transform: [1, 0, 0, 1, x * 100, 1000 - i * 10] }))) }) }) }
  const r = await O.ops.runOp({ ...req, evidence: { ...req.evidence, text: undefined, bytes_b64: Buffer.from(req.evidence.text).toString('base64') } },
    { build: BUILD, maxBytes: 1 << 20, maxPages: 10, pdf: async () => rowsDoc })
  return O.contract.sign(r, KEY)
}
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
      ['range-not-a-pair', (r) => { r.rules.keys['fees.schedule_amount_range'] = [1]; r.rule_digest = sha(O.contract.canonicalJson(r.rules)) }]]) {
      const r = await request(fixture); mutate(r)
      if ((await answer(r)).ok) invalidInputsAccepted.push(name)
    }
    const spanText = (id) => a.spans.find((s) => s.id === id)?.text ?? ''
    return { pinnedBinding, actualBinding, signedBytes, replayBytes, signatureVerified: verified(a), sideEffects, probes, invalidInputsAccepted,
      pinnedSpans: PINNED[fixture].spans, actualSpans: a.spans ?? [],
      // a value is backed when its span re-sliced from the row stream prints the code and the amount
      unbackedValues: [...(a.unbacked_values ?? []), ...(a.result?.rows ?? []).filter((v) => { const rows = req.evidence.text.split('\n'); const s = a.spans.find((x) => x.id === v.span)
        return !s || rows[s.row] !== s.text || !spanText(v.span).includes(v.code) }).map((v) => v.code)],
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
  expect(gateway).toMatch(/route === "\/ops-v1"\) return Response\.json\(await sign\(await r\.json\(\), this\.env\.READER_BURST_SIGNING_KEY\)/)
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
    const keys = { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': ['^[0-9]{6}[0-9A-Z]$'], ...d.keys }
    const a = baselineRead(B, keys, d.doc), b = opRead(O.fee, O.rows, keys, d.doc)
    a.ok ? outcomes.read++ : outcomes.refused++
    const dd = diff(a, b)
    if (dd.length) differences.push({ id: d.id, dd })
  }
  expect(differences).toEqual([])
  expect(outcomes.read).toBeGreaterThan(150)
  expect(outcomes.refused).toBeGreaterThan(150)
})
test('ledger class (a): with the live global all.cricos_code_patterns the only differences are codes ending in a lower-case letter', () => {
  const differing = []
  for (const d of generate()) {
    const keys = { ...EQUIVALENCE_RULES, ...d.keys }
    if (diff(baselineRead(B, keys, d.doc), opRead(O.fee, O.rows, keys, d.doc)).length) differing.push(d)
  }
  expect(differing.length).toBeGreaterThan(0)
  for (const d of differing) expect(JSON.stringify(d.doc), d.id).toMatch(/\b\d{6}[a-z]\b/)
})
test('pinned stored evidence: the manifest pins every fee schedule copy read in the last 30 days, by evidence id and SHA-256 only', () => {
  const m = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/fee_schedule_block/manifest.json', 'utf8'))
  expect(m.op).toBe('fee_schedule_block')
  expect(m.evidence.length).toBeGreaterThan(0)
  for (const e of m.evidence) { expect(Object.keys(e).sort()).toEqual(['evidence_id', 'sha256']); expect(e.sha256).toMatch(/^[0-9a-f]{64}$/) }
  const runner = fs.readFileSync('cloudflare/reader-burst/test/c1/pinned-fee-compare.ts', 'utf8')
  for (const forbidden of [/\.insert\(/, /\.update\(/, /\.upsert\(/, /\.delete\(/, /\.upload\(/, /_apply|_register|_set_v1/]) expect(runner).not.toMatch(forbidden)
})
