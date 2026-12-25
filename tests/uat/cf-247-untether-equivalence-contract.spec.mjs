// Guards: UNTETHER-01 phase 4 (COORD-S1 release 148 item 4; programme §5 phase 4, gate C): the rolled-back comparison run reads only the pinned stored evidence set (cohort, cutoff and digest are run inputs, never code), reads the database only in read-only transactions, applies the drafted configuration by scope (provider over country over global, never a rejected, withdrawn or superseded draft), refuses to compare without a sealed pin that equals the set, overlay and month keys read now, decides each case by the C1 harness's own runLedger, pre-classes every row (match, config_gap, review, run_fault) and never lets a partial run pass gate C; the central term page is the set's second, separately digested component, selected by rule (release 151); the table harness has cases only where all.table_column_roles is configured, compares the chosen table with today's grid cell by cell, and reports 0 cases as 0 cases, never as proved (release 152); official_link_identity takes its cases by rule from the sealed set, pins their facts, keys and today's answer beside the manifests, runs on the pinned inputs and makes any case whose inputs changed a run fault, and lists the copies it cannot read as not compared (release 152); the band ladder is wired as one byte harness per field it serves (english ladders, aer board columns) over the stored HTML and Markdown copies, behind its whole semantic manifest, with the operation's own rule keys (release 148 item 4); pdf_cell_grid reads every pinned stored PDF into positioned pages with the container's own extraction (unpdf at the version the image imports, pdf.ts pdfPages, within entry.pdf_max_pages), pins the extractor in its manifest, and makes a PDF it cannot read a run fault (release 148 item 4); official_link_identity reads a stored PDF copy on the same positioned pages (the operation's answerPdf), with the allowance and extractor pinned, instead of listing it as not compared (release 148 item 4); fee_schedule_block is the set's third, separately digested component, selected by rule (each cohort registration's newest own-host stored copy at the cutoff that brain_fee_schedule_work pairs with it), run under the runner's own Deno with its digest pinned in an R133 manifest, a registration with no copy and a copy the harness cannot read each a run fault, never filled (release 153)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import * as E from '../../scripts/untether/equivalence.mjs'
import { S3_TERM, DATE_FORMATS, ENGLISH } from '../../cloudflare/reader-burst/test/c1/term-corpus.mjs'
import zlib from 'node:zlib'
import crypto from 'node:crypto'
import * as ACC from '../../cloudflare/reader-burst/test/c1/accordion-corpus.mjs'
import * as LST from '../../cloudflare/reader-burst/test/c1/list-corpus.mjs'
import { CENTRAL_CASES } from '../../cloudflare/reader-burst/test/c1/deadline-corpus.mjs'
import { S3_TABLE } from '../../cloudflare/reader-burst/test/c1/table-corpus.mjs'
import * as TBL from '../../cloudflare/reader-burst/test/c1/pinned-table-compare.mjs'
import * as LNK from '../../cloudflare/reader-burst/test/c1/link-corpus.mjs'
import * as BL from '../../cloudflare/reader-burst/test/c1/band-ladder-corpus.mjs'
import * as BLC from '../../cloudflare/reader-burst/test/c1/pinned-band-ladder-compare.mjs'
import * as PDFC from '../../cloudflare/reader-burst/test/c1/pdf-cell-corpus.mjs'
import * as PDFP from '../../scripts/untether/pdf-pages.mjs'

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
    expect(sql).toContain('row_number() over (partition by l.entity_type, l.entity_id order by l.captured_at desc nulls last, l.id) rn')
    // release 189 §3 (i): a copy that value rows cite, none of them active, is not an entity's pin; value columns are read live (no table list)
    expect(sql).toContain('from l left join lv on lv.evidence_id = l.id where lv.active_any is distinct from false')
    expect(sql).toContain("case when vcol.has_status then 'status::text = ''active''' else 'true' end")
    expect(sql).toContain("n.nspname in ('catalogue', 'scholarship', 'ranking', 'destination')")
    expect(sql).not.toMatch(/catalogue\.course_fees|catalogue\.course_intakes/)
    // (ii): an active-backing copy that does not read back is compared on the newest own readable copy of its address, in the registered form
    expect(sql).toContain('where p0.backs_active and security.evidence_object_readback_v1(p0.id) is not null')
    expect(sql).toContain("security.provider_page_host_v1(p0.provider_id, e.source_url) = 'own' and security.evidence_object_readback_v1(e.id) is null")
    expect(sql).toContain("from pipeline.fee_schedule_registrations r where r.state = 'active' and r.url = p0.source_url having count(*) > 0), p0.mime_type)")
    expect(sql).toContain('coalesce(sub.id, p0.id) evidence_id, coalesce(sub.content_hash, p0.content_hash) content_hash')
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
    // release 153: every harness is wired, so this pin (nothing faulted) is complete
    expect(rep.gate_c.unwired).toEqual([])
    expect(rep.gate_c.complete).toBe(true)
    expect(rep.gate_c.in_scope_complete).toBe(true)
    // release 202 §3: copies without a page text reading are outside gate C (release 187 §8): the run is complete on its in-scope copies and lists them
    const part = E.report({ term_date_join: { rows: [{ equal: true, backed: true, dispatched: true, evidence_id: 'ev-1' }] } }, { ...pin, unreadable: 3 })
    expect(part.gate_c.complete).toBe(false)
    expect(part.gate_c).toMatchObject({ in_scope_complete: true, out_of_scope_copies: 3 })
    expect(E.reportMarkdown(part)).toContain('complete on the in-scope copies')
    expect(E.reportMarkdown(part)).toContain('Copies without a page text reading (outside gate C, release 187 §8): 3')
    // an unreadable in-scope copy (a byte fault) still means gate C cannot pass
    const faulted = E.report({ term_date_join: { rows: [] } }, { ...pin, unreadable: 3, byte_faults: [{ evidence_id: 'ev-x', refusal: 'STORED_COPY_UNREADABLE' }] })
    expect(faulted.gate_c).toMatchObject({ complete: false, in_scope_complete: false })
    expect(E.reportMarkdown(faulted)).toContain('gate C cannot pass on this run')
    // release 202 §2: each case row carries the shape of its difference (shape names and counts only) for the reviewer
    expect(E.positionShapes({ note: 'unclassified difference at t0:1:2[label], t0:2:2[label], t1:1:1[board+label]', rows_compared: 9 }))
      .toEqual({ shapes: { label: 2, 'board+label': 1 }, rows_compared: 9 })
    expect(E.positionShapes({ note: null })).toEqual({ shapes: null, rows_compared: null })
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
    // the copies read are those of every content type a byte harness reads; each harness takes only its own types (HTML unless it names more)
    expect(E.copiesSql(P, PROV)).toContain("where e.mime_type in ('text/html', 'text/markdown')")
    for (const h of ['accordion', 'labelled_value', 'list', 'table']) expect(E.typesOf(h)).toEqual(['text/html'])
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

