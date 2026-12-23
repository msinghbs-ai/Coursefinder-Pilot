// Guards: UNTETHER-01 phase 4 (COORD-S1 release 148 item 4; programme §5 phase 4, gate C): the rolled-back comparison run reads only the pinned stored evidence set (cohort, cutoff and digest are run inputs, never code), reads the database only in read-only transactions, applies the drafted configuration by scope (provider over country over global, never a rejected, withdrawn or superseded draft), refuses to compare without a sealed pin that equals the set, overlay and month keys read now, decides each case by the C1 harness's own runLedger, pre-classes every row (match, config_gap, review, run_fault) and never lets a partial run pass gate C
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import * as E from '../../scripts/untether/equivalence.mjs'
import { S3_TERM, DATE_FORMATS, ENGLISH } from '../../cloudflare/reader-burst/test/c1/term-corpus.mjs'
import zlib from 'node:zlib'
import crypto from 'node:crypto'
import * as ACC from '../../cloudflare/reader-burst/test/c1/accordion-corpus.mjs'
import * as LST from '../../cloudflare/reader-burst/test/c1/list-corpus.mjs'

const RUNNER = 'scripts/untether/equivalence.mjs'
const WORKFLOW = '.github/workflows/untether-equivalence.yml'
const P = { cohort: 'example-cohort', cutoff: '2026-01-01T00:00:00Z' }
const DIGEST = 'a'.repeat(64)
const PROV = '11111111-1111-4111-8111-111111111111'

test.describe('Untether-Equivalence: inputs and reads', () => {
  test('inputs are checked before any read; the set definition is the pinned one', () => {
    expect(E.checkInputs({ ...P, setDigest: DIGEST })).toEqual([])
    expect(E.checkInputs({ cohort: "x'; drop", cutoff: 'yesterday', setDigest: 'abc' })).toEqual(['cohort', 'cutoff', 'set-digest'])
    const sql = E.setSql(P)
    expect(sql).toContain("security.maintenance_cohort_resolve_v1('example-cohort') where match_state = 'matched'")
    expect(sql).toContain('row_number() over (partition by l.entity_type, l.entity_id order by e.captured_at desc nulls last, e.id) rn')
    expect(sql).toContain("e.captured_at <= '2026-01-01T00:00:00Z'::timestamptz")
    expect(sql).toContain("entity_type||'|'||entity_id||'|'||evidence_id||'|'||content_hash")
    expect(() => E.pinsCte(P, 'not-a-uuid')).toThrow(/uuid/)
    for (const def of Object.values(E.HARNESSES)) expect(def.sql(P, PROV)).toContain(`and provider_id = '${PROV}'::uuid`)
  })

  test('every database read is a read-only transaction; the workflow is hand-started and writes nothing', () => {
    const src = fs.readFileSync(RUNNER, 'utf8')
    expect(src).toContain("body: JSON.stringify({ query: 'set transaction read only; ' + sql })")
    expect(src).not.toMatch(/\b(insert into|update [a-z_.]+ set|delete from|_save|_set_v\d|_apply_v\d|_activate_v\d)\b/i)
    const wf = fs.readFileSync(WORKFLOW, 'utf8')
    expect(wf).toMatch(/on:\n  workflow_dispatch:/)
    expect(wf).not.toMatch(/^\s+(schedule|push|pull_request):/m)
    expect(wf).toContain('scripts/ci/load-gate.sh job')
    expect(wf).toContain('--package-lock=false')
    expect(wf).not.toMatch(/apply_migration|functions\/deploy|storage\/v1/)
    // no catalogue value in the runner or the workflow: the cohort, cutoff and digest are inputs
    expect(src + wf).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/)
    expect(src + wf).not.toMatch(/f17083e1/)
  })
})

