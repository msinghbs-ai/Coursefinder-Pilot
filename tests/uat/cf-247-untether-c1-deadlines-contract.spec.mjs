// Guards: UNTETHER-01 C1 (COORD-S1 UI-10 order 2; UI-6 B proof; PC 06:16 binding; QA-1 06:07 and 11:14) the term-row deadline and central deadline join
// operations: the container reads a course page's term rows and a central key-dates page only by reader rule keys (intakes.term_row_layout,
// intakes.central_term_layout, intakes.date_formats, the month keys; RULE 0 §5 and §7), gives today's answer from security.term_rows_read_v1,
// term_rows_select_v1, central_term_dates_v1 and central_term_relative_dates_v1 on every invented fixture (deadline-goldens.json, recorded by the read-only
// SELECT of deadline-corpus.mjs goldenSql), joins an intake as d74_deadline_central_proofs_v1 does, points every value to its printed line, and is bound
// to the exact request.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { TERM_ROW_CASES, CENTRAL_CASES, CENTRAL_JOINS, ENGLISH, DATE_FORMATS, goldenSql } from '../../cloudflare/reader-burst/test/c1/deadline-corpus.mjs'

const GOLD = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/deadline-goldens.json', 'utf8'))
const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
const BUILD = 'test-build-0003'
let O
test.beforeAll(async () => { O = await loadOps() })
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const hmac = (m) => crypto.createHmac('sha256', KEY).update(m).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
const ws = (s) => String(s).replace(/[ \t\n\r\f\v]+/g, ' ')