test.describe('Untether-Equivalence: the central term page, second set component (release 151)', () => {
  const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex')
  const [, lay, text, year] = CENTRAL_CASES[0]
  const ev = { evidence_id: 'ev-central', evidence_sha256: sha256(Buffer.from(text)), storage_path: 'x/central.html.gz' }
  const OTHER = '22222222-2222-4222-8222-222222222222'
  const store = (over = {}) => async (cs) => new Map(cs.map((c) => [c.evidence_id, over[c.evidence_id] ?? E.checkBytes(zlib.gzipSync(Buffer.from(text)), c.evidence_sha256)]))
  const read = (missing = []) => ({ set: { ...P, digest: DIGEST, pins: 1, copies: 1 }, unreadable: 0, overlay: { ids: [], digest: 'b'.repeat(64) },
    month: { keys: ENGLISH, used: [], missing: [] },
    harness: { term_date_join: { cases: [], used: [] }, term_row_deadline: { cases: [], used: [] },
      central_deadline_join: { cases: [{ op: 'central_deadline_join', provider_id: PROV, evidence_id: ev.evidence_id, evidence_sha256: ev.evidence_sha256, text,
        layout: lay, formats: DATE_FORMATS, year, today: [] }], used: [] } },
    central: { copies: [ev], missing } })

  test('selected by rule, separately digested, one set digest over both; the central join is wired', () => {
    expect(E.UNWIRED).not.toContain('central_deadline_join')
    expect(E.UNWIRED_REASONS.central_deadline_join).toBeUndefined()
    const sql = E.setSql(P)
    // the first component is unchanged byte for byte, so its digest is the one pinned before
    expect(sql).toContain("string_agg(entity_type||'|'||entity_id||'|'||evidence_id||'|'||content_hash, E'\\n' order by entity_type, entity_id)")
    // release 153 added the third component: the set digest is now the digest of all three component digests
    expect(sql).toContain("convert_to('linked:'||d1.digest||E'\\ncentral_term:'||d2.digest||E'\\nfee_schedule:'||d3.digest, 'UTF8')")
    expect(sql).toContain('d1.digest linked_digest, d2.digest central_digest')
    // the rule: configured layout and page addresses, own host, the same cutoff, a signed page text reading; a provider with no copy stays in the digest
    const c = E.centralCte(P)
    expect(c).toContain("security.reader_rule_v1(au.provider_id, 'intakes', 'central_term_layout', '[]'::jsonb)) <> '{}'::jsonb")
    expect(c).toContain("security.reader_rule_v1(au.provider_id, 'intakes', 'central_term_pages', '[]'::jsonb)")
    expect(c).toContain("security.provider_page_host_v1(cp.provider_id, e.source_url) = 'own'")
    expect(c).toContain("e.captured_at <= '2026-01-01T00:00:00Z'::timestamptz")
    expect(c).toContain('t.evidence_sha256 = e.content_hash')
    expect(c).toContain('left join lateral')
    expect(sql).toContain("coalesce(evidence_id::text, '')")
    expect(E.HARNESSES.central_deadline_join.keys).toEqual({ layout: 'central_term_layout', formats: 'date_formats' })
    expect(E.HARNESSES.central_deadline_join.sql(P, PROV)).toContain('security.central_term_dates_v1(printed')
    expect(E.centralSql(P)).toContain('from cc order by provider_id')
  })

  test('pin and run: the central case is decided by the deadline harness, and its stored bytes are checked', async () => {
    const { pin, manifests } = await E.buildPin(read(), store())
    expect(pin.harnesses.central_deadline_join.count).toBe(1)
    expect(pin.central).toEqual({ copies: ['ev-central'], missing: [] })
    expect(pin.byte_faults).toEqual([])
    const out = await E.runAll(pin, manifests, read(), store())
    expect(out.notRun).toBeUndefined()
    expect(out.results.central_deadline_join.rows).toHaveLength(1)
    expect(out.results.central_deadline_join.rows[0]).toMatchObject({ provider_id: PROV, dispatched: true })
    // bytes that are not the signed ones are a run fault sealed in the pin
    const bad = store({ 'ev-central': { fault: 'EVIDENCE_HASH_MISMATCH' } })
    expect((await E.runAll(pin, manifests, read(), bad)).notRun).toMatch(/unreadable stored copies differ/)
    const p2 = await E.buildPin(read(), bad)
    expect(p2.pin.byte_faults).toEqual([{ evidence_id: 'ev-central', refusal: 'EVIDENCE_HASH_MISMATCH' }])
    expect(E.report((await E.runAll(p2.pin, p2.manifests, read(), bad)).results, p2.pin).total.run_fault).toBe(1)
  })

  test('a provider whose rule yields no copy is a run fault, never filled; a change in that list stops the run', async () => {
    const { pin, manifests } = await E.buildPin(read([OTHER]), store())
    expect(pin.central.missing).toEqual([OTHER])
    expect(E.FAULT_REFUSALS).toContain('CENTRAL_TERM_COPY_MISSING')
    const out = await E.runAll(pin, manifests, read([OTHER]), store())
    const miss = out.results.central_deadline_join.rows.find((r) => r.provider_id === OTHER)
    expect(miss).toMatchObject({ evidence_id: null, dispatched: false, answer: { refusal: 'CENTRAL_TERM_COPY_MISSING' } })
    expect(E.classify(miss)).toBe('run_fault')
    const rep = E.report(out.results, pin)
    expect(rep.gate_c.central_term_copies_missing).toBe(1)
    expect(rep.gate_c.complete).toBe(false)
    expect(E.reportMarkdown(rep)).toContain('Providers with no central term copy: 1')
    expect((await E.runAll(pin, manifests, read([]), store())).notRun).toMatch(/no central term copy differ from the pin/)
  })
})

