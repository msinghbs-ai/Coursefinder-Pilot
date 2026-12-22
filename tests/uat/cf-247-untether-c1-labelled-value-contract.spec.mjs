// Guards: UNTETHER-01 C1 op 6 labelled value (COORD-S1 UI-6 B, UI-21 order 2; C1 spec §6 LV1 to LV4 and §10; QA-1 fixture family 6; RULE 0 §5)
// the labelled-value operation: one stored page read as text-prep-v3 reads it (the same text as ondemand.ts prepareText); a label the rules name and its
// value in four layouts (one line, two cells, two lines, a definition list) give the same typed value; every matching label gives its own value;
// amounts only through fees.amount_forms (checked back with amountFormsRx), currency only from fees.currency_patterns, never assumed; durations keep
// their printed number and unit; delivery modes only through the university's words; PostgreSQL patterns read exactly or refused; spans re-slice
// from the stored page; and today's readers of the same keys (prepareText, feeAmount, durationChecks, deliveryChecks) agree on the same bytes.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { CASES, RULES, loadToday, page } from '../../cloudflare/reader-burst/test/c1/labelled-corpus.mjs'
import { runLedger, caseSet, pinManifest } from '../../cloudflare/reader-burst/test/c1/pinned-labelled-compare.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
let O, T
test.beforeAll(async () => { O = await loadOps(); T = await loadToday() })
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
function req(text, keys = RULES, { type = 'text/html', id = 'x', field = 'fees' } = {}) {
  const rules = { field, keys }
  return { op: 'labelled_value', op_version: 1, job_id: 'job-1', item_id: 'item-' + id, evidence: { evidence_id: 'ev-' + id, sha256: sha(text), content_type: type, text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: {} }
}
const answer = async (r) => O.contract.sign(await O.ops.runOp(r, { build: 'test-build-0006', maxBytes: 1 << 20, maxPages: 1 }), KEY)
const html = (id) => CASES.find((c) => c[0] === id)[1]
const of = async (id, keys = RULES) => { const c = CASES.find((x) => x[0] === id); return answer(req(c[1], keys, { type: c[2], id })) }
const amounts = (a) => a.result.values.filter((v) => v.type === 'amount').map((v) => [v.label_as_printed, v.value_as_printed, v.typed.amount, v.typed.currency])
const fold = (x) => String(x).replace(/\s+/g, ' ').trim()

test('the operation is registered for fees, intakes and all, with its closed key set: every key is a live registered key (no new key)', () => {
  expect(O.ops.OPERATIONS.labelled_value).toEqual({ version: 1, field: ['fees', 'intakes', 'all'], keys: [
    { key: 'fees.autobuild_label_patterns', kind: 'regex_list', required: false }, { key: 'intakes.autobuild_label_patterns', kind: 'regex_list', required: false },
    { key: 'fees.amount_forms', kind: 'text_list', required: false }, { key: 'fees.currency_patterns', kind: 'regex_list', required: false },
    { key: 'fees.basis_patterns', kind: 'regex_list', required: false }, { key: 'all.duration_patterns', kind: 'regex_list', required: false },
    { key: 'all.duration_unit_words', kind: 'text_list', required: false }, { key: 'all.delivery_patterns', kind: 'regex_list', required: false },
    { key: 'all.delivery_mode_words', kind: 'text_list', required: false }, { key: 'all.delivery_exclude_patterns', kind: 'regex_list', required: false }] })
  // none is declared NEW: s2075's count of new keys is unchanged, and S1-Build registers nothing for this operation
  expect(fs.readFileSync(`${OPS}/op-labelled-value.ts`, 'utf8')).not.toMatch(/\/\/ NEW/)
})

test('LV1: label then value on one line, in two cells, on two lines and in a definition list give the same typed value (HTML and markdown)', async () => {
  const typed = []
  for (const id of ['same-line', 'two-cell', 'next-line', 'definition', 'nested-row', 'markdown']) {
    const a = await of(id)
    expect(a.ok, id).toBe(true)
    const v = a.result.values.filter((x) => x.type === 'amount')
    expect(v, id).toHaveLength(1)
    typed.push([v[0].label_as_printed, v[0].typed.amount, v[0].typed.currency, v[0].typed.basis_as_printed])
  }
  expect(new Set(typed.map((t) => JSON.stringify(t))).size).toBe(1)
  expect(typed[0]).toEqual(['Tuition fee', '24000', 'ZZD', ['per year']])
  expect((await of('same-line')).result.values[0].layout).toBe('same_line')
  expect((await of('two-cell')).result.values[0].layout).toBe('two_cell')
  expect((await of('definition')).result.values[0].layout).toBe('next_line')
})

test('LV2: every matching label gives its own value, no currency guessed; a neighbouring unrelated label supplies nothing', async () => {
  expect(amounts(await of('two-labels'))).toEqual([['Tuition fee', '12,000', '12000', null], ['Tuition (part-time)', '24,000', '24000', null]])
  const n = await of('neighbour-only')
  expect(n.result.values).toEqual([])
  expect(n.result.hold).toBe('no_values')
  // two amounts under one label: each with the currency printed with it
  expect(amounts(await of('two-amounts'))).toEqual([['Tuition fee', '12,000', '12000', 'ZZD'], ['Tuition fee', '24,000', '24000', 'YYD']])
  // a printed number that fits a form is a candidate with no currency; choosing between candidates is the validator's (C3)
  expect(amounts(await of('year-number'))).toEqual([['Tuition fee', '24,000', '24000', 'ZZD'], ['Tuition fee', '2027', '2027', null]])
})

test('LV3: amounts only through fees.amount_forms, checked back; currency only from fees.currency_patterns, else null; two currencies give none', async () => {
  const nf = await of('no-form')
  expect(nf.result.values).toEqual([])
  expect(nf.result.unread.map((u) => [u.label, u.reason])).toEqual([['Tuition fee', 'NO_AMOUNT_FORM'], ['Tuition fee', 'NO_AMOUNT_FORM']])
  // cents print only through a form that prints them
  const cents = await answer(req(html('no-form'), { ...RULES, 'fees.amount_forms': ['{whole}.{cents2}'] }))
  expect(amounts(cents)).toEqual([['Tuition fee', '24,000.50', '24000.50', 'ZZD']])
  // no currency key: the amount is read, its currency is null
  const { ['fees.currency_patterns']: _c, ...noCurrency } = RULES
  expect(amounts(await of('same-line', noCurrency))).toEqual([['Tuition fee', '24,000', '24000', null]])
  const cc = await of('currency-conflict')
  expect(cc.result.values[0].typed).toMatchObject({ amount: '24000', currency: null, currency_conflict: true })
  // entities and no-break spaces are read as text-prep-v3 reads them; the space between groups of three is a separator the forms accept
  expect(amounts(await of('entities'))).toEqual([['Tuition fee', '24 000', '24000', 'ZZD']])
})

test('LV4: a duration keeps its printed number and unit (nothing converted); the unit is named only by the university\'s words', async () => {
  const d = (await of('durations')).result.values.filter((v) => v.type === 'duration')
  expect(d.map((v) => [v.label_as_printed, v.typed.number_as_printed, v.typed.unit_words_as_printed, v.typed.value, v.typed.unit])).toEqual([
    ['3 years full-time', '3', 'years', '3', 'years'], ['18 months full-time', '18', 'months', '18', 'months']])
  const { ['all.duration_unit_words']: _u, ...noWords } = RULES
  expect((await of('durations', noWords)).result.values.filter((v) => v.type === 'duration').map((v) => v.typed.unit)).toEqual([null, null])
})

test('delivery: modes only through the university\'s words; an excluded quote is not evidence; an unmapped mode is kept as printed with no mode', async () => {
  const m = (await of('delivery')).result.values.filter((v) => v.type === 'mode')
  expect(m.map((v) => [v.value_as_printed, v.typed.mode])).toEqual([['on campus', 'on_campus'], ['online', 'online'], ['Evening', null]])
})

test('a text label: intakes.autobuild_label_patterns gives the value as printed', async () => {
  const v = (await of('start-dates')).result.values
  expect(v.map((x) => [x.type, x.label_as_printed, x.value_as_printed])).toEqual([['text', 'Start dates', 'February and July']])
})

test('the page is read as text-prep-v3 reads it: the same text as prepareText; scripts and comments are never read', async () => {
  for (const [id, text] of CASES) expect(O.labelled.pageText(O.labelled.readLines(text)), id).toBe(T.prepareText(text.replace(/<!--[\s\S]*?-->/g, ' ')))
  expect(amounts(await of('scripted'))).toEqual([['Tuition fee', '3,000', '3000', 'ZZD']])
})

test('spans re-slice from the stored page (today\'s prepareText of the stretch) to their words; every value points to spans; unbacked_values is empty', async () => {
  for (const [id, text, type] of CASES) {
    const a = await answer(req(text, RULES, { type, id }))
    expect(a.ok, id).toBe(true)
    expect(a.unbacked_values, id).toEqual([])
    for (const s of a.spans) expect(fold(T.prepareText(text.slice(s.start, s.end))), `${id} ${s.id}`).toBe(s.text)
    const ids = new Set(a.spans.map((s) => s.id))
    for (const v of a.result.values) {
      expect(ids.has(v.label_span) && ids.has(v.value_span), id).toBe(true)
      expect(a.spans.find((s) => s.id === v.value_span).text, id).toBe(fold(v.value_as_printed))
    }
  }
})

test('refusals: a PDF, a pattern that does not translate exactly, a form with no amount, a pair with no name, no label key, amounts with no forms, an unknown key, another field', async () => {
  const t = html('same-line')
  expect((await answer(req(t, RULES, { type: 'application/pdf' }))).refusal).toBe('CONTENT_TYPE_UNSUPPORTED')
  expect(await answer(req(t, { ...RULES, 'fees.autobuild_label_patterns': ['[[:bogus:]]tuition'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'fees.autobuild_label_patterns' })
  expect(await answer(req(t, { ...RULES, 'all.duration_patterns': ['(?x)([0-9]+) (years)'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID' })
  expect(await answer(req(t, { ...RULES, 'fees.amount_forms': ['about'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'fees.amount_forms' })
  expect(await answer(req(t, { ...RULES, 'fees.currency_patterns': ['=Z[$]'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'fees.currency_patterns' })
  expect(await answer(req(t, { ...RULES, 'all.duration_unit_words': ['years'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'all.duration_unit_words' })
  expect(await answer(req(t, { 'fees.amount_forms': ['{trim}'] }))).toMatchObject({ ok: false, refusal: 'RULE_KEY_MISSING' })
  expect(await answer(req(t, { 'fees.autobuild_label_patterns': ['tuition'] }))).toMatchObject({ ok: false, refusal: 'RULE_KEY_MISSING', key: 'fees.amount_forms' })
  expect((await answer(req(t, { ...RULES, 'fees.made_up': ['x'] }))).refusal).toBe('RULE_KEY_UNKNOWN')
  expect((await answer(req(t, RULES, { field: 'aer' }))).refusal).toBe('RULE_FIELD_MISMATCH')
  for (const field of ['intakes', 'all']) expect((await answer(req(t, RULES, { field }))).ok, field).toBe(true)
})

test('C0: the same request twice gives the same signed bytes; a changed byte fails verification; an answer for another item is refused', async () => {
  const r = req(html('two-amounts'))
  const a1 = await answer(r), a2 = await answer(r)
  expect(JSON.stringify(a1)).toBe(JSON.stringify(a2))
  expect(await O.contract.verify(a1, KEY)).toBe(true)
  const changed = JSON.parse(JSON.stringify(a1)); changed.result.values[0].typed.amount = '12001'
  expect(await O.contract.verify(changed, KEY)).toBe(false)
  expect((await O.contract.verifyFor(a1, r, KEY)).ok).toBe(true)
  expect(await O.contract.verifyFor(a1, req(html('two-amounts'), RULES, { id: 'other' }), KEY)).toMatchObject({ ok: false, reason: 'REQUEST_MISMATCH' })
  const wrongHash = { ...r, evidence: { ...r.evidence, sha256: sha('other') } }
  expect((await answer(wrongHash)).refusal).toBe('EVIDENCE_HASH_MISMATCH')
  expect((await answer({ ...r, rule_digest: sha('other') })).refusal).toBe('RULE_DIGEST_MISMATCH')
  // C0.9: bytes over the container's allowance are refused before anything is read
  expect((await O.ops.runOp(r, { build: 'test-build-0006', maxBytes: 64, maxPages: 1 })).refusal).toBe('TOO_LARGE')
})

// the code without comments, the rule key names and the field names blanked: what is left carries no domain word, currency, unit or month
const FORBIDDEN = [/tuition/i, /international/i, /semester/i, /annual/i, /\bfee\b/i, /\byears?\b/i, /\bmonths?\b/i, /campus/i, /online/i, /cricos/i,
  /january|february|march|april|june|july|august|september|october|november|december/i, /\bAUD\b|\bUSD\b/, /"\$"/, /\\\$\s?\\?d/, /https?:\/\//, /\.edu\b|university/i]
function catalogueLiterals(source) {
  const code = source.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').map((l) => l.replace(/(^|[^:"'\\])\/\/.*$/, '$1')).join('\n')
    .replace(/"(?:fees|intakes|all)\.[a-z_.]+"/g, '""').replace(/export const FIELDS = [^\n]*/, '')
  return FORBIDDEN.filter((w) => w.test(code)).map(String)
}
test('C0: no catalogue value in the operation (RULE 0 §5 and §7); it fetches nothing, reads no secret and writes nothing; a planted literal is caught', () => {
  for (const f of ['op-labelled-value.ts', 'op-pg-regex.ts']) {
    const src = fs.readFileSync(`${OPS}/${f}`, 'utf8')
    expect(catalogueLiterals(src), f).toEqual([])
    expect(src, f).not.toMatch(/\bfetch\(|Deno\.|process\.env|writeFile|XMLHttpRequest|WebSocket/)
  }
  expect(catalogueLiterals(fs.readFileSync(`${OPS}/op-labelled-value.ts`, 'utf8') + '\nconst planted = /tuition/;\n')).toEqual(['/tuition/i'])
})

test('pinned runner: the case set is checked whole first; dispatched answers decide; today\'s readers agree on every case; a difference or a refusal fails', async () => {
  const cases = CASES.map(([id, text, type]) => ({ evidence_id: id, evidence_sha256: sha(text), text, content_type: type, keys: RULES }))
  const set = caseSet(cases)
  expect(set.ok).toBe(true)
  const pin = await pinManifest(cases, { T })
  const ok = await runLedger(cases, { O, T, pinned: pin })
  // each case below is pinned as it is, with the readers it runs under (PC 22 Dec 10:16, R133: a run is never unpinned)
  const pinned = async (x, t = T) => runLedger(x, { O, T: t, pinned: await pinManifest(x, { T: t }) })
  expect(ok.status).toBe(0)
  expect(ok.rows).toHaveLength(CASES.length)
  for (const row of ok.rows) {
    expect(row, row.evidence_id).toMatchObject({ equal: true, class: null, note: null, backed: true, resliced: true })
    expect(Object.keys(row)).toEqual(expect.arrayContaining(['op', 'evidence_id', 'sha256', 'baseline_reader', 'baseline_output_digest', 'c1_output_digest', 'equal', 'class', 'note']))
  }
  expect((await runLedger(cases, { O, T, pinned: 'not-the-set' })).status).toBe(2)
  expect((await runLedger([...cases, cases[0]], { O, T, pinned: pin })).status).toBe(2)
  expect((await runLedger([{ evidence_id: 'x', text: 'y' }], { O, T, pinned: pin })).status).toBe(2)
  const refused = await pinned([{ ...cases[0], content_type: 'application/pdf' }])
  expect(refused.status).toBe(1)
  expect(refused.rows[0]).toMatchObject({ equal: false, note: 'CONTENT_TYPE_UNSUPPORTED' })
  // a reader that disagrees fails the case: an amount today reads otherwise, a duration today counts otherwise
  const amountOff = await pinned([cases[0]], { ...T, feeAmount: () => 1 })
  expect(amountOff.status).toBe(1)
  expect(amountOff.rows[0].note).toContain('amount 24,000 read as 24000')
  const durationOff = await pinned([cases.find((c) => c.evidence_id === 'durations')], { ...T, durationChecks: (...a) => ({ ...T.durationChecks(...a), n: 1 }) })
  expect(durationOff.status).toBe(1)
  expect(durationOff.rows[0].note).toContain('durations: today 1 distinct, C1 2')
})

test('the image carries the operation and its pattern reader beside the others; the specs build the same layout', () => {
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(docker).toMatch(/container\/ops\/op-labelled-value\.ts container\/ops\/op-pg-regex\.ts|op-labelled-value\.ts [^\n]*op-pg-regex\.ts [^\n]*\.\/reader\/\n/)
  // op-pg-regex.ts re-exports d74-proof.ts, which the image already copies byte for byte into ./reader/
  expect(docker).toMatch(/COPY supabase\/functions\/coverage-sweep\/d74-proof\.ts \.\/reader\/\n/)
  expect(fs.readFileSync(`${OPS}/op-pg-regex.ts`, 'utf8')).toContain('export { amountFormsRx, pgRegex } from "./d74-proof.ts";')
  expect(fs.readFileSync(`${OPS}/op-index.ts`, 'utf8')).toContain('import * as labelled from "./op-labelled-value.ts";')
  // every operation file op-index reaches is on the image's copy list; no copy of d74-proof.ts sits in ops/
  const seen = new Set(), todo = ['op-index.ts']
  while (todo.length) {
    const f = todo.pop()
    if (seen.has(f)) continue
    seen.add(f)
    for (const m of fs.readFileSync(`${OPS}/${f}`, 'utf8').matchAll(/from "\.\/(op-[a-z-]+\.ts)"/g)) todo.push(m[1])
  }
  for (const f of ['op-labelled-value.ts', 'op-pg-regex.ts']) expect([...seen]).toContain(f)
  for (const f of seen) expect(docker, f).toContain(`container/ops/${f}`)
  expect(fs.existsSync(`${OPS}/d74-proof.ts`)).toBe(false)
})

// Guards: C1 LV2 and LV3 (S3-Build QA 21 Dec 2026 03:27, adopted): with two independently priced clauses each amount keeps only its own currency and
// the basis printed after it; a basis that could belong to either (in the label or before the first amount) leaves every amount explicitly unresolved
test('QA 03:27: two priced clauses: each amount its own currency and basis span, in both orders; a shared basis is explicitly unresolved', async () => {
  const keys = { ...RULES, 'fees.basis_patterns': ['per[[:space:]]+year', 'per[[:space:]]+semester'] }
  const read = async (text) => (await answer(req(page(`<p>${text}</p>`), keys))).result.values.filter((v) => v.type === 'amount')
  const spanText = async (text, id) => (await answer(req(page(`<p>${text}</p>`), keys))).spans.find((s) => s.id === id)?.text
  for (const [text, want] of [
    ['Tuition fee: Z$24,000 per year or Y$13,000 per semester', [['24000', 'ZZD', ['per year']], ['13000', 'YYD', ['per semester']]]],
    ['Tuition fee: Y$13,000 per semester or Z$24,000 per year', [['13000', 'YYD', ['per semester']], ['24000', 'ZZD', ['per year']]]]]) {
    const v = await read(text)
    expect(v.map((x) => [x.typed.amount, x.typed.currency, x.typed.basis_as_printed]), text).toEqual(want)
    expect(v.every((x) => x.typed.basis_unresolved === false && x.typed.basis_spans.length === 1)).toBe(true)
    for (const x of v) expect(await spanText(text, x.typed.basis_spans[0])).toBe(x.typed.basis_as_printed[0])
  }
  // a basis before the first amount or in the label could be either amount's: both unresolved, no basis given to either
  for (const text of ['Tuition fee per year: Z$24,000 or Y$13,000 per semester', 'Tuition fee: per year Z$24,000 or Y$13,000']) {
    const v = await read(text)
    expect(v.map((x) => [x.typed.amount, x.typed.basis_as_printed, x.typed.basis_unresolved]), text).toEqual([['24000', [], true], ['13000', [], true]])
  }
  // one amount keeps today's reading (its value and label); no basis printed after an amount is none, never borrowed
  expect((await read('Tuition fee per year: Z$24,000')).map((x) => [x.typed.basis_as_printed, x.typed.basis_unresolved])).toEqual([[['per year'], false]])
  expect((await read('Tuition fee: Z$24,000 or Y$13,000 per semester')).map((x) => x.typed.basis_as_printed)).toEqual([[], ['per semester']])
})

// Guards: C1 labelled value (S3-Build QA 21 Dec 06:27): a basis is bound to the clause of the amount it is printed directly after; one whose owner
// the layout does not settle leaves both neighbouring amounts unresolved, with no basis and no span
test('QA 06:27: a basis between two clauses that is not printed directly after the first amount is unresolved for both, in either amount order', async () => {
  const keys = { ...RULES, 'fees.basis_patterns': ['per[[:space:]]+year', 'per[[:space:]]+semester'] }
  const run = async (text) => answer(req(page(`<p>${text}</p>`), keys))
  const amounts = (a) => a.result.values.filter((v) => v.type === 'amount').map((x) => [x.typed.amount, x.typed.basis_as_printed, x.typed.basis_spans, x.typed.basis_unresolved])
  for (const text of ['Tuition fee: Z$24,000 or per semester Y$13,000', 'Tuition fee: Z$24,000; per semester: Y$13,000',
    'Tuition fee: Y$13,000 or per year Z$24,000', 'Tuition fee: Y$13,000; per year: Z$24,000']) {
    const a = await run(text), v = amounts(a)
    expect(v.map((x) => [x[1], x[2], x[3]]), text).toEqual([[[], [], true], [[], [], true]])
    // no span names a basis the answer does not give
    expect(a.spans.some((s) => /^per /.test(s.text)), text).toBe(false)
  }
  // the unambiguous suffix positives stay, each span re-sliced from its own clause
  for (const [text, want] of [['Tuition fee: Z$24,000 per year or Y$13,000 per semester', [['per year'], ['per semester']]],
    ['Tuition fee: Y$13,000 (per semester) or Z$24,000 per year', [['per semester'], ['per year']]]]) {
    const a = await run(text), v = amounts(a)
    expect(v.map((x) => x[1]), text).toEqual(want)
    expect(v.every((x) => x[3] === false)).toBe(true)
    for (const x of v) expect(a.spans.find((s) => s.id === x[2][0]).text).toBe(x[1][0])
  }
  // after the last amount but not directly after it: that amount alone is unresolved
  expect(amounts(await run('Tuition fee: Z$24,000 per year or Y$13,000, payable per semester')).map((x) => [x[1], x[3]])).toEqual([[['per year'], false], [[], true]])
})

// Guards: LV3 and GOLD2 (S3-Build QA 21 Dec 2026 07:31): an amount or basis printed only inside an attribute value is not page text: a ">" inside a
// quoted value never ends the tag, so the page with the whole outer attribute reads exactly as it does without it. Printed in the body, the same amount
// is read (positive control).
test('QA 07:31: an amount inside an attribute value is never a value, a basis or a span', async () => {
  const keys = { ...RULES, 'fees.basis_patterns': ['per[[:space:]]+year', 'per[[:space:]]+semester'] }
  const run = async (body) => answer(req(page(body), keys))
  const typed = (a) => a.result.values.filter((v) => v.type === 'amount').map((v) => [v.typed.amount, v.typed.currency, v.typed.basis_as_printed, v.typed.basis_unresolved])
  for (const [withAttr, without] of [
    ['<p>Tuition fee: <span title="x > Z$99,000 per year">Z$10,000 per year</span></p>', '<p>Tuition fee: <span>Z$10,000 per year</span></p>'],
    ["<p>Tuition fee: <span data-a='1 > 2' title='Y$5,000 per semester'>Z$10,000</span> per year</p>", '<p>Tuition fee: <span>Z$10,000</span> per year</p>'],
    ['<table><tr title="x > Z$99,000"><td>Tuition fee</td><td>Z$10,000 per year</td></tr></table>', '<table><tr><td>Tuition fee</td><td>Z$10,000 per year</td></tr></table>']]) {
    const a = await run(withAttr), b = await run(without)
    expect(typed(a), withAttr).toEqual([['10000', 'ZZD', ['per year'], false]])
    expect(typed(a), withAttr).toEqual(typed(b))
    expect(JSON.stringify(a), withAttr).not.toMatch(/99,000|99000|5,000|semester/)
    expect(a.unbacked_values, withAttr).toEqual([])
  }
  // the page reading itself: a ">" inside a quoted value leaves no attribute words in the lines
  expect(O.labelled.pageText(O.labelled.readLines('<p>A <span title="x > Z$99,000">B</span> C</p>'))).toBe('A B C')
  // positive control: printed in the body, both amounts are read
  expect(typed(await run('<p>Tuition fee: Z$10,000 per year or Z$99,000 per semester</p>')).map((x) => x[0])).toEqual(['10000', '99000'])
})
