// Guards: UNTETHER-01 C1 (COORD-S1 UI-6 B, release 56 and 60; PC 06:16; QA-1 06:07) operation 2: the container's term-date join reads a course page's own section only by reader rule keys (month names and day suffixes are configuration; RULE 0 §5 and §7), takes only real Gregorian starts, never invents a day (Rule B), refuses ambiguous month names and the wrong field, binds its signed result to the exact request with identity and row spans, and answers exactly as security.course_section_term_proof_v1 (rolled-back comparison)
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
    { id: 'code', kind: 'line', stream: 'lines', row: 5, text: '990001A' }, { id: 't0', kind: 'line', stream: 'lines', row: 3, text: 'T1 — March' }] },
  'wrong-month': { spans: [], negativeOracle: { values: [], refusals: [['T1', 'different_start']] } },
}
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const hmac = (m) => crypto.createHmac('sha256', KEY).update(m).digest('hex')
async function request(fixture, keysOver = {}) {
  const f = S3_TERM[fixture]
  const rules = { field: 'intakes', keys: { ...ENGLISH, 'intakes.course_section_layout': f.layout, 'intakes.date_formats': DATE_FORMATS, ...keysOver } }
  return { op: 'term_date_join', op_version: 1, job_id: 'job-1', item_id: 'item-' + fixture,
    evidence: { evidence_id: 'ev-' + fixture, sha256: sha(f.text), content_type: 'text/plain', text: f.text }, rules,
    rule_digest: sha(O.contract.canonicalJson(rules)), input: { offering: 'offering-' + fixture, ...f.input } }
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
      ['start-not-a-date', (r) => { r.input = { ...r.input, start: 'March 2027' } }], ['start-not-a-real-day', (r) => { r.input = { ...r.input, start: '2027-03-99' } }],
      ['no-offering', (r) => { delete r.input.offering }], ['no-job', (r) => { delete r.job_id }], ['no-item', (r) => { r.item_id = '' }],
      ['wrong-field', (r) => { r.rules.field = 'fees'; redigest(r) }],
      ['ambiguous-month-name', (r) => { r.rules.keys['all.month_names'] = r.rules.keys['all.month_names'].map((m, i) => (i === 1 ? 'March' : m)); redigest(r) }]]) {
      const r = await request(fixture); mutate(r)
      const x = await answer(r)
      if (x.ok && x.result?.hold === null) invalidInputsAccepted.push(name)
    }
    const lines = req.evidence.text.split('\n')
    return { pinnedBinding, actualBinding, signedBytes, replayBytes, signatureVerified: verified(a), sideEffects, probes, invalidInputsAccepted,
      pinnedSpans: PINNED[fixture].spans, actualSpans: a.spans ?? [],
      unbackedValues: [...(a.unbacked_values ?? []), ...(a.result?.rows ?? []).filter((v) => { const s = a.spans.find((x) => x.id === v.span); return !s || lines[s.row] !== s.text || !s.text.includes(v.term) }).map((v) => v.term),
        ...(a.result?.code ? [a.spans.find((x) => x.id === a.result.code_span)].filter((s) => !s || lines[s.row] !== a.result.code).map(() => a.result.code) : [])],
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
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toMatch(/container\/ops\/op-term-date-join\.ts [^\n]*\.\/reader\/\n/)
})
test('Rule B: a month-only row proves the start only when it is the start\'s own month, and no day is inferred (day stays null)', async () => {
  const a = await answer(await request('month-format'))
  expect(a.result.rows).toEqual([{ term: 'T1', month: '2027-03', day: null, month_only: true, span: 't0' }])
  const noFormat = await request('month-format', { 'intakes.course_section_layout': S3_TERM['month-format'].layout.filter((x) => !x.startsWith('month_format')) })
  expect((await answer(noFormat)).result).toEqual({ hold: 'unproved_date', offering: 'offering-month-format', rows: [] })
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

// ---- PC 06:16 and QA-1 06:07 counterexamples ------------------------------------------------------------------------------------------------------
test('PC 06:16: another job, evidence id or start under the same bytes and rules gives another answer; verifyFor refuses a crossed item', async () => {
  const req = await request('month-format'), a = await answer(req)
  expect(await O.contract.verifyFor(a, req, KEY, BUILD)).toEqual({ ok: true })
  for (const mutate of [(r) => { r.job_id = 'job-2' }, (r) => { r.evidence.evidence_id = 'ev-2' }, (r) => { r.input.start = '2027-03-25' }, (r) => { r.input.offering = 'offering-2' }]) {
    const other = structuredClone(req); mutate(other)
    expect(O.contract.canonicalJson(await answer(other))).not.toBe(O.contract.canonicalJson(a))
    expect((await O.contract.verifyFor(a, other, KEY)).ok).toBe(false)
  }
})
test('PC 06:16: a start that is not a real day (2027-03-99) is invalid_scope, never a month-only proof', async () => {
  const r = await request('month-format'); r.input = { ...r.input, start: '2027-03-99' }
  expect((await answer(r)).result).toEqual({ hold: 'invalid_scope', offering: 'offering-month-format', rows: [] })
})
// QA-1 06:07, adopted: Rule B, no invented day or invalid calendar join (29 February 2028 is the passing control)
for (const [printed, start, formats, hold] of [
  ['March 2027', '2027-03-01', ['FMMonth YYYY'], 'unproved_date'],
  ['February', '2027-02-29', DATE_FORMATS, 'invalid_scope'],
  ['March', '2027-03-32', DATE_FORMATS, 'invalid_scope'],
]) {
  test('QA-1 06:07: hold ' + printed + ' against ' + start, async () => {
    const r = await request('month-format', { 'intakes.date_formats': formats })
    r.input = { ...r.input, start }
    r.evidence.text = r.evidence.text.replace('T1 — March', 'T1 — ' + printed)
    r.evidence.sha256 = sha(r.evidence.text)
    expect((await answer(r)).result).toEqual({ hold, offering: 'offering-month-format', rows: [] })
  })
}
test('QA-1 06:07: 29 February 2028 is a real start and proves a dated row (control)', async () => {
  const r = await request('month-format'); r.input = { ...r.input, start: '2028-02-29' }
  r.evidence.text = r.evidence.text.replace('T1 — March', 'T1 — 29 February 2028'); r.evidence.sha256 = sha(r.evidence.text)
  expect((await answer(r)).result.rows).toEqual([{ term: 'T1', month: '2028-02', day: 29, month_only: false, span: 't0' }])
})
test('QA-1 06:07: a month list that lets one printed name mean two months is refused, never guessed', async () => {
  const r = await request('month-format', { 'all.month_names': ENGLISH['all.month_names'].map((m, i) => (i === 1 ? 'March' : m)) })
  r.input = { ...r.input, start: '2027-02-01' }
  const a = await answer(r)
  expect([a.ok, a.refusal, a.key]).toEqual([false, 'RULE_VALUE_INVALID', 'all.month_names'])
})
test('QA-1 06:07: a term request under the fees field is refused at dispatch', async () => {
  const r = await request('month-format'); r.rules.field = 'fees'; r.rule_digest = sha(O.contract.canonicalJson(r.rules))
  expect((await answer(r)).refusal).toBe('RULE_FIELD_MISMATCH')
})
test('QA-1 06:07: every positive proof of the corpus has an identity span printing its code, re-sliced from the page', async () => {
  let positives = 0
  for (const c of pickedCases()) {
    const rules = { field: 'intakes', keys: { ...ENGLISH, 'intakes.course_section_layout': c.layout, 'intakes.date_formats': c.formats } }
    const req = { op: 'term_date_join', op_version: 1, job_id: 'job-c', item_id: 'item-' + c.id, evidence: { evidence_id: 'ev-' + c.id, sha256: sha(c.text), content_type: 'text/plain', text: c.text },
      rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { offering: 'offering-' + c.id, ...c.input } }
    const a = await answer(req)
    if (a.result?.hold !== null) continue
    positives++
    const lines = c.text.split(/\r?\n/).map((x) => x.replace(/^ +| +$/g, ''))
    const s = a.spans.find((x) => x.id === a.result.code_span)
    expect(lines[s.row], c.id).toBe(c.input.code)
    expect(a.unbacked_values).toEqual([])
  }
  expect(positives).toBe(14)
})

// ---- S3-Build QA-1 11:14: the pinned term comparison is decided by the dispatched answer, never by the helper (draft adopted as written) ----------
// Guards: UI-6 B C1 term comparison must fail on a refused operation
function registerPinnedTerm(runLedger) {
  test('a dispatch refusal cannot qualify a matching helper proof', async () => {
    const f = S3_TERM['month-format']
    const c = { ...f.input, text: f.text, layout: f.layout, formats: DATE_FORMATS,
      evidence_id: 'fixture', evidence_sha256: sha(f.text), intake_id: 'intake-1', today: { hold: null, proof: {
        section: 'Example section for international applicants', code: '990001A',
        rows: [{ term: 'T1', line: 4, quote: 'T1 — March', month_only: true }] } } }
    const bad = structuredClone(ENGLISH)
    bad['all.month_names'][11] = 'March'
    const failed = await runLedger([c], bad)
    expect(failed.status).toBe(1)
    expect(failed.row).toMatchObject({ equal: false, backed: false,
      answer: { refusal: 'RULE_VALUE_INVALID' } })
    const good = await runLedger([c], ENGLISH)
    expect(good.status).toBe(0)
    expect(good.row.answer.result.rows[0].day).toBeNull()
    expect(good.row.answer.spans.map(s => [s.id, s.row]))
      .toEqual([['section', 1], ['code', 5], ['t0', 3]])
  })
}
// the test adapter: the cases and month keys go to the runner, pinned by their own manifest (PC 22 Dec 10:16, R133: a run is never unpinned);
// back come its exit status and its single ledger row
registerPinnedTerm(async (cases, keys) => {
  const { runLedger, pinManifest } = await import('../../cloudflare/reader-burst/test/c1/pinned-term-compare.mjs')
  const r = await runLedger(cases, keys, { O, pinned: await pinManifest(cases, keys) })
  return { status: r.status, row: r.rows[0] }
})
// Guards: UI-6 B C1 term comparison pins the whole case set before comparing (S3-Build QA-1 11:14)
test('QA-1 11:14: the case set is checked whole before anything is compared; a different set from the pinned one never runs', async () => {
  const { runLedger, caseSet, pinManifest } = await import('../../cloudflare/reader-burst/test/c1/pinned-term-compare.mjs')
  const f = S3_TERM['month-format']
  const c = { ...f.input, text: f.text, layout: f.layout, formats: DATE_FORMATS, evidence_id: 'fixture', evidence_sha256: sha(f.text), intake_id: 'intake-1',
    today: { hold: null, proof: { section: 'Example section for international applicants', code: '990001A', rows: [{ term: 'T1', line: 4, quote: 'T1 — March', month_only: true }] } } }
  const { today, ...noToday } = c
  const pin = await pinManifest([c], ENGLISH)
  for (const cases of [[], [noToday], [c, { ...c }]]) expect((await runLedger(cases, ENGLISH, { O, pinned: pin })).status).toBe(2)
  const set = caseSet([c])
  expect(set.ok).toBe(true)
  expect((await runLedger([c], ENGLISH, { O, pinned: pin })).status).toBe(0)
  expect((await runLedger([c], ENGLISH, { O, pinned: '0'.repeat(64) })).status).toBe(2)
  // a different hold from today's, or today's proof with another line, is a difference even when the dispatch succeeded (each pinned as it is)
  const differ = async (x) => (await runLedger([x], ENGLISH, { O, pinned: await pinManifest([x], ENGLISH) })).status
  expect(await differ({ ...c, today: { hold: 'different_start' } })).toBe(1)
  expect(await differ({ ...c, today: { ...c.today, proof: { ...c.today.proof, rows: [{ ...c.today.proof.rows[0], line: 5 }] } } })).toBe(1)
})
