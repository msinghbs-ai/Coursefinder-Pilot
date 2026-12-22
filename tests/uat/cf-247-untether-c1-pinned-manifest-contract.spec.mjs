// Guards: PC-20261222-1016-R133 and PC-20261222-1116-R133 (C1 pinned case manifest; Programme Control independent review)
// Each of the six pinned comparison runners (term, deadline, link, accordion, labelled, list; cloudflare/reader-burst/test/c1/pinned-*-compare.mjs)
// requires a non-null, complete semantic manifest (pinned-manifest.mjs) before it compares anything. The manifest pins the signed evidence SHA-256 and
// the stored text's, the course or offering identity, every configured context field the operation reads, the rules as dispatched (month keys
// included), the input, the legacy baseline and the C1 build; its digest changes when any of them changes. A null pin, a bare digest, an incomplete or
// tampered manifest, a missing or blank evidence hash, and a fixture that differs from the pinned manifest in any pinned field are each NOT_RUN
// (status 2, ok false, a reason naming what is wrong) with no row compared. The unchanged fixture still runs and passes.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { seal, checkManifest, MANIFEST_FORMAT } from '../../cloudflare/reader-burst/test/c1/pinned-manifest.mjs'
import * as TERM from '../../cloudflare/reader-burst/test/c1/pinned-term-compare.mjs'
import * as DEADLINE from '../../cloudflare/reader-burst/test/c1/pinned-deadline-compare.mjs'
import * as LINK from '../../cloudflare/reader-burst/test/c1/pinned-link-compare.mjs'
import * as ACCORDION from '../../cloudflare/reader-burst/test/c1/pinned-accordion-compare.mjs'
import * as LABELLED from '../../cloudflare/reader-burst/test/c1/pinned-labelled-compare.mjs'
import * as LIST from '../../cloudflare/reader-burst/test/c1/pinned-list-compare.mjs'
import { S3_TERM, DATE_FORMATS as TERM_FORMATS, ENGLISH as TERM_ENGLISH } from '../../cloudflare/reader-burst/test/c1/term-corpus.mjs'
import { TERM_ROW_CASES, CENTRAL_CASES, ENGLISH as DL_ENGLISH, DATE_FORMATS as DL_FORMATS } from '../../cloudflare/reader-burst/test/c1/deadline-corpus.mjs'
import { html, FACTS, BASES_ALL } from '../../cloudflare/reader-burst/test/c1/link-corpus.mjs'
import * as ACC from '../../cloudflare/reader-burst/test/c1/accordion-corpus.mjs'
import * as LAB from '../../cloudflare/reader-burst/test/c1/labelled-corpus.mjs'
import * as LST from '../../cloudflare/reader-burst/test/c1/list-corpus.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const GOLD = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/deadline-goldens.json', 'utf8'))
const OTHER_HASH = sha('another stored copy')
/** A different value of the same kind (the mutation of one pinned field). */
const alter = (v) => Array.isArray(v) ? [...v, 'pinned-mutation'] : v && typeof v === 'object' ? { ...v, pinned_mutation: true } : typeof v === 'number' ? v + 1 : typeof v === 'string' ? v + ' x' : 'pinned-mutation'
const at = (cases, i, f) => cases.map((c, k) => (k === i ? f(structuredClone(c)) : c))

let O
const T = {}
test.beforeAll(async () => {
  O = await loadOps()
  T.accordion = await ACC.loadToday(); T.labelled = await LAB.loadToday(); T.list = await LST.loadToday()
})

// ---- the six harnesses: their unchanged fixture, how they run, and one mutation per pinned field --------------------------------------------------
const termCase = () => { const f = S3_TERM['month-format']
  return { ...f.input, text: f.text, layout: f.layout, formats: TERM_FORMATS, evidence_id: 'fixture', evidence_sha256: sha(f.text), intake_id: 'intake-1',
    today: { hold: null, proof: { section: 'Example section for international applicants', code: '990001A', rows: [{ term: 'T1', line: 4, quote: 'T1 — March', month_only: true }] } } } }