function req(op, field, keyName, layout, text, input, id = 'x') {
  const rules = { field, keys: { ...ENGLISH, [keyName]: layout, 'intakes.date_formats': DATE_FORMATS } }
  return { op, op_version: 1, job_id: 'job-1', item_id: 'item-' + id, evidence: { evidence_id: 'ev-' + id, sha256: sha(text), content_type: 'text/plain', text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input }
}
const answer = async (r) => O.contract.sign(await O.ops.runOp(r, { build: BUILD, maxBytes: 1 << 20, maxPages: 1 }), KEY)
const verified = (a) => { const { signature, ...rest } = a; return signature === hmac('ss-reader-op-result-v1\n' + O.contract.canonicalJson(rest)) }
const termRowReq = ([id, layout, text, year, terms, start]) => req('term_row_deadline', 'intakes', 'intakes.term_row_layout', layout, text, { offering: 'off-' + id, terms, year, start }, id)
const centralReq = ([id, layout, text, year], extra = {}) => req('central_deadline_join', 'intakes', 'intakes.central_term_layout', layout, text, { year, ...extra }, id)
/** The dispatched answer in the database function's shape, from its spans re-sliced from the text (never from a helper). */
function termRowProjection(a, text) {
  const r = a.result
  if (r.hold !== null) return { hold: r.hold, ...(r.quote ? { quote: r.quote } : {}) }
  const lines = text.split(/\r?\n/).map((x) => x.replace(/^ +| +$/g, ''))
  const span = (id) => a.spans.find((s) => s.id === id)
  return { hold: null, deadline: r.deadline, start_source: r.start_source, rows: r.rows.map((x) => {
    const s = span(x.span)
    expect(lines[s.row]).toBe(s.text)  // the span re-slices from the stored text
    const { span: _s, ...vals } = x
    return { ...vals, line: s.row + 1, quote: ws(s.text) }
  }) }
}

test('the golden answers were recorded from today\'s functions on exactly these fixtures', () => {
  // the corpus and the goldens move together: every case has its recorded answer and nothing else is recorded
  expect(Object.keys(GOLD).sort()).toEqual([...TERM_ROW_CASES.map((c) => 'term_row:' + c[0]), ...CENTRAL_CASES.map((c) => 'central:' + c[0])].sort())
  const q = goldenSql()
  for (const f of ['security.term_rows_select_v1(security.term_rows_read_v1(', 'security.term_row_layout_v1(tr.lay)', 'security.central_term_dates_v1(ce.txt, security.reader_layout_v1(ce.lay)'])
    expect(q).toContain(f)
  expect(q).not.toMatch(/\b(insert|update|delete|from pipeline\.|from catalogue\.)\b/i)
})

for (const c of TERM_ROW_CASES) test(`term_row_deadline equals today: ${c[0]}`, async () => {
  const a = await answer(termRowReq(c))
  expect(a.ok).toBe(true)
  expect(verified(a)).toBe(true)
  expect(a.unbacked_values).toEqual([])
  const today = GOLD['term_row:' + c[0]]
  // the dispatcher's own pre-check (a term the layout does not name) is named for what it is; the database's reading would say invalid_scope
  if (c[0] === 'label-unsupported') { expect(today).toEqual({ hold: 'invalid_scope' }); expect(a.result.hold).toBe('term_label_unsupported'); return }
  expect(canon(termRowProjection(a, c[2]))).toBe(canon(today))
})

for (const c of CENTRAL_CASES) test(`central_deadline_join equals today: ${c[0]}`, async () => {
  const a = await answer(centralReq(c))
  expect(a.ok).toBe(true)
  expect(verified(a)).toBe(true)
  expect(a.unbacked_values).toEqual([])
  const lines = c[2].split(/\r?\n/).map((x) => x.replace(/^ +| +$/g, ''))
  for (const s of a.spans) expect(lines[s.row]).toBe(s.text)
  expect(canon(a.result.dated.map(({ spans, ...d }) => d))).toBe(canon(GOLD['central:' + c[0]]))
  expect(a.result.hold).toBe(GOLD['central:' + c[0]].length ? null : 'no_dated_terms')
})

// hand-written from the fixture pages, independently of the code
const JOIN_WANT = [{ deadline: '2027-01-15' }, { deadline: '2027-04-30' }, { hold: 'CENTRAL_TERM_MISMATCH', matched: 1 }, { hold: 'CENTRAL_TERM_MISMATCH', matched: 0 }, { hold: 'CENTRAL_TERM_MISMATCH', matched: 0 },
  { hold: 'CENTRAL_TERM_MISMATCH', matched: 0, deadlines: ['2027-01-15', '2027-01-20'] }, { hold: 'CENTRAL_TERM_MISMATCH', matched: 0, deadlines: [] }, { deadline: '2027-04-30' }, { deadline: '2026-11-15' }, { deadline: '2027-04-30' }]
test('central join: one dated row per term with the intake\'s own start, and one closing date; anything else is CENTRAL_TERM_MISMATCH', async () => {
  for (const [i, [id, terms, start]] of CENTRAL_JOINS.entries()) {
    const c = CENTRAL_CASES.find((x) => x[0] === id)
    const a = await answer(centralReq(c, { offering: 'off-' + i, terms, start }))
    expect(a.ok).toBe(true)
    expect(a.result.join, `${id} ${terms} ${start}`).toMatchObject({ offering: 'off-' + i, ...(JOIN_WANT[i].deadline ? { hold: null } : {}), ...JOIN_WANT[i] })
    if (a.result.join.hold === null) for (const ids of a.result.join.from) for (const sid of Object.values(ids)) expect(a.spans.some((s) => s.id === sid)).toBe(true)
  }
})

test('refusals: a layout today would reject, month names that make a date mean two things, a missing offering, year or start, and a non-text page', async () => {
  const c = TERM_ROW_CASES[0]
  for (const [bad, why] of [[['row=no placeholders', 'term=Term A', 'start=intake'], 'row must be a template'], [['row={term} {close}', 'start=intake'], 'name at least one term'],
    [['row={term} {close}', 'term=Term A', 'start=row'], 'start=row needs {start}'], [['row={term} {close}', 'term=Term A', 'start=intake', 'marker=*'], 'marker and marker_note'],
    [['row={term} {close}', 'term=Term A', 'start=intake', 'colour=blue'], 'role=value'], [['row={term} {term} {close}', 'term=Term A', 'start=intake'], 'row must be a template']]) {
    const a = await answer(termRowReq([c[0], bad, c[2], c[3], c[4], c[5]]))
    expect(a).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'intakes.term_row_layout' })
    expect(a.detail).toContain(why)
  }
  const twoMarches = termRowReq(c); twoMarches.rules.keys['all.month_names'] = [...ENGLISH['all.month_names']]; twoMarches.rules.keys['all.month_names'][11] = 'March'
  twoMarches.rule_digest = sha(O.contract.canonicalJson(twoMarches.rules))
  expect(await answer(twoMarches)).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID' })
  const noOffering = termRowReq(c); delete noOffering.input.offering
  expect(await answer(noOffering)).toMatchObject({ ok: false, refusal: 'REQUEST_IDENTITY_MISSING' })
  expect(await answer(centralReq(CENTRAL_CASES[0], { year: undefined }))).toMatchObject({ ok: false, refusal: 'REQUEST_IDENTITY_MISSING', detail: 'year' })
  expect(await answer(centralReq(CENTRAL_CASES[0], { offering: 'o', terms: ['Term A'] }))).toMatchObject({ ok: false, refusal: 'REQUEST_IDENTITY_MISSING', detail: 'terms and start' })
  const pdf = termRowReq(c); pdf.evidence.content_type = 'application/pdf'
  expect(await answer(pdf)).toMatchObject({ ok: false, refusal: 'CONTENT_TYPE_UNSUPPORTED' })
  // a start that is no real date, or a year that is not one, holds; nothing is guessed
  expect((await answer(termRowReq([c[0], c[1], c[2], c[3], c[4], '2027-02-30']))).result.hold).toBe('invalid_scope')
  expect((await answer(termRowReq([c[0], c[1], c[2], 27, c[4], c[5]]))).result.hold).toBe('invalid_scope')
})