test.describe('Untether-Equivalence: drafted configuration', () => {
  const overlay = [
    { id: 1, scope: 'global', field: 'intakes', rule_key: 'date_formats', value: ['G'] },
    { id: 2, scope: 'country', country_code: 'XX', field: 'intakes', rule_key: 'date_formats', value: ['C'] },
    { id: 3, scope: 'provider', provider_id: PROV, field: 'intakes', rule_key: 'date_formats', value: ['P'] },
    { id: 4, scope: 'global', field: 'all', rule_key: 'month_names', value: ENGLISH['all.month_names'] },
  ]
  test('provider over country over global; only the listed states are read', () => {
    expect(E.OVERLAY_STATES).toEqual(['draft', 'qualified', 'active', 'rolled_back'])
    expect(E.overlaySql()).not.toMatch(/rejected|withdrawn|superseded/)
    expect(E.draftFor(overlay, { provider_id: PROV, country_code: 'XX' }, 'intakes', 'date_formats')).toEqual({ id: 3, value: ['P'] })
    expect(E.draftFor(overlay, { provider_id: 'other', country_code: 'XX' }, 'intakes', 'date_formats')).toEqual({ id: 2, value: ['C'] })
    expect(E.draftFor(overlay, { provider_id: 'other' }, 'intakes', 'date_formats')).toEqual({ id: 1, value: ['G'] })
    expect(E.draftFor(overlay, {}, 'intakes', 'course_section_layout')).toBeUndefined()
    const o = E.applyOverlay('term_date_join', [{ provider_id: PROV, layout: ['L'], formats: ['live'], today: { hold: 'x' } }], overlay)
    expect(o.cases[0]).toEqual({ provider_id: PROV, layout: ['L'], formats: ['P'], today: { hold: 'x' } })
    expect(o.used).toEqual([3])
  })
  test('month keys: a draft wins over the live value; a missing key is named', () => {
    const mk = E.monthKeys(overlay, { 'all.month_abbreviations': ENGLISH['all.month_abbreviations'] })
    expect(mk.keys['all.month_names']).toEqual(ENGLISH['all.month_names'])
    expect(mk.used).toEqual([4])
    expect(mk.missing).toEqual(['all.day_ordinal_suffixes'])
  })
})