test.describe('Untether-Equivalence: the table harness (release 152 item 2)', () => {
  const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex')
  const fx = (k) => S3_TABLE[k]
  const copies = ['reordered-columns', 'two-equal-tables'].map((k) => ({ evidence_id: `ev-${k}`, evidence_sha256: sha256(Buffer.from(fx(k).html)), storage_path: `x/${k}.html.gz`, base_url: null }))
  const store = () => async (cs) => new Map(cs.map((c) => [c.evidence_id, E.checkBytes(zlib.gzipSync(Buffer.from(fx(c.evidence_id.slice(3)).html)), c.evidence_sha256)]))
  const read = (keys) => ({ set: { ...P, digest: DIGEST, pins: 2, copies: 2 }, unreadable: 0, overlay: { ids: [], digest: 'b'.repeat(64) },
    month: { keys: ENGLISH, used: [], missing: [] }, harness: { term_date_join: { cases: [], used: [] }, term_row_deadline: { cases: [], used: [] } },
    bytes: keys ? { [PROV]: { copies, keys: { table: keys } } } : {} })

  test('wired; a case only where the map is configured; the required roles are the roles the configuration names', () => {
    expect(E.UNWIRED).not.toContain('table')
    expect(E.BYTE_HARNESSES.table.keys).toEqual(['all.table_column_roles'])
    expect(E.byteKeys('table', {}, [], { provider_id: PROV }).configured).toBe(false)
    expect(E.byteKeys('table', { 'all.table_column_roles': {} }, [], { provider_id: PROV }).configured).toBe(false)
    expect(E.byteKeys('table', { 'all.table_column_roles': fx('reordered-columns').roles }, [], { provider_id: PROV }).configured).toBe(true)
    const d = [{ id: 7, scope: 'provider', provider_id: PROV, field: 'all', rule_key: 'table_column_roles', value: { '^A$': 'x' } }]
    expect(E.byteKeys('table', {}, d, { provider_id: PROV })).toMatchObject({ configured: true, used: [7] })
    expect(TBL.rolesOf({ '^Value$': 'value', '^Name$': 'label', '^Other$': 'label' })).toEqual(['label', 'value'])
    expect(TBL.BASELINE_SOURCES).toEqual(['supabase/functions/coverage-sweep/entry-html-table.ts'])
    // no header word, role or label in the harness or the runner
    expect(fs.readFileSync('cloudflare/reader-burst/test/c1/pinned-table-compare.mjs', 'utf8')).not.toMatch(/Offshore|Onshore|Key dates|'\^Name/)
  })

  test('pin and run: the chosen table equals today\'s grid cell by cell; a hold is a difference, never a pass', async () => {
    const keys = { 'all.table_column_roles': fx('reordered-columns').roles }
    const { pin, manifests } = await E.buildPin(read(keys), store())
    expect(pin.harnesses.table.count).toBe(2)
    const out = await E.runAll(pin, manifests, read(keys), store())
    expect(out.notRun).toBeUndefined()
    const rows = Object.fromEntries(out.results.table.rows.map((r) => [r.evidence_id, r]))
    expect(rows['ev-reordered-columns']).toMatchObject({ equal: true, backed: true, resliced: true, dispatched: true })
    expect(E.classify(rows['ev-reordered-columns'])).toBe('match')
    expect(rows['ev-two-equal-tables'].equal).toBe(false)
    expect(rows['ev-two-equal-tables'].note).toMatch(/^C1 holds: /)
    expect(E.classify(rows['ev-two-equal-tables'])).toBe('review')
    // a changed map is NOT_RUN before any comparison
    const r2 = read({ 'all.table_column_roles': { '^Name$': 'label' } })
    expect((await E.runAll(pin, manifests, r2, store())).notRun).toMatch(/^table \(/)
    // the cell compare names the first differing cell
    expect(TBL.compare([[['A', 'B']]], { id: 't0', header: [{ text: 'A' }, { text: 'C' }], rows: [] })).toEqual({ equal: false, note: 'cell 0:1 differs' })
  })

  test('zero configured cases is reported as zero cases, never as proved', async () => {
    const { pin } = await E.buildPin(read(null), store())
    expect(pin.harnesses.table).toEqual({ count: 0, manifest: null, providers: {} })
    const rep = E.report({ table: { rows: [] } }, pin)
    expect(rep.gate_c.zero_case_harnesses).toContain('table')
    expect(E.reportMarkdown(rep)).toContain('- table: 0 configured cases (wired; nothing compared, so nothing proved)')
  })
})

test.describe('Untether-Equivalence: official_link_identity (release 152 item 1)', () => {
  const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex')
  const page = LNK.html({ body: 'CRICOS code 012345A.' })
  const F = LNK.FACTS({ kind: 'no_link' })
  const shared = { year: F.year, code_owners: F.code_owners, title_owners: F.title_owners, identifiers: F.identifiers, code_pattern: F.code_pattern, hosts: F.hosts,
    views: F.views, international_views: F.international_views, max_codes: F.max_codes, head_chars: F.head_chars }
  const kase = (over = {}) => ({ evidence_id: 'ev-link', evidence_sha256: sha256(Buffer.from(page)), storage_path: 'x/link.html.gz', content_type: 'text/html', kind: 'no_link',
    source_url: F.source_url, fixed_url: null, course: F.course, today: { url: F.source_url, basis: 'cricos_code', reason: 'ROW_VERIFIED' }, ...over })
  const store = () => async (cs) => new Map(cs.map((c) => [c.evidence_id, E.checkBytes(zlib.gzipSync(Buffer.from(page)), c.evidence_sha256)]))
  const read = (link) => ({ set: { ...P, digest: DIGEST, pins: 1, copies: 1 }, unreadable: 0, overlay: { ids: [], digest: 'b'.repeat(64) },
    month: { keys: ENGLISH, used: [], missing: [] }, harness: { term_date_join: { cases: [], used: [] }, term_row_deadline: { cases: [], used: [] } }, link })
  const one = (c = kase(), nc = []) => ({ [PROV]: { shared, keys: { 'all.official_link_bases': LNK.BASES_ALL }, cases: [c], not_compared: nc } })

  test('cases by rule from the sealed set, with the same expressions as the live link proofs', () => {
    expect(E.UNWIRED).not.toContain('official_link_identity')
    const sql = E.linkSql(P, PROV)
    expect(sql).toContain(`and provider_id = '${PROV}'::uuid`)
    expect(sql).toContain("c.lifecycle_status = 'active'")
    for (const k of ["'no_link'::text kind", "'course_url'", "'rebind'"]) expect(sql).toContain(k)
    expect(sql).toContain('security.d74_reporting_year_v1()')
    expect(sql).toContain('security.d74_link_rules_v1(')
    expect(sql).toContain('security.d74_link_page_refusal_v1(')
    expect(sql).toContain('security.mapping_course_code_pattern_v1(')
    expect(sql).toContain("r.route = 'page_text_v1' and r.status = 'ok'")
    expect(sql).toContain("where p.entity_type = 'course'")
    expect(E.LINK_TYPES).toEqual(['text/html', 'text/markdown', 'text/plain'])
    expect(E.linkFacts(kase(), shared)).toEqual(F)
  })

  test('drift between the pinned inputs and a read now is named per case', () => {
    const pinned = E.linkPinned(one()[PROV])
    expect(E.linkDrift(pinned, one()[PROV])).toEqual([])
    const d = E.linkDrift(pinned, one(kase({ course: { ...F.course, title: 'Changed' } }))[PROV])
    expect(d).toEqual([{ key: `ev-link|${F.course.id}|no_link`, evidence_id: 'ev-link', refusal: 'PINNED_FACT_CHANGED', detail: 'course' }])
    expect(E.linkDrift(pinned, { ...one()[PROV], cases: [] })[0].refusal).toBe('LINK_CASE_GONE')
    expect(E.linkDrift(pinned, one(kase({ kind: 'rebind', fixed_url: F.source_url }))[PROV]).map((x) => x.refusal).sort()).toEqual(['LINK_CASE_GONE', 'LINK_CASE_NOT_IN_PIN'])
    expect(E.linkDrift(pinned, { ...one()[PROV], shared: { ...shared, year: 2028 } })[0]).toMatchObject({ refusal: 'PINNED_FACT_CHANGED', detail: 'shared facts' })
  })

  test('pin and run on the pinned inputs; a changed fact is a run fault for that case, never re-read', async () => {
    const { pin, manifests } = await E.buildPin(read(one()), store())
    expect(pin.harnesses.official_link_identity.count).toBe(1)
    expect(pin.harnesses.official_link_identity.providers[PROV].cases).toBe(manifests[`official_link_identity-cases@${PROV}`].digest)
    const out = await E.runAll(pin, manifests, read(one()), store())
    expect(out.notRun).toBeUndefined()
    const row = out.results.official_link_identity.rows[0]
    expect(row).toMatchObject({ provider_id: PROV, equal: true, backed: true, dispatched: true })
    expect(E.classify(row)).toBe('match')
    const o2 = await E.runAll(pin, manifests, read(one(kase({ course: { ...F.course, codes: ['054321B'] } }))), store())
    expect(o2.results.official_link_identity.rows).toHaveLength(1)
    expect(o2.results.official_link_identity.rows[0].answer).toMatchObject({ refusal: 'PINNED_FACT_CHANGED', detail: 'course' })
    expect(E.classify(o2.results.official_link_identity.rows[0])).toBe('run_fault')
  })

  test('copies the operation cannot read here are listed as not compared, and gate C stays incomplete', async () => {
    const nc = [{ key: `ev-csv|${F.course.id}|no_link`, content_type: 'text/csv' }]
    const { pin, manifests } = await E.buildPin(read(one(kase(), nc)), store())
    expect(pin.link_not_compared).toEqual([{ provider_id: PROV, ...nc[0] }])
    const out = await E.runAll(pin, manifests, read(one(kase(), nc)), store())
    const rep = E.report(out.results, pin)
    expect(rep.gate_c.link_copies_not_compared).toBe(1)
    expect(rep.gate_c.complete).toBe(false)
    expect(E.reportMarkdown(rep)).toContain('Link cases not compared (content type the operation cannot read): 1')
    expect((await E.runAll(pin, manifests, read(one()), store())).notRun).toMatch(/link copies not compared/)
  })

  // release 148 item 4, eighth part: a PDF copy is read on the container's positioned pages (the PDF page reader step), never listed as not compared
  const pdfPage = { p: 1, width: 600, height: 842, rules: [], items: [{ x: 60, y: 800, w: 200, h: 14, s: F.course.title }, { x: 60, y: 760, w: 200, h: 10, s: 'CRICOS code 012345A.' }] }
  const pdfBytes = Buffer.from('%PDF-invented link')
  const pkase = (over = {}) => kase({ evidence_id: 'ev-link-pdf', evidence_sha256: sha256(pdfBytes), storage_path: 'x/link.pdf', content_type: 'application/pdf', ...over })
  const pstore = () => async (cs, _env, opts) => new Map(cs.map((c) => [c.evidence_id, E.checkBytes(zlib.gzipSync(c.evidence_id === 'ev-link-pdf' ? pdfBytes : Buffer.from(page)), c.evidence_sha256, opts)]))
  const preader = (extractor = 'e'.repeat(64), fail = false) => ({ T: null, extractor, positioned: async (_b, n) => { if (fail) throw Error('not a PDF'); return { numPages: 1, pages: [pdfPage].slice(0, n) } } })
  const pone = (c = pkase()) => ({ [PROV]: { shared: { ...shared, pdf_max_pages: 40 }, keys: { 'all.official_link_bases': LNK.BASES_ALL }, cases: [c], not_compared: [] } })

  test('a PDF copy is compared on its positioned pages, the allowance and the extractor pinned; one the extraction cannot read is a run fault', async () => {
    expect(E.LINK_PDF).toBe('application/pdf')
    expect(E.linkSql(P, PROV)).toContain("'pdf_max_pages', security.pipeline_num_v1('entry.pdf_max_pages', 40)::int")
    const { pin, manifests } = await E.buildPin(read(pone()), pstore(), { pdf: preader() })
    expect(pin.link_not_compared).toEqual([])
    expect(pin.harnesses.official_link_identity.count).toBe(1)
    const out = await E.runAll(pin, manifests, read(pone()), pstore(), { pdf: preader() })
    expect(out.notRun).toBeUndefined()
    const row = out.results.official_link_identity.rows[0]
    expect(row).toMatchObject({ provider_id: PROV, evidence_id: 'ev-link-pdf', dispatched: true })
    expect(row.answer.refusal).toBeNull()
    expect(row.answer.result.copy ?? row.answer.result.basis ?? row.answer.result.hold).toBeTruthy()
    // another extractor is NOT_RUN before any comparison (the link manifest pins it)
    expect((await E.runAll(pin, manifests, read(pone()), pstore(), { pdf: preader('f'.repeat(64)) })).notRun).toMatch(/^official_link_identity \(/)
    // a PDF the extraction cannot read has no case and is a run fault
    const p2 = await E.buildPin(read(pone()), pstore(), { pdf: preader('e'.repeat(64), true) })
    expect(p2.pin.byte_faults).toEqual([{ evidence_id: 'ev-link-pdf', refusal: 'PDF_PAGES_UNREADABLE' }])
  })
})

test.describe('Untether-Equivalence: band ladder (release 148 item 4, sixth part)', () => {
  const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex')
  const pick = (ids) => BL.CASES.filter(([id]) => ids.includes(id))
  const texts = Object.fromEntries(BL.CASES.map(([id, t]) => [`ev-${id}`, t]))
  const copiesOf = (ids) => pick(ids).map(([id, t, type]) => ({ evidence_id: `ev-${id}`, evidence_sha256: sha256(Buffer.from(t)), storage_path: `x/${id}.gz`, base_url: null, content_type: type }))
  const store = (over = {}) => async (cs) => new Map(cs.map((c) => [c.evidence_id, over[c.evidence_id] ?? E.checkBytes(zlib.gzipSync(Buffer.from(texts[c.evidence_id])), c.evidence_sha256)]))
  const read = (ids, keys) => ({ set: { ...P, digest: DIGEST, pins: ids.length, copies: ids.length }, unreadable: 0, overlay: { ids: [], digest: 'b'.repeat(64) },
    month: { keys: ENGLISH, used: [], missing: [] }, harness: { term_date_join: { cases: [], used: [] }, term_row_deadline: { cases: [], used: [] } },
    bytes: { [PROV]: { copies: copiesOf(ids), keys } } })

  test('wired per field, with the operation\'s own rule keys; HTML and Markdown copies; a case only where the field\'s required key is configured', () => {
    expect(E.UNWIRED).not.toContain('band_ladder')
    expect(E.UNWIRED_REASONS.band_ladder).toBeUndefined()
    expect(Object.keys(E.BYTE_HARNESSES).filter((h) => h.startsWith('band_ladder'))).toEqual(['band_ladder.english', 'band_ladder.aer'])
    expect(E.BYTE_HARNESSES['band_ladder.english'].field).toBe('english')
    expect(E.BYTE_HARNESSES['band_ladder.aer'].field).toBe('aer')
    for (const h of ['band_ladder.english', 'band_ladder.aer']) expect(E.typesOf(h)).toEqual(['text/html', 'text/markdown'])
    // the harness keys are exactly the operation's KEYS for each field (register key names; no test, band word or board in the runner)
    const op = fs.readFileSync('cloudflare/reader-burst/container/ops/op-band-ladder.ts', 'utf8')
    const opKeys = [...new Set([...op.matchAll(/"((?:english|aer)\.[a-z_]*[a-z])"/g)].map((m) => m[1]))].sort()
    expect([...E.LADDER_KEYS.english, ...E.LADDER_KEYS.aer].sort()).toEqual(opKeys)
    expect(E.byteKeys('band_ladder.english', { 'english.tests': ['A'] }, [], { provider_id: PROV }).configured).toBe(false)
    expect(E.byteKeys('band_ladder.english', { 'english.observation_table_headers': BL.RULES['english.observation_table_headers'] }, [], { provider_id: PROV }).configured).toBe(true)
    const d = [{ id: 5, scope: 'global', field: 'aer', rule_key: 'minimum_patterns', value: BL.AER['aer.minimum_patterns'] }]
    expect(E.byteKeys('band_ladder.aer', {}, d, { provider_id: PROV })).toMatchObject({ configured: true, used: [5] })
  })

  test('the harness runs only behind its whole manifest; a changed key or page is NOT_RUN', async () => {
    const T = await BL.loadToday()
    const cases = pick(['ladder-html', 'ladder-md']).map(([id, text, content_type, field]) => ({ evidence_id: id, evidence_sha256: sha256(Buffer.from(text)), text, content_type, field, keys: BL.RULES }))
    expect((await BLC.runPinned(cases, { T, pinned: null })).status).toBe(2)
    const m = await BLC.pinManifest(cases, { T })
    expect(m).toMatchObject({ harness: 'band_ladder', count: 2 })
    const ok = await BLC.runPinned(cases, { T, pinned: m })
    expect(ok.status).toBe(0)
    expect(ok.rows.every((r) => r.equal && r.backed && r.resliced && r.dispatched && r.manifest === m.digest)).toBe(true)
    expect((await BLC.runPinned([{ ...cases[0], keys: { ...BL.RULES, 'english.tests': ['Other Test'] } }, cases[1]], { T, pinned: m })).status).toBe(2)
    expect((await BLC.runPinned([{ ...cases[0], evidence_sha256: '' }, cases[1]], { T, pinned: m })).status).toBe(2)
    expect((await BLC.runPinned(cases, { T, pinned: m.digest })).status).toBe(2)  // a bare digest is not a pin
  })

  test('pin and run per provider and field: ladders on HTML and Markdown match today; board columns match; a refusal is a config gap', async () => {
    const ids = ['ev-ladder-html', 'ev-ladder-md', 'ev-boards-html', 'ev-boards-md'].map((x) => x.slice(3))
    const keys = { 'band_ladder.english': { ...BL.RULES }, 'band_ladder.aer': { ...BL.AER } }
    const { pin, manifests } = await E.buildPin(read(ids, keys), store())
    expect(pin.harnesses['band_ladder.english'].count).toBe(4)
    expect(pin.harnesses['band_ladder.aer'].count).toBe(4)
    expect(Object.keys(manifests)).toEqual(expect.arrayContaining([`band_ladder.english@${PROV}`, `band_ladder.aer@${PROV}`]))
    expect(pin.unwired).not.toContain('band_ladder')
    const out = await E.runAll(pin, manifests, read(ids, keys), store())
    expect(out.notRun).toBeUndefined()
    const en = Object.fromEntries(out.results['band_ladder.english'].rows.map((r) => [r.evidence_id, r]))
    expect(E.classify(en['ev-ladder-html'])).toBe('match')
    expect(E.classify(en['ev-ladder-md'])).toBe('match')
    const aer = Object.fromEntries(out.results['band_ladder.aer'].rows.map((r) => [r.evidence_id, r]))
    expect(E.classify(aer['ev-boards-html'])).toBe('match')
    expect(E.classify(aer['ev-boards-md'])).toBe('match')
    // the field's required key missing is the operation's refusal, pre-classed as a configuration gap
    const k2 = { 'band_ladder.english': { 'english.observation_table_headers': BL.RULES['english.observation_table_headers'] } }
    const p2 = await E.buildPin(read(['ladder-html'], k2), store())
    const o2 = await E.runAll(p2.pin, p2.manifests, read(['ladder-html'], k2), store())
    expect(o2.results['band_ladder.english'].rows[0].answer.refusal).toBe('RULE_KEY_MISSING')
    expect(E.classify(o2.results['band_ladder.english'].rows[0])).toBe('config_gap')
    // a changed key is NOT_RUN for that provider before any comparison
    const k3 = { ...keys, 'band_ladder.aer': { 'aer.minimum_patterns': ['gpa=x(\\d)'] } }
    expect((await E.runAll(pin, manifests, read(ids, k3), store())).notRun).toMatch(/^band_ladder\.aer \(/)
    expect(JSON.stringify(E.report(out.results, pin))).not.toContain(texts['ev-ladder-html'])
  })
})

test.describe('Untether-Equivalence: pdf_cell_grid and the PDF page reader step (release 148 item 4, seventh part)', () => {
  const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex')
  // invented documents: the stored "PDF" bytes stand for their positioned pages, which the injected reader returns (the live reader is unpdf + pdfPages)
  const docs = { 'ev-ruled': [PDFC.ruledPage(1)], 'ev-footer': PDFC.footerDocument() }
  const bytesOf = (id) => Buffer.from(`%PDF-invented ${id}`)
  const copies = Object.keys(docs).map((id) => ({ evidence_id: id, evidence_sha256: sha256(bytesOf(id)), storage_path: `x/${id}.pdf` }))
  const store = (over = {}) => async (cs, _env, opts) => new Map(cs.map((c) => [c.evidence_id, over[c.evidence_id] ?? E.checkBytes(zlib.gzipSync(bytesOf(c.evidence_id)), c.evidence_sha256, opts)]))
  const reader = async (extractor = 'e'.repeat(64)) => ({ T: await PDFC.loadToday(), extractor,
    positioned: async (b, n) => { const id = String(b).replace('%PDF-invented ', ''); if (!docs[id]) throw Error('not a PDF'); return { numPages: docs[id].length, pages: docs[id].slice(0, n) } } })
  const read = (keys = {}, cs = copies) => ({ set: { ...P, digest: DIGEST, pins: cs.length, copies: cs.length }, unreadable: 0, overlay: { ids: [], digest: 'b'.repeat(64) },
    month: { keys: ENGLISH, used: [], missing: [] }, harness: { term_date_join: { cases: [], used: [] }, term_row_deadline: { cases: [], used: [] } },
    pdf: { [PROV]: { copies: cs, keys, max_pages: 40 } } })

  test('wired: every pinned PDF, the page allowance from its setting, the container\'s extractor at the version the image imports', () => {
    expect(E.UNWIRED).toEqual([])  // release 153 wired the last one, fee_schedule_block
    expect(E.UNWIRED_REASONS.pdf_cell_grid).toBeUndefined()
    expect(E.PDF_HARNESS.keys).toEqual(['all.pdf_page_scope_patterns', 'all.table_column_roles'])
    const sql = E.pdfSql(P, PROV)
    expect(sql).toContain("where e.mime_type = 'application/pdf'")
    expect(sql).toContain("security.pipeline_num_v1('entry.pdf_max_pages', 40)")
    const d = [{ id: 4, scope: 'provider', provider_id: PROV, field: 'all', rule_key: 'pdf_page_scope_patterns', value: ['^schedule'] }]
    expect(E.pdfKeys({}, d, { provider_id: PROV })).toEqual({ keys: { 'all.pdf_page_scope_patterns': ['^schedule'] }, used: [4] })
    // the extractor is the image's: unpdf at the version server.ts imports (the workflow installs that version), and pdf.ts pdfPages
    expect(PDFP.containerUnpdf()).toMatch(/^\d+\.\d+\.\d+$/)
    expect(fs.readFileSync(WORKFLOW, 'utf8')).toContain('cloudflare/reader-burst/container/server.ts | head -1)')
    expect(fs.readFileSync('scripts/untether/pdf-pages.mjs', 'utf8')).toContain('T.pdfPages(doc, OPS, maxPages)')
    expect(PDFP.extractorDigest('1.0.0')).not.toBe(PDFP.extractorDigest('1.0.1'))
    // the checked bytes of a PDF are kept as bytes, never as text
    const b = bytesOf('ev-ruled')
    expect(E.checkBytes(zlib.gzipSync(b), sha256(b), { keep: true })).toEqual({ bytes: b })
  })

  test('pin and run on the positioned pages; a changed extractor or page allowance is NOT_RUN; an unreadable PDF is a run fault', async () => {
    const R = await reader()
    const { pin, manifests } = await E.buildPin(read(), store(), { pdf: R })
    expect(pin.harnesses.pdf_cell_grid.count).toBe(2)
    expect(manifests[`pdf_cell_grid@${PROV}`]).toMatchObject({ harness: 'pdf_cell_grid', count: 2, global: { extractor: R.extractor } })
    const out = await E.runAll(pin, manifests, read(), store(), { pdf: R })
    expect(out.notRun).toBeUndefined()
    const rows = Object.fromEntries(out.results.pdf_cell_grid.rows.map((r) => [r.evidence_id, r]))
    expect(rows['ev-ruled']).toMatchObject({ equal: true, backed: true, resliced: true, dispatched: true, provider_id: PROV })
    expect(E.classify(rows['ev-ruled'])).toBe('match')
    expect(rows['ev-footer'].dispatched).toBe(true)
    expect(JSON.stringify(E.report(out.results, pin))).not.toContain('Schedule of Things')
    // another extractor, or another page allowance, is NOT_RUN before any comparison
    expect((await E.runAll(pin, manifests, read(), store(), { pdf: await reader('f'.repeat(64)) })).notRun).toMatch(/^pdf_cell_grid \(/)
    const r2 = read(); r2.pdf[PROV].max_pages = 1
    expect((await E.runAll(pin, manifests, r2, store(), { pdf: R })).notRun).toMatch(/^pdf_cell_grid \(/)
    // a PDF the extraction cannot read has no case and is a run fault, in the pin and in the run
    const bad = [...copies, { evidence_id: 'ev-broken', evidence_sha256: sha256(bytesOf('ev-broken')), storage_path: 'x/broken.pdf' }]
    const p3 = await E.buildPin(read({}, bad), store(), { pdf: R })
    expect(p3.pin.byte_faults).toEqual([{ evidence_id: 'ev-broken', refusal: 'PDF_PAGES_UNREADABLE' }])
    const o3 = await E.runAll(p3.pin, p3.manifests, read({}, bad), store(), { pdf: R })
    expect(o3.results.stored_bytes.rows.map((r) => r.answer.refusal)).toEqual(['PDF_PAGES_UNREADABLE'])
    expect(E.report(o3.results, p3.pin).gate_c.complete).toBe(false)
    // the harness alone: no pin or a bare digest is NOT_RUN
    const c = (await E.buildPin(read(), store(), { pdf: R })).manifests[`pdf_cell_grid@${PROV}`]
    expect((await PDFC.loadToday()) && (await import('../../cloudflare/reader-burst/test/c1/pinned-pdf-cell-grid-compare.mjs')).runPinned([], { pinned: null })).resolves.toMatchObject({ status: 2 })
    expect(c.digest).toMatch(/^[0-9a-f]{64}$/)
  })
})

test.describe('Untether-Equivalence: fee_schedule_block, the third set component (release 153)', () => {
  const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex')
  const REG = (n) => sha256('invented-registration-' + n)
  const bytesOf = (id) => Buffer.from(`invented fee schedule ${id}`)
  const keys = { 'all.cricos_code_patterns': ['^[0-9]{6}[0-9A-Z]$'], 'fees.schedule_amount_range': [12000, 150000] }
  const fcase = (id, n, over = {}) => ({ provider_id: PROV, registration: REG(n), reg: { fee_year: 2027, format: 'html' }, evidence_id: id, evidence_sha256: sha256(bytesOf(id)),
    storage_path: `x/${id}.html.gz`, content_type: 'text/html', keys, unregistered: [], max_pages: 40, ...over })
  const store = () => async (cs, _env, opts) => new Map(cs.map((c) => [c.evidence_id, E.checkBytes(zlib.gzipSync(bytesOf(c.evidence_id)), c.evidence_sha256, opts)]))
  // the stand-in for the runner's Deno: it answers each case as pinned-fee-offline.ts does (a read row, or a fault row for a format it cannot read)
  const harness = (digest = 'd'.repeat(64), seen = []) => ({ digest, run: (input) => { seen.push(input); return input.cases.map((c) => {
    expect(Buffer.from(c.bytes_b64, 'base64').toString()).toBe(`invented fee schedule ${c.evidence_id}`)  // the checked bytes themselves
    if (c.evidence_id === 'ev-json') return { key: c.key, evidence_id: c.evidence_id, registration: c.registration, fault: 'FEE_SCHEDULE_FORMAT_UNREADABLE', detail: 'stored as application/json' }
    const read = c.evidence_id !== 'ev-held'
    return { key: c.key, evidence_id: c.evidence_id, registration: c.registration, content_type: 'text/html', source_sha256: sha256(bytesOf(c.evidence_id)),
      schedule: { fee_year: 2027 }, input: { identity: c.registration, schedule: { fee_year: 2027 } }, today: read ? { ok: true, rows: [{ code: '990001A', amount: 31000 }] } : { ok: false, reason: 'NO_TABLE_ROWS' },
      outcome_today: read ? 'read' : 'NO_TABLE_ROWS', outcome_c1: read ? 'read' : 'NO_MATCH', answer: { ok: read, refusal: read ? null : 'NO_MATCH', rows: [] },
      qualifying: true, class: read ? 'EQUAL' : 'BOTH_HELD', deltas: [], blocks: [], legacy_equal: true } }) } })
  const read = (cases = [fcase('ev-a', 1), fcase('ev-held', 2)], missing = [{ provider_id: PROV, registration: REG(9) }]) => ({ set: { ...P, digest: DIGEST, pins: 1, copies: 1 },
    unreadable: 0, overlay: { ids: [], digest: 'b'.repeat(64) }, month: { keys: ENGLISH, used: [], missing: [] },
    harness: { term_date_join: { cases: [], used: [] }, term_row_deadline: { cases: [], used: [] } }, fee: { cases, missing } })

  test('selected by rule: active registrations of cohort providers, the newest own-host readable copy at the cutoff of the registered address in its registered form; three component digests', () => {
    expect(E.UNWIRED).toEqual([])
    const sql = E.feeCte(P)
    expect(sql).toContain("where r.state = 'active'")
    expect(sql).toContain("upper(btrim(pr.registration_code)) = upper(btrim(r.provider_cricos))")
    expect(sql).toContain("security.provider_page_host_v1(fr.provider_id, e.source_url) = 'own'")
    expect(sql).not.toContain('brain_fee_schedule_work w')  // release 189 §3: no longer the copy a work row paired
    expect(sql).toContain("and e.source_url = fr.reg->>'url' and e.mime_type = case when fr.reg->>'format' = 'html' then 'text/html' else 'application/pdf' end")
    expect(sql).toContain('and security.evidence_object_readback_v1(e.id) is null')
    expect(sql).toContain("e.captured_at <= '2026-01-01T00:00:00Z'::timestamptz")
    expect(sql).toContain('order by e.captured_at desc nulls last, e.id limit 1) x on true')
    // the registration is named in the pin only by the SHA-256 of its key; the set digest is the digest of all three components
    expect(sql).toContain("encode(sha256(convert_to(fr.schedule_key, 'UTF8')), 'hex') registration")
    const set = E.setSql(P)
    expect(set).toContain("'linked:'||d1.digest||E'\\ncentral_term:'||d2.digest||E'\\nfee_schedule:'||d3.digest")
    expect(set).toContain("provider_id||'|'||registration||'|'||coalesce(evidence_id::text, '')||'|'||coalesce(content_hash, '')")
    expect(set).not.toMatch(/schedule_key\|\|'\|'/)
    // the operation's own keys, read for each registration's provider
    const opKeys = [...fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8').matchAll(/\{ key: "([a-z_.]+)", kind:/g)].map((m) => m[1])
    expect(E.FEE_KEYS).toEqual(opKeys)
    expect(E.feeSql(P)).toContain("security.reader_rule_v1(provider_id, 'fees', 'schedule_amount_range', null)")
    expect(E.feeSql(P)).toContain("security.pipeline_num_v1('cloudflare_reader.max_pages', 400)")
    // drafts over live values; a NEW key neither carries is today's literal and the case never qualifies (unregistered)
    const d = [{ id: 7, scope: 'global', field: 'fees', rule_key: 'schedule_range_patterns', value: ['x'] }]
    const k = E.feeKeys({ 'fees.schedule_amount_range': [1, 2] }, d, { provider_id: PROV })
    expect(k.keys['fees.schedule_range_patterns']).toEqual(['x'])
    expect(k.keys['fees.schedule_amount_range']).toEqual([1, 2])
    expect(k.used).toEqual([7])
    expect(k.unregistered).toContain('fees.schedule_amount_marker_patterns')
    expect(k.unregistered).not.toContain('fees.schedule_range_patterns')
  })

  test('the Deno harness: no network, no database, writes only its temporary folder; the workflow pins the runner\'s Deno', () => {
    const h = fs.readFileSync(E.FEE_HARNESS_FILE, 'utf8'), runner = fs.readFileSync(RUNNER, 'utf8')
    expect(h).not.toMatch(/supabase-js|createClient|Deno\.env|fetch\(|\.storage\.|\.rpc\(/)
    expect(h).toContain('qualifyAnswer({ today: a, answer: ans, legacyDiff: d, unregistered, schedule, source })')
    expect(h).toContain('"FEE_SCHEDULE_FORMAT_UNREADABLE"')
    expect(h).toContain('"PDF_ROWS_DIFFER"')
    expect(runner).toContain("'--allow-read', `--allow-write=${tmp}`")
    expect(runner).not.toContain('--allow-net')
    expect(runner).not.toContain('--allow-env')
    const wf = fs.readFileSync(WORKFLOW, 'utf8')
    expect(wf).toContain('denoland/setup-deno@v2')
    expect(wf).toMatch(/deno-version: v\d+\.\d+\.\d+/)
    // only the harness's marked ledger lines are rows: a warning a library prints to stdout (the PDF reader's font warnings) is ignored
    expect(E.parseFeeLedger('Warning: TT: undefined function: 32\nFEE-LEDGER\t{"key":"a"}\n{"key":"not-marked"}\n')).toEqual([{ key: 'a' }])
    expect(h).toContain('console.log("FEE-LEDGER\\t" + JSON.stringify(r))')
    expect(h.match(/console\.log\(/g).length).toBe(1)
    // the 36-pair history manifest is not a case source of the phase 4 run
    expect(runner).not.toContain('fee_schedule_block/manifest.json')
  })

  test('pin and run per provider behind an R133 manifest with the Deno digest; a missing registration and an unreadable format are run faults, never filled', async () => {
    const H = harness(), cases = [fcase('ev-a', 1), fcase('ev-held', 2), fcase('ev-json', 3, { content_type: 'application/json', storage_path: 'x/ev-json.json.gz' })]
    const { pin, manifests } = await E.buildPin(read(cases), store(), { fee: H })
    expect(pin.unwired).toEqual([])
    expect(pin.harnesses.fee_schedule_block.count).toBe(2)
    expect(manifests[`fee_schedule_block@${PROV}`]).toMatchObject({ harness: 'fee_schedule_block', count: 2, global: { deno: H.digest } })
    expect(manifests[`fee_schedule_block@${PROV}`].cases.every((c) => c.identity.registration.length === 64)).toBe(true)
    expect(pin.fee_schedule).toMatchObject({ registrations: 4, copies: 3, missing: [{ provider_id: PROV, registration: REG(9) }],
      faults: [{ evidence_id: 'ev-json', refusal: 'FEE_SCHEDULE_FORMAT_UNREADABLE' }] })
    const out = await E.runAll(pin, manifests, read(cases), store(), { fee: H })
    expect(out.notRun).toBeUndefined()
    const rows = out.results.fee_schedule_block.rows
    expect(rows.filter((r) => E.classify(r) === 'match').map((r) => r.evidence_id).sort()).toEqual(['ev-a', 'ev-held'])
    expect(rows.filter((r) => E.classify(r) === 'run_fault').map((r) => r.answer.refusal).sort()).toEqual(['FEE_SCHEDULE_COPY_MISSING', 'FEE_SCHEDULE_FORMAT_UNREADABLE'])
    const rep = E.report(out.results, pin)
    expect(rep.gate_c).toMatchObject({ complete: false, fee_registrations_without_copy: 1, fee_copies_unreadable: 1 })
    // the grouped differences the run prints for the reviewer: counts and kinds only, never what a note quotes or a number it carries
    const sum = E.differenceSummary(rep)
    expect(sum.map((x) => [x.harness, x.class, x.refusal, x.count])).toEqual([['fee_schedule_block', 'run_fault', 'FEE_SCHEDULE_COPY_MISSING', 1], ['fee_schedule_block', 'run_fault', 'FEE_SCHEDULE_FORMAT_UNREADABLE', 1]])
    expect(E.noteKind('today\'s accordion "Entry for 2027 applicants" is not a C1 section, 3 rows')).toBe('today\'s accordion "…" is not a C1 section, # rows')
    expect(E.differenceSummaryMarkdown(rep)).toContain('| fee_schedule_block | run_fault | FEE_SCHEDULE_COPY_MISSING |')
    // the shape of a difference names fields and machine codes only: never a value
    const shape = E.differenceShape({ equal: false, backed: true, resliced: false, today: { url: 'https://x.example/a', basis: 'exact_title', reason: 'ROW_VERIFIED' }, c1: { url: 'https://x.example/b', basis: 'exact_title', reason: 'LINK_OLD_YEAR' } })
    expect(shape).toEqual({ flags: 'equal no, backed yes, re-sliced no', differs: 'reason,url', today: 'ROW_VERIFIED/exact_title', c1: 'LINK_OLD_YEAR/exact_title' })
    expect(JSON.stringify(E.differenceShape({ equal: false, today: { amount: 31000, title: 'Bachelor of Example' }, c1: { amount: 31500, title: 'Bachelor of Example' } }))).not.toMatch(/31|Example/)
    expect(E.reportMarkdown(rep)).toContain('Fee schedule registrations with no copy by the cutoff: 1.')
    // another Deno, a changed key or registration, or a changed list of missing registrations is NOT_RUN before any comparison
    expect((await E.runAll(pin, manifests, read(cases), store(), { fee: harness('e'.repeat(64)) })).notRun).toMatch(/^fee_schedule_block \(/)
    const changed = [fcase('ev-a', 1, { keys: { ...keys, 'fees.schedule_amount_range': [1, 2] } }), cases[1], cases[2]]
    expect((await E.runAll(pin, manifests, read(changed), store(), { fee: H })).notRun).toMatch(/^fee_schedule_block \(/)
    const reg2 = [fcase('ev-a', 1, { reg: { fee_year: 2028, format: 'html' } }), cases[1], cases[2]]
    expect((await E.runAll(pin, manifests, read(reg2), store(), { fee: H })).notRun).toMatch(/^fee_schedule_block \(/)
    expect((await E.runAll(pin, manifests, read(cases, []), store(), { fee: H })).notRun).toMatch(/no fee schedule copy differ from the pin/)
    // no pin: the fee manifest gate refuses
    const noPin = { ...manifests }; delete noPin[`fee_schedule_block@${PROV}`]
    expect((await E.runAll(pin, noPin, read(cases), store(), { fee: H })).notRun).toMatch(/unpinned run/)
    // a copy whose stored bytes are not the signed ones has no case and is a byte fault
    const bad = [...cases, fcase('ev-bad', 4, { evidence_sha256: 'f'.repeat(64) })]
    const p2 = await E.buildPin(read(bad), store(), { fee: H })
    expect(p2.pin.byte_faults).toEqual([{ evidence_id: 'ev-bad', refusal: 'EVIDENCE_HASH_MISMATCH' }])
    expect(p2.pin.harnesses.fee_schedule_block.count).toBe(2)
  })
})