test('PC 06:16 binding: another job, item, offering or year gives another answer, and verifyFor refuses it crossed', async () => {
  for (const [make, mutations] of [[() => termRowReq(TERM_ROW_CASES[0]), [(x) => { x.job_id = 'job-2' }, (x) => { x.item_id = 'item-2' }, (x) => { x.input.offering = 'other' }]],
    [() => centralReq(CENTRAL_CASES[0], { offering: 'o', terms: ['Term A'], start: '2027-02-22' }), [(x) => { x.input.year = 2026 }, (x) => { x.input.offering = 'p' }]]]) {
    const r = make(), a = await answer(r)
    for (const mutate of mutations) {
      const r2 = structuredClone(r); mutate(r2)
      const b = await answer(r2)
      expect(b.request.fingerprint).not.toBe(a.request.fingerprint)
      expect(await O.contract.verifyFor(a, r2, KEY)).toMatchObject({ ok: false, reason: 'REQUEST_MISMATCH' })
    }
    expect((await O.contract.verifyFor(a, r, KEY)).ok).toBe(true)
  }
})

test('C0: no term, heading, label, date or word of a university in the two operations; the reading names only reader rule keys', () => {
  for (const f of ['op-term-row-deadline.ts', 'op-central-deadline.ts']) {
    const src = fs.readFileSync(`${OPS}/${f}`, 'utf8').replace(/^\s*\/\/.*$/gm, '').replace(/\/\*\*[\s\S]*?\*\//g, '')
    expect(src).not.toMatch(/\b(January|February|March|April|June|July|August|September|October|November|December|Semester|Trimester|Term [A-Z0-9]|International|Domestic|Applications close|Classes start)\b/)
    expect(src).not.toMatch(/https?:\/\//)
    expect(src).not.toMatch(/\b20[0-9]{2}\b/)
    const keys = [...src.matchAll(/key: "([a-z]+\.[a-z_]+)"/g)].map((m) => m[1])
    expect(keys.length).toBeGreaterThan(0)
  }
  const idx = fs.readFileSync(`${OPS}/op-index.ts`, 'utf8')
  // the container image carries both files beside op-index, so the image code hash covers them
  for (const f of ['op-term-row-deadline.ts', 'op-central-deadline.ts']) expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toMatch(new RegExp(`container/ops/${f.replace('.', '\\.')} [^\\n]*\\./reader/\\n`))
  for (const must of ['[termRow.OP]: { version: termRow.OP_VERSION, field: "intakes", keys: termRow.KEYS }', '[central.OP]: { version: central.OP_VERSION, field: "intakes", keys: central.KEYS }'])
    expect(idx).toContain(must)
})

// Guards: UI-6 B C1 proof of the actual operation (QA-1 11:14 evidence gate, applied to the deadline operations)
test('pinned runner: the whole corpus as pinned cases passes on the dispatched answers; a refusal, a changed today or a different set fails', async () => {
  const { runLedger, caseSet, pinManifest } = await import('../../cloudflare/reader-burst/test/c1/pinned-deadline-compare.mjs')
  const cases = [...TERM_ROW_CASES.map(([id, layout, text, year, terms, start]) => ({ op: 'term_row_deadline', evidence_id: 'ev-' + id, evidence_sha256: sha(text), intake_id: 'in-' + id, text, layout, formats: DATE_FORMATS, year, terms, start, today: GOLD['term_row:' + id] })),
    ...CENTRAL_CASES.map(([id, layout, text, year]) => ({ op: 'central_deadline_join', evidence_id: 'ev-' + id, evidence_sha256: sha(text), text, layout, formats: DATE_FORMATS, year, today: GOLD['central:' + id] }))]
  expect(caseSet(cases).ok).toBe(true)
  const pin = await pinManifest(cases, ENGLISH)
  const good = await runLedger(cases, ENGLISH, { O, pinned: pin })
  expect(good.rows.filter((r) => !r.equal || !r.backed).map((r) => r.evidence_id)).toEqual([])
  expect(good.status).toBe(0)
  // a rule today's reading would refuse fails the case (never counted as equal), as does a different answer from today
  const bad = structuredClone(cases); bad[0].layout = ['row=no placeholders', 'term=Term A', 'start=intake']
  const r1 = await runLedger(bad, ENGLISH, { O, pinned: await pinManifest(bad, ENGLISH) })
  expect(r1.status).toBe(1)
  expect(r1.rows[0]).toMatchObject({ equal: false, backed: false, dispatched: false, answer: { refusal: 'RULE_VALUE_INVALID' } })
  const moved = structuredClone(cases); moved[0].today = { ...moved[0].today, deadline: '2027-01-16' }
  expect((await runLedger(moved, ENGLISH, { O, pinned: await pinManifest(moved, ENGLISH) })).status).toBe(1)
  expect((await runLedger(cases, ENGLISH, { O, pinned: '0'.repeat(64) })).status).toBe(2)
  expect((await runLedger([...cases, cases[0]], ENGLISH, { O, pinned: pin })).status).toBe(2)
  expect((await runLedger(cases, null, { O, pinned: pin })).status).toBe(2)
})