test.describe('Untether-Equivalence: pin, gate, run and report', () => {
  const f = S3_TERM['month-format']
  const read = () => ({ set: { ...P, digest: DIGEST, pins: 1, copies: 1 }, unreadable: 0, overlay: { ids: [4], digest: 'b'.repeat(64) },
    month: { keys: ENGLISH, used: [4], missing: [] },
    harness: { term_date_join: { cases: [{ provider_id: PROV, evidence_id: 'ev-1', evidence_sha256: 'c'.repeat(64), intake_id: 'in-1', text: f.text,
      layout: f.layout, formats: DATE_FORMATS, code: f.input.code, terms: f.input.terms, start: f.input.start, today: { hold: 'not-today' } }], used: [] },
    term_row_deadline: { cases: [], used: [] } } })

  test('the pin seals the set, overlay, month keys and each harness manifest; any change stops the run', async () => {
    const { pin, manifests } = await E.buildPin(read())
    expect(pin.format).toBe(E.PIN_FORMAT)
    expect(pin.harnesses.term_date_join.count).toBe(1)
    expect(pin.harnesses.term_row_deadline).toEqual({ count: 0, manifest: null })
    expect(pin.unwired).toEqual(E.UNWIRED)
    expect(E.checkPin(pin, read(), DIGEST)).toEqual([])
    expect(E.checkPin({ ...pin, unreadable: 9 }, read(), DIGEST)[0]).toMatch(/digest does not match/)
    expect(E.checkPin(pin, read(), 'd'.repeat(64)).join(' ')).toMatch(/another evidence set/)
    const r2 = read(); r2.overlay = { ...r2.overlay, ids: [4, 5] }
    expect(E.checkPin(pin, r2, DIGEST)).toContain('the drafted configuration differs from the pin')
    const r3 = read(); r3.month = { ...r3.month, keys: { ...ENGLISH, 'all.month_names': [...ENGLISH['all.month_names']].reverse() } }
    expect(E.checkPin(pin, r3, DIGEST)).toContain('the month keys differ from the pin')
    expect(manifests.term_date_join.digest).toBe(pin.harnesses.term_date_join.manifest)
  })

  test('the harness decides each case; no manifest is NOT_RUN; a changed case set is NOT_RUN', async () => {
    const { pin, manifests } = await E.buildPin(read())
    const out = await E.runAll(pin, manifests, read())
    expect(out.notRun).toBeUndefined()
    expect(out.results.term_date_join.rows).toHaveLength(1)
    expect(out.results.term_date_join.rows[0].provider_id).toBe(PROV)
    expect(out.results.term_date_join.rows[0].dispatched).toBe(true)
    expect(E.classify(out.results.term_date_join.rows[0])).toBe('review')  // today's answer here is a stand-in, so the row differs
    expect((await E.runAll(pin, {}, read())).notRun).toMatch(/term_date_join: unpinned run/)
    const r = read(); r.harness.term_date_join.cases[0].start = '2027-04-01'
    expect((await E.runAll(pin, manifests, r)).notRun).toMatch(/term_date_join: the fixture differs from the pinned manifest/)
  })

  test('classes and the report: a partial run never passes gate C', async () => {
    expect(E.classify({ equal: true, backed: true, dispatched: true })).toBe('match')
    expect(E.classify({ equal: false, backed: false, dispatched: false, answer: { refusal: 'RULE_KEY_MISSING' } })).toBe('config_gap')
    expect(E.classify({ equal: false, backed: false, dispatched: false, answer: { refusal: 'EVIDENCE_HASH_MISMATCH' } })).toBe('run_fault')
    expect(E.classify({ equal: false, backed: false, dispatched: false, answer: { refusal: 'NO_MATCH' } })).toBe('review')
    expect(E.classify({ equal: false, backed: true, dispatched: true })).toBe('review')
    const { pin } = await E.buildPin(read())
    const rep = E.report({ term_date_join: { rows: [{ equal: true, backed: true, dispatched: true, evidence_id: 'ev-1' }] }, term_row_deadline: { rows: [] } }, pin)
    expect(rep.total).toEqual({ match: 1, config_gap: 0, review: 0, run_fault: 0 })
    expect(rep.gate_c.complete).toBe(false)
    expect(rep.gate_c.unwired.length).toBeGreaterThan(0)
    expect(E.reportMarkdown(rep)).toContain('gate C cannot pass on this run')
    expect(JSON.stringify(rep)).not.toContain(read().harness.term_date_join.cases[0].text)
  })
})