const deadlineCases = () => { const [id, layout, text, year, terms, start] = TERM_ROW_CASES[0], [cid, clayout, ctext, cyear] = CENTRAL_CASES[0]
  return [{ op: 'term_row_deadline', evidence_id: 'ev-' + id, evidence_sha256: sha(text), intake_id: 'in-' + id, text, layout, formats: DL_FORMATS, year, terms, start, today: GOLD['term_row:' + id] },
    { op: 'central_deadline_join', evidence_id: 'ev-' + cid, evidence_sha256: sha(ctext), text: ctext, layout: clayout, formats: DL_FORMATS, year: cyear, today: GOLD['central:' + cid] }] }
const linkCases = () => { const page = html({ body: 'CRICOS code: 012345A.' })
  return [{ evidence_id: 'ev-1', evidence_sha256: sha(page), text: page, content_type: 'text/html', facts: FACTS(), keys: { 'all.official_link_bases': BASES_ALL },
    today: { url: FACTS().source_url, basis: 'cricos_code', reason: 'ROW_VERIFIED' } }] }

const common = (field = 'evidence_sha256') => [
  { label: 'the signed evidence hash', mutate: (cs) => at(cs, 0, (c) => ({ ...c, evidence_sha256: OTHER_HASH })), field },
  { label: 'the stored text', mutate: (cs) => at(cs, 0, (c) => ({ ...c, text: c.text + '\n' })), field: 'text_sha256' },
]
const H = [
  { name: 'term', mod: TERM, monthKeys: TERM_ENGLISH, cases: () => [termCase()], mutations: [...common(),
    { label: 'the layout', mutate: (cs) => at(cs, 0, (c) => ({ ...c, layout: alter(c.layout) })), field: 'layout' },
    { label: 'the date formats', mutate: (cs) => at(cs, 0, (c) => ({ ...c, formats: alter(c.formats) })), field: 'formats' },
    { label: 'the course code', mutate: (cs) => at(cs, 0, (c) => ({ ...c, code: '990002A' })), field: 'code' },
    { label: 'the terms', mutate: (cs) => at(cs, 0, (c) => ({ ...c, terms: ['T2'] })), field: 'terms' },
    { label: 'the start', mutate: (cs) => at(cs, 0, (c) => ({ ...c, start: '2027-07-01' })), field: 'start' },
    { label: 'the start written another way (same date)', mutate: (cs) => at(cs, 0, (c) => ({ ...c, start: c.start + 'T00:00:00Z' })), field: 'input' },
    { label: 'the expected legacy answer', mutate: (cs) => at(cs, 0, (c) => ({ ...c, today: { hold: 'different_start' } })), field: 'expected' },
    { label: 'the offering', mutate: (cs) => at(cs, 0, (c) => ({ ...c, intake_id: 'intake-2' })), field: 'pinned, not in the fixture' },
    { label: 'the month keys', keys: (k) => ({ ...structuredClone(k), 'all.month_abbreviations': alter(k['all.month_abbreviations']) }), field: 'global.month_keys' }] },
  { name: 'deadline', mod: DEADLINE, monthKeys: DL_ENGLISH, cases: deadlineCases, mutations: [...common(),
    { label: 'the term-row layout', mutate: (cs) => at(cs, 0, (c) => ({ ...c, layout: alter(c.layout) })), field: 'layout' },
    { label: 'the central layout', mutate: (cs) => at(cs, 1, (c) => ({ ...c, layout: alter(c.layout) })), field: 'layout' },
    { label: 'the date formats', mutate: (cs) => at(cs, 0, (c) => ({ ...c, formats: alter(c.formats) })), field: 'formats' },
    { label: 'the terms', mutate: (cs) => at(cs, 0, (c) => ({ ...c, terms: alter(c.terms) })), field: 'terms' },
    { label: 'the start', mutate: (cs) => at(cs, 0, (c) => ({ ...c, start: '2031-01-01' })), field: 'start' },
    { label: 'the expected term-row answer', mutate: (cs) => at(cs, 0, (c) => ({ ...c, today: { ...c.today, deadline: '2027-01-16' } })), field: 'expected' },
    { label: 'the expected central answer', mutate: (cs) => at(cs, 1, (c) => ({ ...c, today: alter(c.today) })), field: 'expected' },
    { label: 'the year', mutate: (cs) => at(cs, 1, (c) => ({ ...c, year: c.year + 1 })), field: 'pinned, not in the fixture' },
    { label: 'the month keys', keys: (k) => ({ ...structuredClone(k), 'all.month_names': alter(k['all.month_names']) }), field: 'global.month_keys' }] },
  { name: 'link', mod: LINK, cases: linkCases, mutations: [...common(),
    { label: 'the content type', mutate: (cs) => at(cs, 0, (c) => ({ ...c, content_type: 'text/plain' })), field: 'content_type' },
    { label: 'the link rule keys', mutate: (cs) => at(cs, 0, (c) => ({ ...c, keys: { ...c.keys, 'all.feed_page_template': 'x' } })), field: 'keys' },
    { label: 'the own address (source_url)', mutate: (cs) => at(cs, 0, (c) => ({ ...c, facts: { ...c.facts, source_url: c.facts.source_url + '-2' } })), field: 'own_address' },
    { label: 'the own address (fixed_url)', mutate: (cs) => at(cs, 0, (c) => ({ ...c, facts: { ...c.facts, fixed_url: 'https://example.edu/x' } })), field: 'own_address' },
    { label: 'the own codes', mutate: (cs) => at(cs, 0, (c) => ({ ...c, facts: { ...c.facts, course: { ...c.facts.course, codes: ['054321B'] } } })), field: 'own_codes' },
    { label: 'the own title', mutate: (cs) => at(cs, 0, (c) => ({ ...c, facts: { ...c.facts, course: { ...c.facts.course, title: 'Another Example Title' } } })), field: 'own_title' },
    { label: 'the hosts', mutate: (cs) => at(cs, 0, (c) => ({ ...c, facts: { ...c.facts, hosts: alter(c.facts.hosts) } })), field: 'hosts' },
    { label: 'the year', mutate: (cs) => at(cs, 0, (c) => ({ ...c, facts: { ...c.facts, year: 2028 } })), field: 'year' },
    { label: 'another fact', mutate: (cs) => at(cs, 0, (c) => ({ ...c, facts: { ...c.facts, max_codes: 4 } })), field: 'facts' },
    { label: 'the expected legacy answer', mutate: (cs) => at(cs, 0, (c) => ({ ...c, today: { ...c.today, basis: 'exact_title' } })), field: 'expected' },
    { label: 'the course', mutate: (cs) => at(cs, 0, (c) => ({ ...c, facts: { ...c.facts, course: { ...c.facts.course, id: '00000000-0000-4000-8000-000000000009' } } })), field: 'pinned, not in the fixture' }] },
  { name: 'accordion', mod: ACCORDION, T: 'accordion', cases: () => ACC.CASES.map(([id, text]) => ({ evidence_id: id, evidence_sha256: sha(text), text, content_type: 'text/html', keys: ACC.HEADING_RULES })),
    mutations: [...common(),
      { label: 'the content type', mutate: (cs) => at(cs, 0, (c) => ({ ...c, content_type: 'application/pdf' })), field: 'content_type' },
      { label: 'the field', mutate: (cs) => at(cs, 0, (c) => ({ ...c, field: 'fees' })), field: 'field' },
      { label: 'the keys', mutate: (cs) => at(cs, 0, (c) => ({ ...c, keys: { ...c.keys, 'all.section_heading_patterns': ['^x'] } })), field: 'keys' },
      { label: 'the course', mutate: (cs) => at(cs, 0, (c) => ({ ...c, course_id: 'course-2' })), field: 'identity.course_id' },
      { label: "today's reader output (the legacy baseline)", T: (t) => ({ ...t, providerDocumentStructure: (...a) => ({ ...t.providerDocumentStructure(...a), complete: 'changed' }) }), field: 'expected' }] },
  { name: 'labelled', mod: LABELLED, T: 'labelled', cases: () => LAB.CASES.map(([id, text, type]) => ({ evidence_id: id, evidence_sha256: sha(text), text, content_type: type, keys: LAB.RULES })),
    mutations: [...common(),
      { label: 'the content type', mutate: (cs) => at(cs, 0, (c) => ({ ...c, content_type: c.content_type === 'text/html' ? 'text/plain' : 'text/html' })), field: 'content_type' },
      { label: 'the field', mutate: (cs) => at(cs, 0, (c) => ({ ...c, field: 'intakes' })), field: 'field' },
      { label: 'the keys', mutate: (cs) => at(cs, 0, (c) => ({ ...c, keys: { ...c.keys, 'all.delivery_exclude_patterns': alter(c.keys['all.delivery_exclude_patterns'] ?? []) } })), field: 'keys' },
      { label: "today's reader output (the legacy baseline)", T: (t) => ({ ...t, durationChecks: (...a) => { const r = t.durationChecks(...a); return r && { ...r, n: (r.n ?? 0) + 7 } } }), field: 'expected' }] },
  { name: 'list', mod: LIST, T: 'list', cases: () => LST.CASES.map(([id, text, type]) => ({ evidence_id: id, evidence_sha256: sha(text), text, content_type: type, keys: LST.RULES, band_words: LST.BAND_WORDS, ...(id === 'entities' ? { site_host: 'example.invalid' } : {}) })),
    mutations: [...common(),
      { label: 'the content type', mutate: (cs) => at(cs, 0, (c) => ({ ...c, content_type: c.content_type === 'text/html' ? 'text/plain' : 'text/html' })), field: 'content_type' },
      { label: 'the field', mutate: (cs) => at(cs, 0, (c) => ({ ...c, field: 'aer' })), field: 'field' },
      { label: 'the keys', mutate: (cs) => at(cs, 0, (c) => ({ ...c, keys: { ...c.keys, 'english.band_list_connectors': alter(c.keys['english.band_list_connectors']) } })), field: 'keys' },
      { label: 'the band words', mutate: (cs) => at(cs, 0, (c) => ({ ...c, band_words: alter(c.band_words) })), field: 'band_words' },
      { label: 'the base URL', mutate: (cs) => at(cs, 0, (c) => ({ ...c, base_url: 'https://example.invalid/other/' })), field: 'base_url' },
      { label: 'the site host', mutate: (cs) => cs.map((c) => (c.site_host ? { ...c, site_host: 'other.example.invalid' } : c)), field: 'site_host' },
      { label: "today's reader output (the legacy baseline)", T: (t) => ({ ...t, awardSections: (...a) => [...t.awardSections(...a), { name: 'planted', codes: [] }] }), field: 'expected' }] },
]

