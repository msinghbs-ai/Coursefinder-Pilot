// Guards: UNTETHER-01 C1 (COORD-S1 UI-6 B, release 56) operation 2: the container's term-date join reads a course page's own section only by reader rule keys (month names and day suffixes are configuration; RULE 0 §5 and §7), never infers a day from a month (Rule B), returns a signed typed result with source spans, and answers exactly as security.course_section_term_proof_v1 (rolled-back comparison)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { S3_TERM, DATE_FORMATS, ENGLISH } from '../../cloudflare/reader-burst/test/c1/term-corpus.mjs'
import { BASELINE_FUNCTION, pickedCases, inputDigest, opProof } from '../../cloudflare/reader-burst/test/c1/term-compare.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
const BUILD = 'test-build-0002'
let O
test.beforeAll(async () => { O = await loadOps() })

// ---- S3-Build QA-1 C1 draft (registerC1), term_date_join case, adopted as written -------------------------------------------------------------------
const cases = [['term_date_join', 'month-format', [['T1', '2027-03', null]], 'wrong-month']]
// independently pinned expectations (written by hand from the fixture pages)
const PINNED = {
  'month-format': { spans: [{ id: 'section', kind: 'line', stream: 'lines', row: 1, text: 'Example section for international applicants' },
    { id: 't0', kind: 'line', stream: 'lines', row: 3, text: 'T1 — March' }] },
  'wrong-month': { spans: [], negativeOracle: { values: [], refusals: [['T1', 'different_start']] } },
}
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const hmac = (m) => crypto.createHmac('sha256', KEY).update(m).digest('hex')
async function request(fixture, keysOver = {}) {
  const f = S3_TERM[fixture]
  const rules = { field: 'intakes', keys: { ...ENGLISH, 'intakes.course_section_layout': f.layout, 'intakes.date_formats': DATE_FORMATS, ...keysOver } }
  return { op: 'term_date_join', op_version: 1, evidence: { sha256: sha(f.text), content_type: 'text/plain', text: f.text }, rules,
    rule_digest: sha(O.contract.canonicalJson(rules)), input: f.input }
}
const answer = async (req) => O.contract.sign(await O.ops.runOp(req, { build: BUILD, maxBytes: 1 << 20, maxPages: 1 }), KEY)
const verified = (a) => { const { signature, ...rest } = a; return signature === hmac('ss-reader-op-result-v1\n' + O.contract.canonicalJson(rest)) }