test.describe('Untether-Equivalence: stored bytes (accordion, labelled value, list)', () => {
  const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex')
  const html = { a: ACC.CASES[0][1], b: LST.CASES[0][1] }
  const copies = Object.entries(html).map(([k, t]) => ({ evidence_id: `ev-${k}`, evidence_sha256: sha256(Buffer.from(t)), storage_path: `x/${k}.html.gz`, base_url: null }))
  const store = (over = {}) => async (cs) => new Map(cs.map((c) => [c.evidence_id, over[c.evidence_id] ?? E.checkBytes(zlib.gzipSync(Buffer.from(html[c.evidence_id.slice(3)])), c.evidence_sha256)]))
  const keys = { accordion: { ...ACC.HEADING_RULES }, list: { ...LST.RULES } }
  const read = () => ({ set: { ...P, digest: DIGEST, pins: 2, copies: 2 }, unreadable: 0, overlay: { ids: [], digest: 'b'.repeat(64) },
    month: { keys: ENGLISH, used: [], missing: [] }, harness: { term_date_join: { cases: [], used: [] }, term_row_deadline: { cases: [], used: [] } },
    bytes: { [PROV]: { copies, keys } } })

  test('the stored bytes are the signed ones: inflated when gzip, a different SHA-256 is EVIDENCE_HASH_MISMATCH', () => {
    const t = Buffer.from(html.a)
    expect(E.checkBytes(zlib.gzipSync(t), sha256(t))).toEqual({ text: html.a })
    expect(E.checkBytes(t, sha256(t))).toEqual({ text: html.a })
    expect(E.checkBytes(zlib.gzipSync(t), 'e'.repeat(64))).toEqual({ fault: 'EVIDENCE_HASH_MISMATCH' })
    expect(E.FAULT_REFUSALS).toEqual(expect.arrayContaining(['EVIDENCE_HASH_MISMATCH', 'STORED_COPY_UNREADABLE']))
    const src = fs.readFileSync(RUNNER, 'utf8')
    expect(src).toContain("/storage/v1/object/evidence/")
    expect(src).not.toMatch(/method: '(POST|PUT|PATCH|DELETE)'[^\n]*storage/)
  })

  test('a harness has cases only where a needed key is configured; a draft overrides the live value', () => {
    expect(E.UNWIRED).not.toEqual(expect.arrayContaining(['accordion', 'labelled_value', 'list']))
    for (const h of E.UNWIRED) expect(E.UNWIRED_REASONS[h]).toBeTruthy()
    expect(E.byteKeys('labelled_value', { 'fees.amount_forms': ['{trim}'] }, [], { provider_id: PROV }).configured).toBe(false)
    const d = [{ id: 9, scope: 'provider', provider_id: PROV, field: 'all', rule_key: 'duration_patterns', value: ['x'] }]
    const k = E.byteKeys('labelled_value', {}, d, { provider_id: PROV })
    expect(k).toMatchObject({ configured: true, used: [9] })
    expect(k.keys['all.duration_patterns']).toEqual(['x'])
    expect(E.byteKeys('list', { 'english.band_list_connectors': [' '] }, [], { provider_id: PROV }).configured).toBe(false)
    expect(E.copiesSql(P, PROV)).toContain("where e.mime_type = 'text/html'")
  })

  test('pin and run per provider on the checked bytes; a changed or unreadable copy stops the run or faults it', async () => {
    const { pin, manifests } = await E.buildPin(read(), store())
    expect(pin.harnesses.accordion.count).toBe(2)
    expect(pin.harnesses.list.count).toBe(2)
    expect(pin.harnesses.labelled_value).toEqual({ count: 0, manifest: null, providers: {} })
    expect(Object.keys(manifests)).toEqual(expect.arrayContaining([`accordion@${PROV}`, `list@${PROV}`]))
    expect(pin.byte_faults).toEqual([])
    const out = await E.runAll(pin, manifests, read(), store())
    expect(out.notRun).toBeUndefined()
    expect(out.results.accordion.rows).toHaveLength(2)
    expect(out.results.accordion.rows.every((r) => r.provider_id === PROV)).toBe(true)
    expect(out.results.stored_bytes.rows).toEqual([])
    // a copy that cannot be read is faulted in the pin, and the run must see the same fault
    const bad = store({ 'ev-b': { fault: 'STORED_COPY_UNREADABLE' } })
    expect((await E.runAll(pin, manifests, read(), bad)).notRun).toMatch(/unreadable stored copies differ/)
    const p2 = await E.buildPin(read(), bad)
    expect(p2.pin.byte_faults).toEqual([{ evidence_id: 'ev-b', refusal: 'STORED_COPY_UNREADABLE' }])
    const o2 = await E.runAll(p2.pin, p2.manifests, read(), bad)
    expect(o2.results.stored_bytes.rows).toHaveLength(1)
    const rep = E.report(o2.results, p2.pin)
    expect(rep.total.run_fault).toBe(1)
    expect(rep.gate_c.complete).toBe(false)
    expect(JSON.stringify(rep)).not.toContain(html.a)
    // a changed configured key is NOT_RUN for that provider before any comparison
    const r3 = read(); r3.bytes[PROV].keys.accordion = { 'aer.heading_sections': ['start=Other'] }
    expect((await E.runAll(pin, manifests, r3, store())).notRun).toMatch(/^accordion \(/)
  })
})