const run = (h, cases, pinned, { keys = h.monthKeys, t = T[h.T] } = {}) => h.monthKeys ? h.mod.runLedger(cases, keys, { O, pinned }) : h.mod.runLedger(cases, { O, T: t, pinned })
const pin = (h, cases, { keys = h.monthKeys, t = T[h.T] } = {}) => h.monthKeys ? h.mod.pinManifest(cases, keys) : h.mod.pinManifest(cases, { T: t })
const notRun = (r) => { expect(r.status).toBe(2); expect(r.ok).toBe(false); expect(r.rows).toEqual([]); expect(r.error).toMatch(/^NOT_RUN: /) }
/** Remove one field (by path) from a copy of the manifest, then re-seal it so only completeness can reject it. */
const without = (m, p, blank = false) => { const x = structuredClone(m), ks = p.split('.'), last = ks.pop(), o = ks.reduce((a, k) => a[k], x); if (blank) o[last] = ''; else delete o[last]; return seal(x) }

for (const h of H) {
  test(`${h.name}: the unchanged fixture runs under its complete manifest and passes; the manifest pins every field the operation reads`, async () => {
    const cases = h.cases(), m = await pin(h, cases)
    expect(checkManifest(m, h.mod.SPEC)).toEqual({ ok: true })
    expect(m).toMatchObject({ format: MANIFEST_FORMAT, harness: h.mod.SPEC.harness, count: cases.length })
    for (const e of m.cases) {
      const c = cases.find((x) => String(x.evidence_id) === String(e.evidence_id))
      expect(e.evidence_sha256).toBe(c.evidence_sha256)
      expect(e.text_sha256).toBe(sha(c.text))
      expect(Object.keys(e.pins).sort()).toEqual([...h.mod.SPEC.pins].sort())
    }
    expect((await pin(h, cases)).digest).toBe(m.digest)  // deterministic
    const r = await run(h, cases, m)
    expect(r.status, JSON.stringify(r.rows.filter((x) => !(x.equal || x.class)).map((x) => x.evidence_id))).toBe(0)
    expect(r.ok).toBe(true)
    expect(r.rows).toHaveLength(cases.length)
    for (const row of r.rows) expect(row).toMatchObject({ manifest: m.digest })
    for (const row of r.rows) expect(row.evidence_sha256).toMatch(/^[0-9a-f]{64}$/)
  })

  test(`${h.name}: an unpinned run (null pin), a bare digest, a wrong harness, an incomplete or a tampered manifest is NOT_RUN before any comparison`, async () => {
    const cases = h.cases(), m = await pin(h, cases)
    for (const p of [null, undefined]) { const r = await run(h, cases, p); notRun(r); expect(r.reason).toContain('unpinned run') }
    for (const p of [m.digest, '0'.repeat(64), [m]]) { const r = await run(h, cases, p); notRun(r); expect(r.reason).toContain('pinned manifest incomplete') }
    { const r = await run(h, cases, seal({ ...m, harness: 'another' })); notRun(r); expect(r.missing).toContain('harness') }
    const paths = ['format', 'build.ops', 'baseline.reader', 'cases.0.evidence_sha256', 'cases.0.text_sha256', 'cases.0.evidence_id',
      ...(h.mod.SPEC.baselineSources ? ['baseline.sources'] : []), ...(h.mod.SPEC.global ?? []).map((g) => 'global.' + g),
      ...(h.mod.SPEC.identity ?? []).map((k) => 'cases.0.identity.' + k), ...(h.mod.SPEC.identityNullable ?? []).map((k) => 'cases.0.identity.' + k),
      ...h.mod.SPEC.pins.map((k) => 'cases.0.pins.' + k)]
    for (const p of paths) {
      const r = await run(h, cases, without(m, p))
      notRun(r)
      expect(r.reason, p).toBe('pinned manifest incomplete')
      expect(r.missing, p).toContain(p.replace(/^cases\.(\d+)/, 'cases[$1]'))
    }
    for (const p of ['cases.0.evidence_sha256', 'cases.0.evidence_id']) {
      const r = await run(h, cases, without(m, p, true))
      notRun(r)
      expect(r.missing, p).toContain(p.replace(/^cases\.(\d+)/, 'cases[$1]'))
    }
    { const r = await run(h, cases, { ...m, cases: m.cases.slice(1), count: m.count }); notRun(r) }
    // changed without re-sealing: the digest no longer matches the content
    const tampered = structuredClone(m); tampered.cases[0].pins.expected = '0'.repeat(64)
    { const r = await run(h, cases, tampered); notRun(r); expect(r.reason).toBe('pinned manifest digest does not match its content') }
    // re-sealed, so complete and self-consistent, but not this fixture's
    { const r = await run(h, cases, seal(tampered)); notRun(r); expect(r.reason).toBe('the fixture differs from the pinned manifest'); expect(r.differs.join('\n')).toContain(': expected') }
    // another build: a manifest pinned under other operation code is never run under this one
    { const other = seal({ ...m, build: { ops: 'f'.repeat(64) } }); const r = await run(h, cases, other); notRun(r); expect(r.differs).toContain('build.ops') }
  })

  test(`${h.name}: a fixture with a missing, blank or malformed evidence hash is NOT_RUN`, async () => {
    const cases = h.cases(), m = await pin(h, cases)
    for (const bad of [undefined, null, '', '   ', 'not-a-hash', m.cases[0].evidence_sha256.toUpperCase(), '0'.repeat(63)]) {
      const mutated = at(cases, 0, (c) => { if (bad === undefined) delete c.evidence_sha256; else c.evidence_sha256 = bad; return c })
      const r = await run(h, mutated, m)
      notRun(r)
      expect(r.reason, String(bad)).toMatch(/^case set (incomplete|evidence hash missing, blank or not a SHA-256)$/)
      expect(h.mod.caseSet(mutated).ok).toBe(false)
      await expect(pin(h, mutated)).rejects.toThrow(/case set/)
    }
  })

  for (const mu of h.mutations) {
    test(`${h.name}: ${mu.label} changed: the manifest digest changes and the old pin rejects the fixture, naming ${mu.field}`, async () => {
      const cases = h.cases(), m = await pin(h, cases)
      const cases2 = mu.mutate ? mu.mutate(cases) : cases
      const opts = { ...(mu.keys ? { keys: mu.keys(h.monthKeys) } : {}), ...(mu.T ? { t: mu.T(T[h.T]) } : {}) }
      expect(h.mod.caseSet(cases2).ok).toBe(true)
      expect((await pin(h, cases2, opts)).digest).not.toBe(m.digest)
      const r = await run(h, cases2, m, opts)
      notRun(r)
      expect(r.reason).toBe('the fixture differs from the pinned manifest')
      expect(r.differs.some((d) => d === mu.field || d.endsWith(': ' + mu.field)), r.differs.join('; ')).toBe(true)
    })
  }
}