async function runPinned(op, fixture) {
  const sideEffects = []
  const realFetch = globalThis.fetch, realWrite = fs.writeFileSync
  globalThis.fetch = (...a) => { sideEffects.push(['fetch', String(a[0])]); throw Error('no network') }
  fs.writeFileSync = (...a) => { sideEffects.push(['write', String(a[0])]); throw Error('no writes') }
  try {
    const req = await request(fixture)
    const a = await answer(req)
    const signedBytes = Buffer.from(O.contract.canonicalJson(a)), replayBytes = Buffer.from(O.contract.canonicalJson(await answer(req)))
    const pinnedBinding = { op, evidenceDigest: req.evidence.sha256, ruleDigest: req.rule_digest, build: BUILD }
    const actualBinding = { op: a.op, evidenceDigest: a.evidence_sha256, ruleDigest: a.rule_digest, build: a.build }
    const probes = []
    const ce = await request(fixture); ce.evidence.text = ce.evidence.text.replace('Start dates', 'Start  dates')
    if ((await answer(ce)).refusal === 'EVIDENCE_HASH_MISMATCH') probes.push('changed-evidence')
    const cr = await request(fixture); cr.rules.keys['intakes.date_formats'] = ['YYYY']
    if ((await answer(cr)).refusal === 'RULE_DIGEST_MISMATCH') probes.push('changed-rules')
    { const m = structuredClone(a); m.result.hold = m.result.hold ? null : 'different_start'; if (!verified(m)) probes.push('changed-result') }
    { const m = structuredClone(a); m.spans = m.spans.length ? m.spans.map((s) => ({ ...s, row: s.row + 1 })) : [{ id: 'x', kind: 'line', stream: 'lines', row: 0, text: '' }]; if (!verified(m)) probes.push('changed-span') }
    { const m = structuredClone(a); m.build = 'another-build'; if (!verified(m) && m.build !== pinnedBinding.build) probes.push('wrong-build') }
    if ((await answer(await request(fixture, { 'intakes.not_a_registered_key': ['x'] }))).refusal === 'RULE_KEY_UNKNOWN') probes.push('unknown-key')
    const mk = await request(fixture); delete mk.rules.keys['all.month_names']; mk.rule_digest = sha(O.contract.canonicalJson(mk.rules))
    if ((await answer(mk)).refusal === 'RULE_KEY_MISSING') probes.push('missing-key')
    const invalidInputsAccepted = []
    const redigest = (r) => { r.rule_digest = sha(O.contract.canonicalJson(r.rules)) }
    for (const [name, mutate] of [['op-version', (r) => { r.op_version = 9 }], ['content-type', (r) => { r.evidence.content_type = 'application/pdf' }],
      ['eleven-months', (r) => { r.rules.keys['all.month_names'] = r.rules.keys['all.month_names'].slice(1); redigest(r) }],
      ['layout-not-a-list', (r) => { r.rules.keys['intakes.course_section_layout'] = 'open=x'; redigest(r) }],
      ['month-format-not-a-month', (r) => { r.rules.keys['intakes.course_section_layout'] = [...r.rules.keys['intakes.course_section_layout'], 'month_format=DD Month']; redigest(r) }],
      ['start-not-a-date', (r) => { r.input = { ...r.input, start: 'March 2027' } }]]) {
      const r = await request(fixture); mutate(r)
      const x = await answer(r)
      if (x.ok && x.result?.hold === null) invalidInputsAccepted.push(name)
    }
    const lines = req.evidence.text.split('\n')
    return { pinnedBinding, actualBinding, signedBytes, replayBytes, signatureVerified: verified(a), sideEffects, probes, invalidInputsAccepted,
      pinnedSpans: PINNED[fixture].spans, actualSpans: a.spans ?? [],
      unbackedValues: [...(a.unbacked_values ?? []), ...(a.result?.rows ?? []).filter((v) => { const s = a.spans.find((x) => x.id === v.span); return !s || lines[s.row] !== s.text || !s.text.includes(v.term) }).map((v) => v.term)],
      values: (a.result?.rows ?? []).map((v) => [v.term, v.month, v.day]),
      refusals: a.result?.hold ? req.input.terms.map((t) => [t, a.result.hold]) : [],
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

// ---- the shared contract and the comparison -------------------------------------------------------------------------------------------------------
const FORBIDDEN = [/january|february|march|april|june|july|august|september|october|november|december/i, /\bsemester\b|\btrimester\b|\bmidyear\b/i,
  /international/i, /cricos/i, /"st"|"nd"|"rd"/, // "th" stays: it is the to_char pattern suffix, not a word
  /\\d\{6\}/]
function catalogueLiterals(source) {
  const code = source.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').map((l) => l.replace(/(^|[^:"'\\])\/\/.*$/, '$1')).join('\n').replace(/"(?:intakes|all)\.[a-z_.]+"/g, '""')
  return FORBIDDEN.filter((w) => w.test(code)).map(String)
}
test('C0: no month name, term, day suffix or code scheme in the operation code (RULE 0 §5 and §7); a planted one is caught', () => {
  expect(catalogueLiterals(fs.readFileSync(`${OPS}/op-term-date-join.ts`, 'utf8'))).toEqual([])
  expect(catalogueLiterals(fs.readFileSync(`${OPS}/op-index.ts`, 'utf8'))).toEqual([])
  expect(catalogueLiterals(fs.readFileSync(`${OPS}/op-term-date-join.ts`, 'utf8') + '\nconst planted = "March";\n').length).toBe(1)
})
test('C0: the operation is wired into /ops-v1 and the image (its code hash covers it), with a closed key set naming the NEW month keys', () => {
  expect(O.ops.OPERATIONS.term_date_join.keys.map((k) => k.key)).toEqual(['intakes.course_section_layout', 'intakes.date_formats', 'all.month_names', 'all.month_abbreviations', 'all.day_ordinal_suffixes'])
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toMatch(/container\/ops\/op-term-date-join\.ts \.\/reader\/\n/)
})
test('Rule B: a month-only row proves the start only when it is the start\'s own month, and no day is inferred (day stays null)', async () => {
  const a = await answer(await request('month-format'))
  expect(a.result.rows).toEqual([{ term: 'T1', month: '2027-03', day: null, month_only: true, span: 't0' }])
  const noFormat = await request('month-format', { 'intakes.course_section_layout': S3_TERM['month-format'].layout.filter((x) => !x.startsWith('month_format')) })
  expect((await answer(noFormat)).result).toEqual({ hold: 'unproved_date', rows: [] })
})
test(`equivalence: every corpus page gives the same answer as ${BASELINE_FUNCTION.name} (md5 ${BASELINE_FUNCTION.md5}), inputs checked by md5`, () => {
  const base = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/term_date_join/baseline.json', 'utf8'))
  const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
  const picked = pickedCases()
  expect(base.length).toBe(picked.length)
  const holds = new Set(), differences = []
  picked.forEach((c, i) => {
    const b = base[i], d = inputDigest(c)
    expect([b.id, b.h, b.x, b.p]).toEqual([c.id, d.h, d.x, d.p])
    const o = opProof(O.term, c)
    holds.add(o.hold)
    if (canon(o) !== canon(b.r)) differences.push({ id: c.id, db: b.r, op: o })
  })
  expect(differences).toEqual([])
  // the corpus reaches every outcome the database function gives
  for (const h of [null, 'unproved_date', 'different_start', 'invalid_scope', 'missing_term', 'identity_or_table', 'contradiction', 'unknown_row', 'missing_boundary']) expect(holds).toContain(h)
})