test('one harness\'s manifest never pins another\'s run', async () => {
  const cases = linkCases(), m = await LINK.pinManifest(cases)
  const r = await TERM.runLedger([termCase()], TERM_ENGLISH, { O, pinned: m })
  notRun(r)
  expect(r.missing).toEqual(expect.arrayContaining(['harness', 'global.month_keys']))
})

test('command line: --pin writes the manifest; a run without the manifest and its digest, or with another digest, exits 2; the pinned run exits 0', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'c1-pin-')), cases = path.join(dir, 'cases.json'), manifest = path.join(dir, 'manifest.json')
  fs.writeFileSync(cases, JSON.stringify(linkCases()))
  const script = 'cloudflare/reader-burst/test/c1/pinned-link-compare.mjs'
  const sh = (args, env = {}) => { try { return { status: 0, out: execFileSync(process.execPath, [script, ...args], { env: { ...process.env, C1_LINK_MANIFEST: '', C1_LINK_CASESET: '', ...env }, stdio: 'pipe' }).toString() } }
    catch (e) { return { status: e.status, out: String(e.stdout), err: String(e.stderr) } } }
  const p = sh(['--pin', cases])
  expect(p.status).toBe(0)
  fs.writeFileSync(manifest, p.out)
  const m = JSON.parse(p.out)
  expect(checkManifest(m, LINK.SPEC)).toEqual({ ok: true })
  const none = sh([cases])
  expect(none.status).toBe(2)
  expect(none.err).toContain('NOT_RUN: unpinned run')
  const fileOnly = sh([cases], { C1_LINK_MANIFEST: manifest })
  expect(fileOnly.status).toBe(2)
  const wrong = sh([cases], { C1_LINK_MANIFEST: manifest, C1_LINK_CASESET: '0'.repeat(64) })
  expect(wrong.status).toBe(2)
  expect(wrong.err).toContain('is not C1_LINK_CASESET')
  const ok = sh([cases], { C1_LINK_MANIFEST: manifest, C1_LINK_CASESET: m.digest })
  expect(ok.status, ok.err).toBe(0)
  expect(JSON.parse(ok.out.trim().split('\n')[0])).toMatchObject({ equal: true, backed: true, manifest: m.digest })
  fs.rmSync(dir, { recursive: true, force: true })
})
